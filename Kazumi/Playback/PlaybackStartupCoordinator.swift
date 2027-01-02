import Foundation
import KazumiCore

/// The catalogue lookup, candidate race and first frame share one deadline.
/// A new episode or explicit retry starts over. A different provider does not.
@MainActor final class PlaybackStartupCoordinator {
    typealias OpenRelay = @Sendable (HLSGrant) async throws -> PlaybackRelay
    private let routing: CatalogRouting
    private let openRelay: OpenRelay
    private let clock: PlaybackClock
    private let limit: Duration
    private var alarm: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private var race: SourceSelection?
    private var stage = PlaybackStage.page
    private(set) var budget: RequestBudget?
    private(set) var automatic = false

    init(clock: PlaybackClock, limit: Duration, openRelay: @escaping OpenRelay, routing: CatalogRouting) {
        self.routing = routing
        self.openRelay = openRelay
        self.clock = clock
        self.limit = limit
    }

    isolated deinit {
        alarm?.cancel()
        operation?.cancel()
    }

    func cancel() {
        alarm?.cancel()
        operation?.cancel()
        alarm = nil
        operation = nil
        race = nil
        budget = nil
    }

    func extend(_ target: any StartupTarget) {
        budget = RequestBudget(limit, timer: clock)
        arm(target)
    }

    private func arm(_ target: any StartupTarget) {
        alarm?.cancel()
        guard let budget else { return }
        let token = target.playbackToken
        alarm = Task { [weak self, weak target] in
            do { try await budget.waitUntilExpired() } catch { return }
            guard let self, let target, target.accepts(token) else { return }
            self.expire(target)
        }
    }

    private func expire(_ target: any StartupTarget) {
        let phase = race?.currentStage ?? stage
        // During a resume seek AVFoundation can keep waiting after the
        // current relay has already received the definitive HTTP failure.
        if let failure = target.startupState.relayFailure {
            target.receive(.relayFailure(failure))
        } else {
            target.receive(.failure(PlaybackFailure(phase, error: URLError(.timedOut))))
        }
    }

    private func valid(_ target: any StartupTarget, _ token: PlaybackToken, epoch: NetworkEpoch) -> Bool {
        guard !Task.isCancelled, target.accepts(token), let budget,
            target.startupState.track.url.isFileURL || routing.snapshot.transportEpoch == epoch
        else { return false }
        if budget.remaining == .zero { expire(target); return false }
        return true
    }

    func start(
        _ target: any StartupTarget, continuing: RequestBudget?, automatic: Bool,
        plan: PlaybackPlan?, renewingRelay: Bool = false,
        resolve: (@MainActor (PlayTrack) async throws -> URL)?
    ) {
        cancel()
        self.automatic = automatic || continuing != nil && target.startupState.queue.lookup?.startupBudget != nil
        let duration = self.automatic ? min(.seconds(25), limit) : limit
        budget = continuing?.limited(to: duration) ?? RequestBudget(duration, timer: clock)
        let token = target.playbackToken
        let snapshot = routing.snapshot
        let epoch = snapshot.transportEpoch
        let attempt = StartupAttempt(owner: self, target: target, token: token, snapshot: snapshot, track: target.startupState.track)
        let track = target.startupState.track
        let resume = renewingRelay ? target.startupState.position : nil
        stage = .page
        race = plan?.race
        arm(target)
        #if os(iOS)
        let keepSpare = target.startupState.keepSpare
        #else
        let keepSpare = false
        #endif
        operation = Task { [weak self, weak target] in
            do {
                try Task.checkCancellation()
                if target?.startupState.proxyRequired == true {
                    guard case .proxy = snapshot.route, let rule = track.rule, target?.permitsRule(rule) == true
                    else { throw PlaybackFailure(.preparing, .init(.policy, proxy: true)) }
                }
                if let plan {
                    let result = try await plan.race.best(seed: plan.seed, keepRunnerUp: keepSpare)
                    guard let self, let target, self.valid(target, token, epoch: epoch) else { return }
                    self.race = nil
                    guard !target.compared(plan, result: result) else { return }
                    if let failure = plan.race.failure, failure.blocksAutomaticRetry { throw failure }
                    if !plan.race.resolvedSeed && track.rule?.useWebView == true && !PageResolver.direct(track.url)
                    {
                        throw plan.race.failure ?? PlaybackFailure(.page, .init(.pageTimeout))
                    }
                    guard let rule = track.rule, target.permitsRule(rule) else {
                        throw NetworkFailure(.policy)
                    }
                }
                // The system player may support media for which a silent preview
                // cannot show a frame. It still spends the same startup budget.
                try Task.checkCancellation()
                let url: URL
                if let ready = plan?.race.relaySeedURL {
                    url = ready
                } else if let resolve {
                    url = try await resolve(track)
                } else {
                    url = try await track.resolve()
                }
                try Task.checkCancellation()
                guard target?.accepts(token) == true,
                    track.url.isFileURL || snapshot.transportEpoch == self?.routing.snapshot.transportEpoch
                else { return }
                if track.rule?.useWebView == true && !PageResolver.direct(track.url) {
                    target?.receive(.page)
                }
                try await attempt.open(url, resume: resume, automatic: automatic)
            } catch {
                guard let self, let target, self.valid(target, token, epoch: epoch) else { return }
                let failure = PlaybackFailure(self.stage, error: error)
                target.receive(.retry(failure))
            }
        }
    }

