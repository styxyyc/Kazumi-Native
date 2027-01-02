import AVFoundation
import Foundation
import KazumiCore
import Observation

/// Owns speculation and fault recovery, never the visible player's lifetime.
@MainActor @Observable
final class PlaybackRecoveryCoordinator {
    let clock: PlaybackClock
    private(set) var recovering = false
    private(set) var failure: PlaybackFailure?
    @ObservationIgnored private(set) var refreshedAddress = false
    @ObservationIgnored private var lastAttempt: PlaybackFailure?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var recovery: Task<Void, Never>?
    private let engine: AppleEngine
    private let routing: CatalogRouting
    private let paths: PlaybackPathMonitor
    @ObservationIgnored private var policy: PlaybackRecoveryPolicy
    @ObservationIgnored private var work: PlaybackSourceWork
    @ObservationIgnored private var blockedURLs = Set<URL>()
    @ObservationIgnored private var blockedRoutes = Set<SourceSelection.Route>()
    var didSwitch: Bool { !blockedURLs.isEmpty }
    @ObservationIgnored private var verifiedLookup: PlaybackLookup?
    @ObservationIgnored private var triedRoutes = Set<SourceSelection.Route>()
    #if os(iOS)
    let standby: PlaybackStandby
    private var reserve: PlaybackStandby? { standby }
    private let cadence: Duration = .milliseconds(250)
    #else
    private var reserve: PlaybackStandby? { nil }
    private let cadence: Duration = .milliseconds(500)
    #endif

    init(clock: PlaybackClock, engine: AppleEngine, routing: CatalogRouting) {
        self.engine = engine
        self.routing = routing
        paths = PlaybackPathMonitor(routing: routing)
        work = PlaybackSourceWork(snapshot: routing.snapshot)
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
        paths.stop()
        work.invalidate()
    }

