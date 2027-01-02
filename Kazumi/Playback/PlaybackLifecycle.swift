import Foundation
import KazumiCore
import Observation

@MainActor protocol PlaybackLifecycleTarget: AnyObject {
    var issue: String? { get }
    var failure: PlaybackFailure? { get }
    func advanceEpisode(userInitiated: Bool)
    func reloadEpisode(resume: Double?, playing: Bool, continuing: RequestBudget?)
}

/// Decoder callbacks, automatic progression and changes of network path all
/// belong to one episode generation. Only the host can replace the episode.
@MainActor final class PlaybackLifecycle: PlaybackPathObserver {
    weak var target: (any PlaybackLifecycleTarget)?
    private let pipeline: PlaybackPipeline
    private let input: PlaybackControls
    private var episode: PlaybackEpisode { pipeline.episode }
    private var preparation: PlaybackPreparation { episode.preparation }
    private var coordinator: PlaybackRecoveryCoordinator { episode.coordinator }
    private var startup: PlaybackStartupCoordinator { pipeline.startup }
    private var engine: AppleEngine { episode.engine }
    private var renderer: RendererSession { episode.renderer }
    private var observations: PlaybackObservations? { episode.observations }
    private var pendingResume: Double { preparation.position }
    private var awaitingFrame: Bool { preparation.timeline.awaitingFrame }

    init(pipeline: PlaybackPipeline, input: PlaybackControls) {
        self.pipeline = pipeline
        self.input = input
    }

    private var autoplay: Bool { UserDefaults.kazumi.playbackEnabled("autoNext") }
    private var timing: EpisodeTiming { episode.timing }
    private var nextAllowed: Bool {
        episode.nextIsAdjacent && !input.stopAfterCurrent && !input.endOfEpisodeSleep && !input.together.active
            && !renderer.active
            && !renderer.preparing && autoplay
    }
    var upcomingSeconds: Int? {
        guard !episode.closed, !episode.finished, !input.locked, !input.showingSheet, !pipeline.picture.active,
            input.drag.seeking == nil,
            engine.ready, target?.issue == nil, nextAllowed
        else { return nil }
        return timing.secondsToNext(position: engine.position, speed: Double(engine.speed))
    }

    func declineNext() {
        guard upcomingSeconds != nil else { return }
        input.stopAfterCurrent = true
        input.flash("本集结束后暂停")
    }

    func playNextNow() {
        guard upcomingSeconds != nil else { return }
        didFinish(advanceRequested: true)
    }

    func bind() {
        let token = episode.playbackToken
        episode.bind()
        input.timers.bind(input)
        engine.onReady = { [weak self] in
            guard let self, self.episode.accepts(token) else { return }
            self.didBecomeReady()
        }
        engine.onTick = { [weak self] in
            guard let self, self.episode.accepts(token) else { return }
            self.tick()
        }
        engine.onEnd = { [weak self] in
            guard let self, self.episode.accepts(token), self.input.intent.shouldPlay, !self.engine.isSeeking else {
                return
            }
            self.didFinish()
        }
        engine.onPlaybackChange = { [weak self] in
            guard let self, self.episode.accepts(token), !self.renderer.active else { return }
            if self.target?.issue != nil {
                self.observations?.fail(self.target?.failure)
                if let failure = self.engine.failure, !self.engine.ready {
                    if self.pipeline.tryNextSource(after: failure) { return }
                    self.startup.cancel()
                }
                self.input.together.leave()
                self.input.controls = true
            }
            self.input.updateSystem()
        }
    }

    private func didBecomeReady() {
        observations?.reached(.preparing)
        if engine.hasReadyMP4 { observations?.receivedMP4Data() }
        let seek = preparation.ready(
            bound: episode.queue.binding != nil && episode.track.rule != nil, opening: Double(timing.opening))
        startup.ready(waitForFrame: awaitingFrame && startup.automatic && input.intent.shouldPlay)
        episode.queue.lookup = nil
        pipeline.monitor()
        if let seek { engine.seek(seek) }
        if !episode.queue.isTest {
            if !awaitingFrame, episode.queue.binding != nil, let rule = episode.track.rule {
                episode.model?.ruleStore.rememberSuccess(rule)
            }
            // Manual choices count even when paused. An automatic match needs a decoded frame.
            if !episode.automaticSource || !awaitingFrame { episode.rememberSource() }
        }
        if coordinator.refreshedAddress {
            if !engine.usesRelay { showAddressRefresh() }
        } else if coordinator.didSwitch {
            input.flash("已切换到 " + episode.track.provider + "，从 " + MediaTime.string(pendingResume) + " 继续播放")
        } else if pendingResume > 0 && engine.duration > pendingResume {
            input.flash("已跳至 " + MediaTime.string(pendingResume))
        }
        if !input.intent.shouldPlay { engine.setPlaying(false) }
        input.updateSystem()
        input.armDismissal()
    }