    /// No strong owner or target survives a suspended transport open.
    @MainActor private struct StartupAttempt {
        weak var owner: PlaybackStartupCoordinator?
        weak var target: (any StartupTarget)?
        let token: PlaybackToken
        let snapshot: NetworkSnapshot
        let track: PlayTrack

        func open(_ url: URL, resume: Double?, automatic: Bool) async throws {
            guard let openRelay = owner?.openRelay else { return }
            let renewingRelay = resume != nil
            let epoch = snapshot.transportEpoch
            if renewingRelay {
                guard let rule = track.rule, target?.permitsRule(rule) == true else {
                    throw NetworkFailure(.policy)
                }
            }
            if !renewingRelay, let rule = track.rule,
                try HLSGrant.canSkipProxyMP4(page: track.url, media: url, rule: rule, snapshot: snapshot)
            {
                if automatic || target?.startupState.queue.manualRuleSelection == false {
                    guard let owner, let target, owner.valid(target, token, epoch: epoch) else { return }
                    // The original search and its HLS alternatives belong to the opening episode only.
                    if automatic, target.startupState.queue.request.number == track.number {
                        owner.skipProgressiveMP4(in: target, rule: rule, epoch: epoch)
                    } else {
                        target.receive(.confirm(rule, epoch))
                    }
                    return
                }
                owner?.stage = .preparing
                guard url.scheme?.lowercased() == "https", target?.beginProxyMP4(rule: rule) == true else {
                    throw PlaybackFailure(.preparing, .init(.policy, proxy: true))
                }
                let reader = try await MP4RangeReader.open(
                    page: track.url, media: url, rule: rule, snapshot: snapshot, token: token)
                guard let owner, let target, owner.valid(target, token, epoch: epoch) else {
                    reader.stop()
                    return
                }
                target.receive(.reader(reader, rule))
                return
            }
            var relay: PlaybackRelay?
            if let grant = try HLSGrant.selected(
                page: track.url, media: url, rule: track.rule,
                snapshot: snapshot, token: token, resumeAt: resume)
            {
                owner?.stage = .manifest
                relay = try await openRelay(grant)
            } else if renewingRelay {
                // A refreshed URL must not escape to a direct asset.
                throw NetworkFailure(.policy, proxy: snapshot.route != .system)
            }
            guard let owner, let target, owner.valid(target, token, epoch: epoch) else {
                relay?.stop()
                return
            }
            if renewingRelay, let rule = track.rule, !target.permitsRule(rule) {
                relay?.stop()
                throw NetworkFailure(.policy)
            }
            owner.stage = .preparing
            target.receive(.media(url, relay))
        }
    }

    /// Nothing was sent for this media URL. Prefer an already listed HLS road
    /// for the exact episode, without previewing it or resolving extra pages.
    private func skipProgressiveMP4(in target: any StartupTarget, rule: SourceRule, epoch: NetworkEpoch) {
        let unavailable = PlaybackFailure(.preparing, .init(.policy, proxy: true))
        let seed = target.startupState.queue
        guard target.startupState.canAdvance, !seed.isTest, !seed.request.download,
            seed.show.id > 0, let lookup = seed.lookup, lookup.permits(rule), let budget
        else { target.receive(.failure(unavailable)); return }
        if var other = SourceSelection.alternatives(seed).first(where: {
            HLSGrant.hasPlaylistExtension($0.tracks[$0.initial].url)
        }) {
            other.lookup = lookup
            target.receive(.replace(other, budget))
        } else if lookup.hasNext {
            // Only the existing lookup may advance. This message is for exhaustion.
            next(lookup, in: target, after: unavailable)
        } else {
            target.receive(.confirm(rule, epoch))
        }
    }

    func next(_ search: PlaybackLookup, in target: any StartupTarget, after failure: PlaybackFailure) {
        operation?.cancel()
        race = nil
        stage = .matching
        let token = target.playbackToken
        let epoch = routing.snapshot.transportEpoch
        arm(target)
        operation = Task { [weak self, weak target] in
            let next = try? await search.next()
            guard let self, let target, self.valid(target, token, epoch: epoch) else { return }
            if let next {
                target.receive(.replace(next, self.budget))
            } else {
                target.receive(.failure(search.lastFailure ?? failure))
            }
        }
    }

    func ready(waitForFrame: Bool) {
        if waitForFrame { stage = .firstFrame } else { cancel() }
    }
}