    func observeNetwork(_ target: any PlaybackPathObserver) {
        paths.observe(target) { [weak self] snapshot in
            guard let self, work.epoch != snapshot.transportEpoch else { return nil }
            let changed = work.epoch.configurationVersion != snapshot.transportEpoch.configurationVersion
            cancel()
            renew(snapshot)
            return changed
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
        renew(routing.snapshot)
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
        reserve?.start()
        verifiedLookup = nil
        triedRoutes.removeAll()
    }

    func stop() {
        paths.stop()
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
        reserve?.reset(keepReady: keepReady)
        verifiedLookup?.cancelPending()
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

    func prepareForSeek(keepStandby: Bool) {
        if keepStandby, let standby = reserve {
            cancelHandoff()
            policy.interrupt()
            standby.didSeek(now: clock.now)
            return
        }
        cancel()
    }

    func committedSeek() {
        policy.reset()
        clearFault()
    }

    func plan(
        token: PlaybackToken, resolvedURL: URL?, lookup: PlaybackLookup,
        resolve: @escaping @MainActor (PlayTrack) async throws -> URL,
        seed: Playlist, target: MediaPreview.Target, recovering: Bool
    ) -> PlaybackPlan {
        if recovering, let verifiedLookup { lookup.reuseMatches(from: verifiedLookup) }
        var excluded = blockedURLs
        if recovering, let resolvedURL { excluded.insert(resolvedURL) }
        let race = SourceSelection(
            search: lookup, resolve: resolve, target: target, excluding: excluded, blocked: blockedRoutes,
            clock: clock, work: work)
        return PlaybackPlan(
            seed: seed, lookup: lookup, target: target, race: race, token: token, epoch: work.epoch)
    }

    func accepts(_ plan: PlaybackPlan, isCurrent: (PlaybackToken) -> Bool) -> Bool {
        isCurrent(plan.token) && work.valid && work.epoch == plan.epoch
            && routing.snapshot.transportEpoch == plan.epoch && !Task.isCancelled
    }

    func retains(_ lookup: PlaybackLookup?) -> Bool {
        lookup != nil && verifiedLookup === lookup
    }

    func compared(_ plan: PlaybackPlan) {
        guard reserve != nil else { return }
        triedRoutes = plan.race.attempted
        verifiedLookup = plan.lookup
    }

    func adopted(
        _ candidate: SourceSelection.Candidate, plan: PlaybackPlan, previousURL: URL?, binding: RuleBinding?,
        heightLimit: Int, speed: Double, recovering: Bool, keepStandby: Bool
    ) {
        if recovering {
            refreshedAddress = candidate.queue.id == plan.seed.id
            if let url = previousURL { blockedURLs.insert(url) }
            if !refreshedAddress, let route = SourceSelection.Route(binding) {
                blockedRoutes.insert(route)
            }
            failure = nil
            lastAttempt = nil
            policy.adopted(switched: !refreshedAddress, at: clock.now)
            watchdog?.cancel()
            renew(routing.snapshot)
        }
        guard let standby = reserve else { return }
        verifiedLookup = plan.lookup
        let preview = candidate.preview
        let duration = preview.duration
        let keep = !recovering && keepStandby && duration.isFinite && duration > preview.point + 6
        let aim = MediaPreview.Target(
            position: preview.point, previousDuration: duration, intro: 0,
            heightLimit: heightLimit, speed: speed)
        let spare = plan.race.runnerUp
        let finishing = plan.race.takeFinishing()
        if !keep || spare != nil || finishing != nil { plan.lookup.cancelPending() }
        standby.start()
        if keep, spare != nil || finishing != nil {
            standby.accept(spare, finishing: finishing, target: aim, lookup: plan.lookup)
        } else {
            finishing?.cancel()
        }
    }

    func monitor(_ target: any RecoveryTarget) {
        watchdog?.cancel()
        guard target.recoveryWindow.monitor else { return }
        let token = target.playbackToken
        watchdog = Task { [weak self, weak target, clock, cadence] in
            while !Task.isCancelled {
                do { try await clock.sleep(for: cadence) } catch { return }
                guard let self, let target, target.accepts(token) else { return }
                self.checkProgress(target)
            }
        }
    }

    private func checkProgress(_ target: any RecoveryTarget) {
        let now = clock.now
        guard work.epoch == routing.snapshot.transportEpoch else { return }
        let window = target.recoveryWindow
        if window.scrubbing || engine.isSeeking {
            prepareForSeek(keepStandby: window.mayKeepStandbyForSeek)
            return
        }
        guard window.mayRecover else {
            cancel(keepReady: window.showingSheet && window.mayPrepareStandby && window.canAutoSelect)
            return
        }
        let point = engine.output.mediaPosition
        let prepare = reserve != nil && window.mayPrepareStandby && window.canAutoSelect
        if prepare {
            reserve?.validate(now: now) { target.permitsRule($0) }
        } else {
            reserve?.reset()
            verifiedLookup?.cancelPending()
        }
        let prepared = reserve?.active == true
        let hadFault = policy.deadline != nil
        // A relay can fail ahead of the playhead. Do not restart it while
        // playback advances, or speculate on any other site or episode.
        let relay = engine.usesRelay
        let relayFailure = engine.relayFailure
        let expired = relayFailure?.stage == .segment && relayFailure?.reason.status == 410
        let action = policy.observe(
            position: point, stalled: engine.output.stalled && (!relay || expired), failed: window.canSkipStallWindow,
            prepared: prepared, now: now)
        if hadFault && policy.deadline == nil { clearFault() }
        if failure != nil {
            if !engine.output.stalled && engine.playing { failure = nil } else { return }
        }
        switch action {
        case .playing:
            if recovery != nil { cancelHandoff(); return }
            if prepare { maintainStandby(target, at: point, now: now) }
        case .waiting: return
        case .exhausted:
            cancelHandoff()
            exhausted(target)
        case .attempt(let deadline):
            if relay {
                guard now >= deadline, expired, let relayFailure, window.canRefreshAddress else { return }
                renewRelay(target, failure: relayFailure, at: now)
                return
            }
            guard recovery == nil, let plan = target.recoveryPlan(at: nil) else { return }
            recover(target, plan: plan, notBefore: deadline)
        }
    }

    private func renewRelay(_ target: any RecoveryTarget, failure: PlaybackFailure, at now: PlaybackClock.Instant) {
        guard let end = policy.deadline else { return }
        guard policy.takeRefresh(at: now) else {
            target.receive(.expired(failure))
            return
        }
        target.receive(.renew(RequestBudget(min(.seconds(15), end - now), timer: clock)))
    }

    private func exhausted(_ target: any RecoveryTarget) {
        let reason = lastAttempt ?? engine.failure ?? PlaybackFailure(.progress, .init(.stall))
        failure = reason
        target.receive(.exhausted(reason))
    }

    private func recover(_ target: any RecoveryTarget, plan: PlaybackPlan, notBefore: PlaybackClock.Instant) {
        let useStandby = reserve != nil
        let busy = reserve?.pending != nil
        let warm = reserve?.take()
        let retry = reserve?.takeRetry(now: clock.now)
        let attempted = triedRoutes
        let refresh = target.recoveryWindow.canRefreshAddress && policy.takeRefresh(at: clock.now)
        recovering = true
        recovery = Task { [weak self, weak target, clock] in
            defer { warm?.cancel() }
            var alternative: SourceSelection.Candidate?
            if refresh { alternative = await plan.race.refresh(plan.seed) }
            if alternative == nil && plan.race.failure?.blocksAutomaticRetry != true
                && self?.policy.allowsAttempt(at: clock.now) == true && target?.recoveryWindow.canAutoSelect == true
                && !Task.isCancelled
            {
                if useStandby {
                    alternative = await plan.race.recover(
                        seed: plan.seed, warm: warm, busy: busy, avoiding: attempted, retry: retry)
                } else {
                    // A failed race is reported through plan.race.failure below.
                    alternative = try? await plan.race.best(seed: plan.seed)
                }
            }
            if useStandby, let alternative, !Task.isCancelled {
                if let self, let target, self.accepts(plan, isCurrent: target.accepts), target.recoveryWindow.mayPrepareStandby,
                    target.recoveryWindow.mayRecover
                {
                    self.reserve?.keepForRetry(alternative)
                }
                do { try await clock.sleep(until: notBefore) } catch { return }
            }
            guard let self, let target, self.accepts(plan, isCurrent: target.accepts) else { return }
            self.recovery = nil
            self.recovering = false
            guard target.recoveryWindow.mayRecover, self.engine.output.stalled, self.policy.allowsAttempt(at: clock.now) else { return }
            if let alternative, target.recover(with: alternative, plan: plan) { return }
            self.lastAttempt = plan.race.failure
            self.policy.failed(at: clock.now)
            if self.lastAttempt?.blocksAutomaticRetry == true || !self.policy.allowsAttempt(at: clock.now)
                || !target.recoveryWindow.canAutoSelect
            {
                self.exhausted(target)
            }
        }
    }

    private func maintainStandby(_ target: any RecoveryTarget, at position: Double, now: ContinuousClock.Instant) {
        guard let standby = reserve, engine.playing, engine.duration > position + 6,
            let ahead = engine.output.bufferedSeconds(at: position) else { return }
        let speed = Double(engine.speed)
        let warning = standby.alignmentPoint(
            position: position, ahead: ahead, speed: speed, duration: engine.duration, now: now)
        if let point = warning, let ready = standby.ready {
            let aim = MediaPreview.Target(
                position: point, previousDuration: engine.duration, intro: 0,
                heightLimit: engine.heightLimit, speed: speed)
            // If a seek exposes a stale address, allow a fresh provider
            // immediately instead of spending the remaining buffer on backoff.
            standby.prepare(inherited: true) {
                // An expired spare may be discarded without interrupting playback.
                guard let aligned = try? await ready.preview.aligned(to: aim) else { return nil }
                return .init(queue: ready.queue, preview: aligned)
            }
        } else if warning != nil || (standby.canPrepare(now: now) && ahead >= 2.5 * speed) {
            // Give the foreground player first use of the connection, then
            // decode just ahead of it. Never let a second stream play along.
            let aim = warning ?? min(position + min(6 * speed, ahead - 0.35), engine.duration - 3)
            guard let plan = target.recoveryPlan(at: aim) else { return }
            let attempted = triedRoutes
            let retry = standby.takeRetry(now: now)
            verifiedLookup = plan.lookup
            standby.prepare { [weak self, weak target] in
                defer { plan.lookup.cancelPending() }
                let result = try? await plan.race.best(
                    seed: plan.seed, prefetch: true, avoiding: attempted, retry: retry)
                guard let self, let target, self.accepts(plan, isCurrent: target.accepts) else { return nil }
                if result == nil, let queue = plan.race.interruptedSeek,
                    let route = SourceSelection.Route(queue.binding), !attempted.contains(route)
                {
                    self.reserve?.rememberInterruptedSeek(queue)
                }
                self.triedRoutes.formUnion(plan.race.attempted)
                return result
            }
        }
    }

}
