import Foundation
import KazumiCore
import Observation

struct PlaybackActivity {
    let intent: PlaybackIntent
    let showingSheet: Bool
    let scrubbing: Bool
    let busy: Bool
}

enum SourceChange {
    case retrying, stopped, rebound, exhausted
    case renew(RequestBudget)
}

@MainActor protocol PlaybackSourceHost: AnyObject {
    var activity: PlaybackActivity { get }
    func sourceChanged(_ change: SourceChange)
    func replace(_ fresh: Playlist, continuing: RequestBudget?)
}

/// Coordinates media selection and decoder handoff independently of playback UI.
@MainActor final class PlaybackPipeline: StartupTarget, RecoveryTarget {
    weak var host: (any PlaybackSourceHost)?
    let episode: PlaybackEpisode
    let startup: PlaybackStartupCoordinator
    let mp4 = ProxyMP4Selection()
    let picture: PictureInPicture
    let routing: CatalogRouting
    private var coordinator: PlaybackRecoveryCoordinator { episode.coordinator }
    private var preparation: PlaybackPreparation { episode.preparation }
    private var engine: AppleEngine { episode.engine }
    private var track: PlayTrack { episode.track }
    private var queue: Playlist { episode.queue }
    private var model: AppModel? { episode.model }
    private var observations: PlaybackObservations? { episode.observations }
    private var resolvedURL: URL? { preparation.url }
    private var pendingResume: Double { preparation.position }
    private var automaticSource: Bool { episode.automaticSource }
    private var showingSheet: Bool { host?.activity.showingSheet ?? true }
    private var intent: PlaybackIntent { host?.activity.intent ?? PlaybackIntent() }
    var playbackToken: PlaybackToken { episode.playbackToken }
    func accepts(_ token: PlaybackToken) -> Bool { host != nil && episode.accepts(token) }

    init(episode: PlaybackEpisode, startup: PlaybackStartupCoordinator, picture: PictureInPicture,
         routing: CatalogRouting) {
        self.episode = episode
        self.startup = startup
        self.picture = picture
        self.routing = routing
    }

    func resolve(continuing: RequestBudget?, renewingRelay: Bool) {
        let selection = renewingRelay ? nil : selectionPlan(recovering: false)
        preparation.compare(selection != nil)
        startup.start(
            self, continuing: continuing, automatic: automaticSource, plan: selection,
            renewingRelay: renewingRelay, resolve: model?.resolveTrack)
    }

    var canKeepSpare: Bool { mayPrepareStandby && intent.shouldPlay }

    func compared(_ plan: PlaybackPlan, result: SourceSelection.Candidate?) -> Bool {
        guard coordinator.accepts(plan, isCurrent: accepts) else { return true }
        preparation.compare(false)
        coordinator.compared(plan)
        guard let result else { return false }
        return usePreview(result, plan: plan, recovering: false)
    }

    func resolved(_ url: URL, relay: PlaybackRelay?) {
        preparation.resolved(url)
        mp4.reset()
        if let relay {
            observations?.acceptedRelay()
            engine.load(relay, for: playbackToken, resumeAt: pendingResume)
        } else {
            engine.load(
                url, userAgent: track.rule?.userAgent, referer: track.rule?.referrer, resumeAt: pendingResume)
        }
        if !intent.shouldPlay { engine.setPlaying(false) }
    }

    func requestMP4Selection(rule: SourceRule, epoch: NetworkEpoch) {
        guard mp4.offer(
            rule, epoch: epoch, token: playbackToken, queue: queue, track: track,
            showingSheet: showingSheet, permits: permitsRule)
        else {
            failOpening(.init(.preparing, .init(.policy, proxy: true)))
            return
        }
        endOpening(preserveCheckpoint: true)
    }

    func beginProxyMP4(rule: SourceRule) -> Bool {
        mp4.begin(rule, queue: queue, automatic: automaticSource, permits: permitsRule)
    }

