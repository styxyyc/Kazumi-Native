import Foundation

/// A monotonic clock shared by playback budgets, grace periods and checkpoints.
/// Test drivers can deliver a late wake-up even after cancellation.
public struct PlaybackClock: Sendable {
    public typealias Instant = ContinuousClock.Instant
    private let read: @Sendable () -> Instant
    private let wait: @Sendable (Instant) async throws -> Void

    public init(
        now: @escaping @Sendable () -> Instant = { .now },
        sleep: @escaping @Sendable (Instant) async throws -> Void = { try await ContinuousClock().sleep(until: $0) }
    ) {
        read = now
        wait = sleep
    }

    public var now: Instant { read() }

    public func sleep(until instant: Instant) async throws {
        try Task.checkCancellation()
        try await wait(instant)
        try Task.checkCancellation()
    }

    public func sleep(for interval: Duration) async throws {
        try await sleep(until: now + interval)
    }
}
