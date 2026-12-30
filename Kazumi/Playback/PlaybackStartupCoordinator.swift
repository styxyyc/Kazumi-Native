import Foundation
import KazumiCore

/// The catalogue lookup, candidate race and first frame share one deadline.
/// A new episode or explicit retry starts over. A different provider does not.
@MainActor final class PlaybackStartupCoordinator {
    typealias OpenRelay = @Sendable (HLSGrant) async throws -> PlaybackRelay
    private let openRelay: OpenRelay
    private let clock: PlaybackClock
    private let limit: Duration
    private var alarm: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private var race: SourceSelection?
    private var stage = PlaybackStage.page
    private(set) var budget: RequestBudget?
    private(set) var automatic = false

    init(clock: PlaybackClock, limit: Duration, openRelay: @escaping OpenRelay) {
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

    func extend(_ session: PlaybackSession) {
        budget = RequestBudget(limit, timer: clock)
        arm(session)
    }

    private func arm(_ session: PlaybackSession) {
        alarm?.cancel()
        guard let budget else { return }
        let token = session.playbackToken
        alarm = Task { [weak self, weak session] in
            do { try await budget.waitUntilExpired() } catch { return }
            guard let self, let session, session.accepts(token) else { return }
            self.expire(session)
        }
    }

    private func expire(_ session: PlaybackSession) {
        let phase = race?.currentStage ?? stage
        // During a resume seek AVFoundation can keep waiting after the
        // current relay has already received the definitive HTTP failure.
        if let failure = session.engine.relayFailure {
            session.failOpening(failure, preserveCheckpoint: true)
        } else {
            session.failOpening(PlaybackFailure(phase, error: URLError(.timedOut)))
        }
    }

    private func valid(_ session: PlaybackSession, _ token: PlaybackToken, epoch: NetworkEpoch) -> Bool {
        guard !Task.isCancelled, session.accepts(token), let budget,
            session.track.url.isFileURL || CatalogRouting.shared.snapshot.transportEpoch == epoch
        else { return false }
        if budget.remaining == .zero { expire(session); return false }
        return true
    }

    func start(
        _ session: PlaybackSession, continuing: RequestBudget?, automatic: Bool,
        plan: PlaybackRecoveryCoordinator.Plan?, renewingRelay: Bool = false,
        resolve: (@MainActor (PlayTrack) async throws -> URL)?
    ) {
        cancel()
        self.automatic = automatic || continuing != nil && session.queue.lookup?.startupBudget != nil
        let duration = self.automatic ? min(.seconds(25), limit) : limit
        budget = continuing?.limited(to: duration) ?? RequestBudget(duration, timer: clock)
        let token = session.playbackToken
        let snapshot = CatalogRouting.shared.snapshot
        let epoch = snapshot.transportEpoch
        let openRelay = self.openRelay
        let track = session.track
        let resume = renewingRelay ? session.recoveryPosition : nil
        stage = .page
        race = plan?.race
        arm(session)
        #if os(iOS)
        let keepSpare = session.canKeepSpare
        #else
        let keepSpare = false
        #endif
        operation = Task { [weak self, weak session] in
            do {
                try Task.checkCancellation()
                if session?.requiresMP4Proxy == true {
                    guard case .proxy = snapshot.route, let rule = track.rule, session?.permitsRule(rule) == true
                    else { throw PlaybackFailure(.preparing, .init(.policy, proxy: true)) }
                }
                if let plan {
                    let result = try await plan.race.best(seed: plan.seed, keepRunnerUp: keepSpare)
                    guard let self, let session, self.valid(session, token, epoch: epoch) else { return }
                    self.race = nil
                    guard !session.compared(plan, result: result) else { return }
                    if let failure = plan.race.failure, failure.blocksAutomaticRetry { throw failure }
                    if !plan.race.resolvedSeed && track.rule?.useWebView == true && !PageResolver.direct(track.url)
                    {
                        throw plan.race.failure ?? PlaybackFailure(.page, .init(.pageTimeout))
                    }
                    guard let rule = track.rule, session.permitsRule(rule) else {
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
                guard session?.accepts(token) == true,
                    track.url.isFileURL || snapshot.transportEpoch == CatalogRouting.shared.snapshot.transportEpoch
                else { return }
                if track.rule?.useWebView == true && !PageResolver.direct(track.url) {
                    session?.observations?.reached(.page)
                }
                if renewingRelay {
                    guard let rule = track.rule, session?.permitsRule(rule) == true else {
                        throw NetworkFailure(.policy)
                    }
                }
                if !renewingRelay, let rule = track.rule,
                    try HLSGrant.canSkipProxyMP4(page: track.url, media: url, rule: rule, snapshot: snapshot)
                {
                    if automatic || session?.queue.manualRuleSelection == false {
                        guard let self, let session, self.valid(session, token, epoch: epoch) else { return }
                        // The original search and its HLS alternatives belong to the opening episode only.
                        if automatic, session.queue.request.number == track.number {
                            self.skipProgressiveMP4(in: session, rule: rule, epoch: epoch)
                        } else {
                            session.requestMP4Selection(rule: rule, epoch: epoch)
                        }
                        return
                    }
                    self?.stage = .preparing
                    guard url.scheme?.lowercased() == "https", session?.beginProxyMP4(rule: rule) == true else {
                        throw PlaybackFailure(.preparing, .init(.policy, proxy: true))
                    }
                    let reader = try await MP4RangeReader.open(
                        page: track.url, media: url, rule: rule, snapshot: snapshot, token: token)
                    guard let self, let session, self.valid(session, token, epoch: epoch) else {
                        reader.stop()
                        return
                    }
                    session.resolved(reader, rule: rule)
                    return
                }
                var relay: PlaybackRelay?
                if let grant = try HLSGrant.selected(
                    page: track.url, media: url, rule: track.rule,
                    snapshot: snapshot, token: token, resumeAt: resume)
                {
                    self?.stage = .manifest
                    relay = try await openRelay(grant)
                } else if renewingRelay {
                    // A refreshed URL must not escape to a direct asset.
                    throw NetworkFailure(.policy, proxy: snapshot.route != .system)
                }
                guard let self, let session, self.valid(session, token, epoch: epoch) else {
                    relay?.stop()
                    return
                }
                if renewingRelay, let rule = track.rule, !session.permitsRule(rule) {
                    relay?.stop()
                    throw NetworkFailure(.policy)
                }
                self.stage = .preparing
                session.resolved(url, relay: relay)
            } catch {
                guard let self, let session, self.valid(session, token, epoch: epoch) else { return }
                let failure = PlaybackFailure(self.stage, error: error)
                if !session.tryNextSource(after: failure) { session.failOpening(failure) }
            }
        }
    }

    /// Nothing was sent for this media URL. Prefer an already listed HLS road
    /// for the exact episode, without previewing it or resolving extra pages.
    private func skipProgressiveMP4(in session: PlaybackSession, rule: SourceRule, epoch: NetworkEpoch) {
        let unavailable = PlaybackFailure(.preparing, .init(.policy, proxy: true))
        let seed = session.queue
        guard !session.showingSheet, !session.engine.ready, !seed.isTest, !seed.request.download,
            seed.show.id > 0, let lookup = seed.lookup, lookup.permits(rule), let budget
        else { session.failOpening(unavailable); return }
        if var other = SourceSelection.alternatives(seed).first(where: {
            HLSGrant.hasPlaylistExtension($0.tracks[$0.initial].url)
        }) {
            other.lookup = lookup
            session.replace(other, continuing: budget)
        } else if lookup.hasNext {
            // Only the existing lookup may advance. This message is for exhaustion.
            next(lookup, in: session, after: unavailable)
        } else {
            session.requestMP4Selection(rule: rule, epoch: epoch)
        }
    }

    func next(_ search: PlaybackLookup, in session: PlaybackSession, after failure: PlaybackFailure) {
        operation?.cancel()
        race = nil
        stage = .matching
        let token = session.playbackToken
        let epoch = CatalogRouting.shared.snapshot.transportEpoch
        arm(session)
        operation = Task { [weak self, weak session] in
            let next = try? await search.next()
            guard let self, let session, self.valid(session, token, epoch: epoch) else { return }
            if let next {
                session.replace(next, continuing: self.budget)
            } else {
                session.failOpening(search.lastFailure ?? failure)
            }
        }
    }

    func ready(waitForFrame: Bool) {
        if waitForFrame { stage = .firstFrame } else { cancel() }
    }
}