    private func showAddressRefresh() {
        input.flash("已刷新本集播放地址，从 " + MediaTime.string(pendingResume) + " 继续播放")
    }

    private func tick() {
        guard !episode.closed, !renderer.active, !episode.finished, input.drag.seeking == nil, engine.ready else {
            return
        }
        let frame: PlaybackPreparation.Frame
        do {
            frame = try preparation.observe(
                engine, refreshed: coordinator.refreshedAddress, observations: observations)
        } catch {
            pipeline.failOpening(error, preserveCheckpoint: true)
            return
        }
        guard frame != .waitingForData else { return }
        if frame == .first, let rule = episode.track.rule {
            startup.cancel()
            if coordinator.refreshedAddress && engine.usesRelay { showAddressRefresh() }
            if !episode.queue.isTest {
                episode.model?.ruleStore.rememberSuccess(rule)
                if episode.automaticSource { episode.rememberSource() }
            }
        }
        if engine.position > 0.5, episode.due {
            episode.save()
            input.updateSystem()
        }
        if engine.playing, nextAllowed {
            let policy = timing
            if policy.closing > 0, engine.position >= policy.transition { didFinish() }
        }
    }

    private func didFinish(advanceRequested: Bool = false) {
        guard !episode.finished, !episode.closed, !renderer.active else { return }
        let advance = nextAllowed
        input.together.leave()
        coordinator.cancel()
        startup.cancel()
        episode.finished = true
        engine.setPlaying(false)
        engine.closeTransport()
        episode.save(completed: true)
        if input.endOfEpisodeSleep {
            input.endOfEpisodeSleep = false
            input.controls = true
            input.flash("本集已结束")
        } else if advance {
            target?.advanceEpisode(userInitiated: advanceRequested)
        } else {
            input.controls = true; input.showNext = episode.hasNext
        }
        input.updateSystem()
    }

    func updatePlaybackBuffer(_ path: NetworkPathFingerprint?) { engine.updateBuffer(path) }

    func networkChanged(configurationChanged: Bool, snapshot: NetworkSnapshot) {
        guard !episode.closed, !episode.track.url.isFileURL else { return }
        input.drag.allowsStreamPreview = false
        if pipeline.mp4.isStale(snapshot.transportEpoch) {
            pipeline.failOpening(.init(.preparing, .init(.policy, proxy: true)))
            return
        }
        episode.queue.lookup?.cancelPending()
        let requiresNewAsset =
            engine.usesControlledTransport || (pipeline.mp4.required && preparation.resolving)
            || (configurationChanged && snapshot.route != .system && preparation.url != nil)
        guard requiresNewAsset || engine.waitingForConnection || (preparation.resolving && !engine.ready) else {
            return
        }
        if engine.ready {
            episode.save()
            preparation.checkpoint(engine.position)
        }
        if requiresNewAsset
            && (episode.finished || !input.intent.shouldPlay || snapshot.path?.status == .unsatisfied)
        {
            startup.cancel()
            coordinator.stopMonitoring()
            engine.suspendForConnection()
            preparation.suspend()
        }
        if engine.waitingForConnection {
            preparation.connectionChanged(snapshot.path)
            if snapshot.path?.status == .unsatisfied { return }
            guard !episode.finished else { return }
            _ = resumeConnection()
            return
        }
        target?.reloadEpisode(
            resume: preparation.timeline.needsIntro ? nil : pendingResume,
            playing: input.intent.requested, continuing: startup.budget)
    }

    func resumeConnection() -> Bool {
        guard engine.waitingForConnection, input.intent.shouldPlay, !episode.closed, !renderer.active else {
            return false
        }
        guard pipeline.routing.snapshot.path?.status != .unsatisfied else {
            preparation.connectionChanged(pipeline.routing.snapshot.path)
            return true
        }
        target?.reloadEpisode(
            resume: episode.finished ? 0 : (engine.hasTimeline ? engine.position : pendingResume), playing: true,
            continuing: nil)
        return true
    }

    #if os(macOS)
    func macPreviewSettingChanged() {
        guard !episode.closed else { return }
        if pipeline.allowsSelection(recovering: true) {
            if engine.ready, !coordinator.recovering { pipeline.monitor() }
        } else {
            coordinator.stopMonitoring()
        }
        // During startup the comparison is the resolver. Cancel its task
        // group and continue this episode via the normal one-source path.
        if preparation.comparing, preparation.resolving, !pipeline.allowsSelection(recovering: false) {
            target?.reloadEpisode(
                resume: preparation.timeline.needsIntro ? nil : pendingResume,
                playing: input.intent.requested, continuing: startup.budget)
        }
    }
    #endif
}