    func resolved(_ reader: MP4RangeReader, rule: SourceRule) {
        preparation.resolved(nil)
        engine.load(reader, resumeAt: pendingResume) { [weak self] token in
            guard let self else { return false }
            return accepts(token) && permitsRule(rule)
        }
        if !intent.shouldPlay { engine.setPlaying(false) }
    }

    func failOpening(_ failure: PlaybackFailure, preserveCheckpoint: Bool = false) {
        mp4.dismiss()
        observations?.fail(failure)
        endOpening(failure: failure, preserveCheckpoint: preserveCheckpoint)
    }

    private func endOpening(failure: PlaybackFailure? = nil, preserveCheckpoint: Bool) {
        startup.cancel()
        queue.lookup?.cancelPending()
        coordinator.stopMonitoring()
        preparation.end(failure: failure, checkpoint: engine.ready && !preserveCheckpoint ? engine.position : nil)
        engine.stop()
        host?.sourceChanged(.stopped)
    }

    func tryNextSource(after failure: PlaybackFailure) -> Bool {
        guard !episode.closed, !engine.ready, !showingSheet, track.number == queue.request.number,
            !failure.blocksAutomaticRetry, let search = queue.lookup, search.hasNext,
            let budget = startup.budget, budget.remaining > .zero
        else { return false }
        preparation.retrySource()
        host?.sourceChanged(.retrying)
        engine.stop()
        startup.next(search, in: self, after: failure)
        return true
    }


    var startupState: StartupState {
        StartupState(track: track, queue: queue, relayFailure: engine.relayFailure,
            position: engine.hasTimeline ? engine.position : pendingResume, keepSpare: canKeepSpare,
            proxyRequired: mp4.required, canAdvance: !showingSheet && !engine.ready)
    }

    func receive(_ event: StartupEvent) {
        switch event {
        case .page: observations?.reached(.page)
        case let .media(url, relay): resolved(url, relay: relay)
        case let .reader(reader, rule): resolved(reader, rule: rule)
        case let .confirm(rule, epoch): requestMP4Selection(rule: rule, epoch: epoch)
        case let .replace(next, budget): host?.replace(next, continuing: budget)
        case let .failure(error): failOpening(error)
        case let .relayFailure(error): failOpening(error, preserveCheckpoint: true)
        case let .retry(error):
            if !tryNextSource(after: error) { failOpening(error) }
        }
    }

    var recoveryWindow: RecoveryWindow {
        RecoveryWindow(
            monitor: allowsSelection(recovering: true) && resolvedURL?.isFileURL == false,
            scrubbing: host?.activity.scrubbing == true, mayKeepStandbyForSeek: mayKeepStandbyForSeek,
            mayRecover: mayRecover, showingSheet: showingSheet, mayPrepareStandby: mayPrepareStandby,
            canAutoSelect: canAutoSelect, canRefreshAddress: canRefreshAddress, canSkipStallWindow: canSkipStallWindow)
    }

    func recoveryPlan(at position: Double?) -> PlaybackPlan? { selectionPlan(recovering: true, at: position) }

    func recover(with candidate: SourceSelection.Candidate, plan: PlaybackPlan) -> Bool {
        usePreview(candidate, plan: plan, recovering: true)
    }

    func receive(_ event: RecoveryEvent) {
        switch event {
        case let .expired(failure): failOpening(failure, preserveCheckpoint: true)
        case let .renew(budget): host?.sourceChanged(.renew(budget))
        case let .exhausted(reason):
            observations?.fail(reason)
            host?.sourceChanged(.exhausted)
        }
    }

    func permitsRule(_ rule: SourceRule) -> Bool { model?.ruleStore.enabled.contains(rule) == true }

    private var sourceTransition: PlaybackSourceTransition {
        PlaybackSourceTransition(
            queue: queue, index: episode.index, rules: model?.ruleStore, automatic: automaticSource,
            route: routing.route, relay: engine.usesRelay, url: resolvedURL)
    }

