import AVFoundation
import Foundation
import KazumiCore
import Observation

/// Owns speculation and fault recovery, never the visible player's lifetime.
@MainActor @Observable
final class PlaybackRecoveryCoordinator {
    struct Plan {
        let seed: Playlist
        let lookup: PlaybackLookup
        let target: MediaPreview.Target
        let race: SourceSelection
        let token: PlaybackToken
        let epoch: NetworkEpoch
    }

    let clock: PlaybackClock
    private(set) var recovering = false
    private(set) var failure: PlaybackFailure?
    @ObservationIgnored private(set) var refreshedAddress = false
    @ObservationIgnored private var lastAttempt: PlaybackFailure?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var recovery: Task<Void, Never>?
    @ObservationIgnored private var pathTask: Task<Void, Never>?
    @ObservationIgnored private var policy: PlaybackRecoveryPolicy
    @ObservationIgnored private var work = PlaybackSourceWork()
    @ObservationIgnored private var blockedURLs = Set<URL>()
    @ObservationIgnored private var blockedRoutes = Set<SourceSelection.Route>()
    var didSwitch: Bool { !blockedURLs.isEmpty }
    #if os(iOS)
    let standby: PlaybackStandby
    @ObservationIgnored private var verifiedLookup: PlaybackLookup?
    @ObservationIgnored private var triedRoutes = Set<SourceSelection.Route>()
    private let cadence: Duration = .milliseconds(250)
    #else
    private let cadence: Duration = .milliseconds(500)
    #endif

    init(clock: PlaybackClock) {
        self.clock = clock
        #if os(macOS)
        policy = .init(mode: .sustained)
        #else
        standby = PlaybackStandby(clock: clock)
        policy = .init(mode: .buffered)
        #endif
    }

    isolated deinit {
        watchdog?.cancel()
        recovery?.cancel()
        pathTask?.cancel()
        work.invalidate()
    }

    func observeNetwork(_ session: PlaybackSession) {
        let routing = CatalogRouting.shared
        let events = routing.changes()
        pathTask = Task { [weak self, weak session] in
            for await _ in events {
                guard !Task.isCancelled, let self, let session else { break }
                let snapshot = routing.snapshot
                session.engine.updateBuffer(snapshot.path)
                guard self.work.epoch != snapshot.transportEpoch else { continue }
                let configurationChanged =
                    self.work.epoch.configurationVersion != snapshot.transportEpoch.configurationVersion
                self.cancel()
                self.renew(snapshot)
                session.networkChanged(configurationChanged: configurationChanged)
            }
        }
    }

    func startEpisode(renewingRelay: Bool = false) {
        watchdog?.cancel()
        cancel()
        if renewingRelay {
            // Preserve the fault's start time and one-shot refresh allowance
            // across the new playback generation, until progress is stable.
            refreshedAddress = true
        } else {
            policy.reset()
            clearFault()
        }
        renew(CatalogRouting.shared.snapshot)
    }

    private func clearFault() {
        blockedURLs.removeAll()
        blockedRoutes.removeAll()
        refreshedAddress = false
        lastAttempt = nil
        failure = nil
    }

    private func renew(_ snapshot: NetworkSnapshot) {
        work.invalidate()
        work = PlaybackSourceWork(snapshot: snapshot)
        #if os(iOS)
        standby.start()
        verifiedLookup = nil
        triedRoutes.removeAll()
        #endif
    }

    func stop() {
        pathTask?.cancel()
        pathTask = nil
        stopMonitoring()
        work.invalidate()
    }

    func stopMonitoring() {
        watchdog?.cancel()
        watchdog = nil
        cancel()
        policy.reset()
    }

    func cancel(keepReady: Bool = false) {
        cancelHandoff()
        policy.interrupt()
        #if os(iOS)
        standby.reset(keepReady: keepReady)
        verifiedLookup?.cancelPending()
        #endif
    }

    private func cancelHandoff() {
        recovery?.cancel()
        recovery = nil
        recovering = false
    }

    func continueWaiting() {
        cancel()
        policy.wait(until: clock.now + .seconds(15))
    }

    func prepareForSeek(_ session: PlaybackSession) {
        #if os(iOS)
        if session.mayKeepStandbyForSeek {
            cancelHandoff()
            policy.interrupt()
            standby.didSeek(now: clock.now)
            return
        }
        #endif
        cancel()
    }

    func committedSeek() {
        policy.reset()
        clearFault()
    }

    func plan(
        for session: PlaybackSession, lookup: PlaybackLookup,
        resolve: @escaping @MainActor (PlayTrack) async throws -> URL,
        seed: Playlist, target: MediaPreview.Target, recovering: Bool
    ) -> Plan {
        #if os(iOS)
        if recovering, let verifiedLookup { lookup.reuseMatches(from: verifiedLookup) }
        #endif
        var excluded = blockedURLs
        if recovering, let url = session.resolvedURL { excluded.insert(url) }
        let race = SourceSelection(
            search: lookup, resolve: resolve, target: target, excluding: excluded, blocked: blockedRoutes,
            clock: clock, work: work)
        return Plan(
            seed: seed, lookup: lookup, target: target, race: race, token: session.playbackToken, epoch: work.epoch)
    }

