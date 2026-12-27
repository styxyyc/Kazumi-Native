#if os(macOS)
import Foundation

/// A monotonic interval for background checkpoints. Explicit events such as
/// pause, closing the window or changing episodes bypass this interval.
public struct MacPlaybackProgress: Sendable {
    private var lastWrite: ContinuousClock.Instant?

    public init() {}

    public func isDue(at now: ContinuousClock.Instant = .now) -> Bool {
        guard let lastWrite else { return true }
        return now - lastWrite >= .seconds(5)
    }

    public mutating func checkpoint(
        episode: Int, elapsed: Double, duration: Double, completed: Bool,
        diagnostic: Bool, ready: Bool, closed: Bool, finished: Bool, previous: PlaybackMark?,
        now: ContinuousClock.Instant = .now
    ) -> PlaybackMark? {
        guard ready, !closed, !finished || completed,
            (1...100_000).contains(episode), elapsed.isFinite, elapsed >= 0,
            elapsed > 0.25 || completed
        else { return nil }

        lastWrite = now
        guard !diagnostic else { return nil }
        let mark = PlaybackMark(episode: episode, elapsed: elapsed, duration: duration, completed: completed)
        // A pause, window close and quit may all report the same point. Do
        // not move that episode up the history again or change its sync date.
        if let previous, previous.episode == mark.episode, previous.elapsed == mark.elapsed,
            previous.duration == mark.duration, previous.completed == mark.completed
        { return nil }
        return mark
    }
}

/// Several quit requests can arrive while an asynchronous write or a failure
/// dialog is pending. Reply to AppKit once, and allow retry after cancellation.
@MainActor
public final class MacQuitCoordinator {
    public private(set) var pending = false

    public init() {}

    public func request(
        save: @escaping @MainActor () async throws -> Void,
        quitOnFailure: @escaping @MainActor (Error) -> Bool,
        reply: @escaping @MainActor (Bool) -> Void
    ) {
        guard !pending else { return }
        pending = true
        Task {
            let quit: Bool
            do {
                try await save()
                quit = true
            } catch {
                quit = quitOnFailure(error)
            }
            pending = false
            reply(quit)
        }
    }
}
#endif