    var canAutoSelect: Bool { sourceTransition.canSelect }
    var canRefreshAddress: Bool { sourceTransition.canRefresh }
    func allowsSelection(recovering: Bool) -> Bool { sourceTransition.allows(recovering: recovering) }

    var mayPrepareStandby: Bool {
        PlaybackEligibility.standby(model?.ruleStore, discovery: model?.discovery)
    }

    func selectionPlan(recovering: Bool, at position: Double? = nil) -> PlaybackPlan? {
        guard !picture.active, let model,
            let seed = sourceTransition.seed(recovering: recovering, transport: model.ruleTransport)
        else { return nil }
        let target = MediaPreview.Target(
            position: position ?? (recovering ? mediaPosition : pendingResume),
            previousDuration: recovering ? engine.duration : 0,
            intro: preparation.timeline.needsIntro ? episode.entry?.intro ?? 0 : 0,
            heightLimit: engine.heightLimit, speed: Double(engine.speed))
        return coordinator.plan(
            token: playbackToken, resolvedURL: resolvedURL, lookup: seed.lookup, resolve: model.resolveTrack,
            seed: seed.playlist, target: target, recovering: recovering)
    }

    func usePreview(_ candidate: SourceSelection.Candidate, plan: PlaybackPlan, recovering: Bool) -> Bool {
        guard coordinator.accepts(plan, isCurrent: accepts), !picture.active,
            let fresh = sourceTransition.transfer(
                candidate, plan: plan, recovering: recovering, canRecover: { mayRecover },
                engine: engine, checkpoint: { episode.save(playbackPosition: $0) })
        else { return false }
        // The picture-in-picture controller belongs to the old player layer.
        picture.stop()
        coordinator.adopted(
            candidate, plan: plan, previousURL: resolvedURL, binding: queue.binding,
            heightLimit: engine.heightLimit, speed: Double(engine.speed), recovering: recovering,
            keepStandby: canKeepSpare)
        preparation.adopted(candidate.preview, recovering: recovering)
        episode.queue = fresh
        let next = fresh.tracks[fresh.initial]
        if let rule = next.rule { plan.lookup.selected(rule) }
        episode.index = fresh.initial
        if recovering { host?.sourceChanged(.rebound) }
        if next.rule?.useWebView == true && !PageResolver.direct(next.url) { observations?.reached(.page) }
        observations?.reached(.preparing)
        if !intent.shouldPlay { engine.setPlaying(false) }
        if !recovering { startup.ready(waitForFrame: false) }
        return true
    }

    var mayRecover: Bool {
        !engine.isSeeking && host?.activity.scrubbing == false && intent.shouldPlay && permitsAutomaticWork
            && engine.failure?.blocksAutomaticRetry != true
    }

    var canSkipStallWindow: Bool {
        engine.failure != nil && PlaybackEligibility.skipWindow(awaitingFrame: preparation.timeline.awaitingFrame, relay: engine.usesRelay)
    }

    // A watchdog tick during a long drag must not discard a paused decoder.
    // Ignore only the scrub hold. Audio, sheet, handoff and user pause still win.
    var mayKeepStandbyForSeek: Bool {
        var afterSeek = intent
        afterSeek.hold(.scrub, false)
        return afterSeek.shouldPlay && permitsAutomaticWork && mayPrepareStandby
    }

    private var permitsAutomaticWork: Bool {
        guard !episode.closed, !episode.finished, engine.ready, !preparation.resolving,
            !showingSheet, host?.activity.busy == false, !picture.active,
            !engine.output.externalPlayback, engine.duration > engine.position + 2,
            !Task.isCancelled
        else { return false }
        return PlaybackEligibility.foreground && allowsSelection(recovering: true)
    }

    var mediaPosition: Double { engine.output.mediaPosition }

    func monitor() { coordinator.monitor(self) }
}