    func accepts(_ plan: Plan, in session: PlaybackSession) -> Bool {
        session.accepts(plan.token) && work.valid && work.epoch == plan.epoch
            && CatalogRouting.shared.snapshot.transportEpoch == plan.epoch && !Task.isCancelled
    }

    func compared(_ plan: Plan) {
        #if os(iOS)
        triedRoutes = plan.race.attempted
        verifiedLookup = plan.lookup
        #endif
    }

    func adopted(
        _ candidate: SourceSelection.Candidate, plan: Plan, session: PlaybackSession,
        recovering: Bool, keepStandby: Bool
    ) {
        if recovering {
            refreshedAddress = candidate.queue.id == plan.seed.id
            if let url = session.resolvedURL { blockedURLs.insert(url) }
            if !refreshedAddress, let route = SourceSelection.Route(session.queue.binding) {
                blockedRoutes.insert(route)
            }
            failure = nil
            lastAttempt = nil
            policy.adopted(switched: !refreshedAddress, at: clock.now)
            watchdog?.cancel()
            renew(CatalogRouting.shared.snapshot)
        }
        #if os(iOS)
        verifiedLookup = plan.lookup
        let preview = candidate.preview
        let duration = preview.player.currentItem?.duration.seconds ?? 0
        let keep = !recovering && keepStandby && duration.isFinite && duration > preview.point + 6
        let target = MediaPreview.Target(
            position: preview.point, previousDuration: duration, intro: 0,
            heightLimit: session.engine.heightLimit, speed: Double(session.engine.speed))
        let spare = plan.race.runnerUp
        let finishing = plan.race.takeFinishing()
        if !keep || spare != nil || finishing != nil { plan.lookup.cancelPending() }
        standby.start()
        if keep, spare != nil || finishing != nil {
            standby.accept(spare, finishing: finishing, target: target, lookup: plan.lookup)
        } else {
            finishing?.cancel()
        }
        #endif
    }

    func monitor(_ session: PlaybackSession) {
        watchdog?.cancel()
        guard session.allowsSelection(recovering: true), session.resolvedURL?.isFileURL == false else { return }
        let token = session.playbackToken
        watchdog = Task { [weak self, weak session, clock, cadence] in
            while !Task.isCancelled {
                do { try await clock.sleep(for: cadence) } catch { return }
                guard let self, let session, session.accepts(token) else { return }
                self.checkProgress(session)
            }
        }
    }

    private func checkProgress(_ session: PlaybackSession) {
        let now = clock.now
        guard work.epoch == CatalogRouting.shared.snapshot.transportEpoch else { return }
        if session.seeking != nil || session.engine.isSeeking {
            prepareForSeek(session)
            return
        }
        guard session.mayRecover else {
            cancel(keepReady: session.showingSheet && session.mayPrepareStandby && session.canAutoSelect)
            return
        }
        let point = session.mediaPosition
        #if os(iOS)
        let prepare = session.mayPrepareStandby && session.canAutoSelect
        if prepare {
            standby.validate(now: now) { session.permitsRule($0) }
        } else {
            standby.reset()
            verifiedLookup?.cancelPending()
        }
        let prepared = standby.active
        #else
        let prepared = false
        #endif
        let hadFault = policy.deadline != nil
        // A relay can fail ahead of the playhead. Do not restart it while
        // playback advances, or speculate on any other site or episode.
        let relay = session.engine.usesRelay
        let relayFailure = session.engine.relayFailure
        let expired = relayFailure?.stage == .segment && relayFailure?.reason.status == 410
        let action = policy.observe(
            position: point, stalled: session.stalled && (!relay || expired), failed: session.canSkipStallWindow,
            prepared: prepared, now: now)
        if hadFault && policy.deadline == nil { clearFault() }
        if failure != nil {
            if !session.stalled && session.engine.playing { failure = nil } else { return }
        }
        switch action {
        case .playing:
            if recovery != nil { cancelHandoff(); return }
            #if os(iOS)
            if prepare { maintainStandby(session, at: point, now: now) }
            #endif
        case .waiting: return
        case .exhausted:
            cancelHandoff()
            exhausted(session)
        case .attempt(let deadline):
            if relay {
                guard now >= deadline, expired, let relayFailure, session.canRefreshAddress else { return }
                renewRelay(session, failure: relayFailure, at: now)
                return
            }
            guard recovery == nil, let plan = session.selectionPlan(recovering: true) else { return }
            recover(session, plan: plan, notBefore: deadline)
        }
    }

    private func renewRelay(_ session: PlaybackSession, failure: PlaybackFailure, at now: PlaybackClock.Instant) {
        guard let end = policy.deadline else { return }
        guard policy.takeRefresh(at: now) else {
            session.failOpening(failure, preserveCheckpoint: true)
            return
        }
        let resume = session.recoveryPosition
        session.save(playbackPosition: resume)
        session.open(
            session.index, resume: resume, keepChoice: true,
            continuing: RequestBudget(min(.seconds(15), end - now), timer: clock), renewingRelay: true)
    }

