import Foundation

/// A queued download consumes the caller's budget, but is not a connection
/// attempt. Transfer a freed slot to the oldest outstanding request.
public actor RequestGate {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private var slots: Int
    private var waiters: [Waiter] = []
    var waiting: Int { waiters.count }

    private let parent: RequestGate?

    public init(slots: Int, parent: RequestGate? = nil) {
        self.parent = parent
        precondition(slots > 0)
        self.slots = slots
    }

    public func perform<Value: Sendable>(_ operation: @Sendable () async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        if slots > 0 {
            slots -= 1
        } else {
            let id = UUID()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    waiters.append(Waiter(id: id, continuation: continuation))
                }
            } onCancel: {
                Task { await self.cancel(id) }
            }
        }
        defer {
            if waiters.isEmpty { slots += 1 } else { waiters.removeFirst().continuation.resume() }
        }
        try Task.checkCancellation()
        if let parent { return try await parent.perform(operation) }
        return try await operation()
    }

    private func cancel(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}
