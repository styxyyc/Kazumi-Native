import Foundation

/// One fault can include a failed refresh and several short-lived handoffs.
/// Neither a different URL nor a single advancing frame starts a new budget.
public struct PlaybackRecoveryPolicy: Sendable {
    public enum Mode: Sendable { case buffered, sustained }
    public enum Action: Equatable, Sendable {
        case playing, waiting, attempt(notBefore: PlaybackClock.Instant), exhausted
    }

    private let mode: Mode
    private var window = BufferingWindow()
    private var last: Double?
    private var stable: (since: PlaybackClock.Instant, point: Double)?
    private var cooldown: PlaybackClock.Instant?
    private var failures = 0
    public private(set) var switches = 0
    public private(set) var refreshed = false
    public private(set) var deadline: PlaybackClock.Instant?

    public init(mode: Mode) { self.mode = mode }

    public mutating func reset() { self = Self(mode: mode) }

    /// Losing eligibility (e.g. an open sheet) clears the sampled stall,
    /// without granting additional retries on the same fault.
    public mutating func interrupt() {
        last = nil
        stable = nil
        window = BufferingWindow()
    }

    public mutating func wait(until time: PlaybackClock.Instant) {
        interrupt()
        cooldown = time
    }

    public mutating func observe(
        position: Double, stalled: Bool, failed: Bool, prepared: Bool, now: PlaybackClock.Instant
    ) -> Action {
        guard position.isFinite, position >= 0 else { interrupt(); return .waiting }
        let previous = last
        last = position
        let advancing = previous.map { position - $0 >= 0.05 } == true
        let frozen = previous.map { abs(position - $0) < 0.05 } == true
        let waiting = stalled && (frozen || failed)

        if !waiting {
            _ = window.recoveryDeadline(waiting: false, prepared: false, failed: false, now: now)
            if !stalled && advancing {
                if let stable {
                    if now - stable.since >= .seconds(8), position - stable.point >= 2 {
                        reset()
                        last = position
                    }
                } else {
                    stable = (now, position)
                }
            } else {
                stable = nil
            }
            return .playing
        }
        stable = nil
        guard allowsAttempt(at: now) else { return .exhausted }
        if let cooldown, now < cooldown { return .waiting }
        let handoff: PlaybackClock.Instant
        switch mode {
        case .buffered:
            guard
                let due = window.recoveryDeadline(
                    waiting: true, prepared: prepared, failed: failed, now: now)
            else { return .waiting }
            handoff = due
        case .sustained:
            guard failed || window.update(waiting: true, now: now) else { return .waiting }
            handoff = now
        }
        if deadline == nil { deadline = now + .seconds(45) }
        return .attempt(notBefore: handoff)
    }

    public func allowsAttempt(at now: PlaybackClock.Instant) -> Bool {
        switches < 2 && failures < 2 && (deadline.map { now < $0 } ?? true)
    }

    public mutating func takeRefresh(at now: PlaybackClock.Instant) -> Bool {
        guard !refreshed, deadline != nil, allowsAttempt(at: now) else { return false }
        refreshed = true
        return true
    }

    public mutating func failed(at now: PlaybackClock.Instant) {
        failures += 1
        wait(until: now + .seconds(mode == .sustained ? 12 : 8))
    }

    public mutating func adopted(switched: Bool, at now: PlaybackClock.Instant) {
        if switched { switches += 1 }
        failures = 0
        wait(until: now + .seconds(mode == .sustained ? 15 : 5))
    }
}