    // An HLS clock can advance across a missing fragment after a successful
    // seek. Confirm playable data at the saved point before accepting frames.
    func acceptsResume(_ session: PlaybackSession, at point: Double) -> Bool {
        let engine = session.engine
        guard refreshedAddress, engine.usesRelay else { return true }
        guard !engine.isSeeking, let item = engine.player.currentItem else { return false }
        switch engine.relayResumeResult {
        case .success:
            return MediaPreview.bufferedSeconds(item, at: point) >= 0.3
        case .failure(let failure):
            session.failOpening(failure, preserveCheckpoint: true)
            return false
        case nil:
            return false
        }
    }

    private func exhausted(_ session: PlaybackSession) {
        failure = lastAttempt ?? session.engine.failure ?? PlaybackFailure(.progress, .init(.stall))
        session.observations?.fail(failure)
        session.controls = true
        session.flash("自动恢复已停止，请重试或手动选择来源")
    }

    private func recover(_ session: PlaybackSession, plan: Plan, notBefore: PlaybackClock.Instant) {
        #if os(iOS)
        let busy = standby.pending != nil
        let warm = standby.take()
        let retry = standby.takeRetry(now: clock.now)
        let attempted = triedRoutes
        #endif
        let refresh = session.canRefreshAddress && policy.takeRefresh(at: clock.now)
        recovering = true
        recovery = Task { [weak self, weak session, clock] in
            #if os(iOS)
            defer { warm?.cancel() }
            #endif
            var alternative: SourceSelection.Candidate?
            if refresh { alternative = await plan.race.refresh(plan.seed) }
            if alternative == nil && plan.race.failure?.blocksAutomaticRetry != true
                && self?.policy.allowsAttempt(at: clock.now) == true && session?.canAutoSelect == true
                && !Task.isCancelled
            {
                #if os(iOS)
                alternative = await plan.race.recover(
                    seed: plan.seed, warm: warm, busy: busy, avoiding: attempted, retry: retry)
                #else
                alternative = try? await plan.race.best(seed: plan.seed)
                #endif
            }
            #if os(iOS)
            if let alternative, !Task.isCancelled {
                if let self, let session, self.accepts(plan, in: session), session.mayPrepareStandby,
                    session.mayRecover
                {
                    self.standby.keepForRetry(alternative)
                }
                do { try await clock.sleep(until: notBefore) } catch { return }
            }
            #endif
            guard let self, let session, self.accepts(plan, in: session) else { return }
            self.recovery = nil
            self.recovering = false
            guard session.mayRecover, session.stalled, self.policy.allowsAttempt(at: clock.now) else { return }
            if let alternative, session.usePreview(alternative, plan: plan, recovering: true) { return }
            self.lastAttempt = plan.race.failure
            self.policy.failed(at: clock.now)
            if self.lastAttempt?.blocksAutomaticRetry == true || !self.policy.allowsAttempt(at: clock.now)
                || !session.canAutoSelect
            {
                self.exhausted(session)
            }
        }
    }

    #if os(iOS)
    private func maintainStandby(_ session: PlaybackSession, at position: Double, now: ContinuousClock.Instant) {
        let engine = session.engine
        guard engine.playing, engine.duration > position + 6, let item = engine.player.currentItem else { return }
        let ahead = MediaPreview.bufferedSeconds(item, at: position)
        let speed = Double(engine.speed)
        let warning = standby.alignmentPoint(
            position: position, ahead: ahead, speed: speed, duration: engine.duration, now: now)
        if let point = warning, let ready = standby.ready {
            let target = MediaPreview.Target(
                position: point, previousDuration: engine.duration, intro: 0,
                heightLimit: engine.heightLimit, speed: speed)
            // If a seek exposes a stale address, allow a fresh provider
            // immediately instead of spending the remaining buffer on backoff.
            standby.prepare(inherited: true) {
                guard let aligned = try? await ready.preview.aligned(to: target) else { return nil }
                return .init(queue: ready.queue, preview: aligned)
            }
        } else if warning != nil || (standby.canPrepare(now: now) && ahead >= 2.5 * speed) {
            // Give the foreground player first use of the connection, then
            // decode just ahead of it. Never let a second stream play along.
            let aim = warning ?? min(position + min(6 * speed, ahead - 0.35), engine.duration - 3)
            guard let plan = session.selectionPlan(recovering: true, at: aim) else { return }
            let attempted = triedRoutes
            let retry = standby.takeRetry(now: now)
            verifiedLookup = plan.lookup
            standby.prepare { [weak self, weak session] in
                defer { plan.lookup.cancelPending() }
                let result = try? await plan.race.best(
                    seed: plan.seed, prefetch: true, avoiding: attempted, retry: retry)
                guard let self, let session, self.accepts(plan, in: session) else { return nil }
                if result == nil, let queue = plan.race.interruptedSeek,
                    let route = SourceSelection.Route(queue.binding), !attempted.contains(route)
                {
                    self.standby.rememberInterruptedSeek(queue)
                }
                self.triedRoutes.formUnion(plan.race.attempted)
                return result
            }
        }
    }

    #endif
}
