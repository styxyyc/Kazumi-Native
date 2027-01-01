import Foundation

struct ValidatedResponse<Value: Sendable>: Sendable {
    let value: Value
    var fromNetwork = true
}

/// Adapters construct candidates from known endpoints and return only validated values.
/// The executor never copies URL parameters, headers or a body between candidates.
struct RequestCandidate<Value: Sendable>: Sendable {
    let host: String
    var gate: RequestGate? = nil
    let load: @Sendable (NetworkSnapshot, RequestBudget) async throws -> ValidatedResponse<Value>
}

struct RequestExecutor: Sendable {
    let routing: CatalogRouting
    let health: EndpointHealth

    init(routing: CatalogRouting, clock: NetworkClock = NetworkClock()) {
        self.routing = routing
        health = EndpointHealth(routing: routing, clock: clock)
    }

    private enum Event<Value: Sendable>: Sendable {
        case result(Int, Result<ValidatedResponse<Value>, NetworkFailure>)
        case started(Int), hedge, invalidated
    }

    private struct Attempt {
        let permit: EndpointHealth.Permit
        let work: Task<Void, Never>
        let timer: Task<Void, Never>
        var started: Bool

        func cancel() {
            work.cancel()
            timer.cancel()
        }
    }

    /// Use one event stream for completions, timeouts and path changes. A slow or
    /// non-cooperative cancelled loader has no access to the winning result or to health.
    func run<Value: Sendable>(
        _ candidates: [RequestCandidate<Value>], original: URLRequest, category: RequestCategory,
        service: EndpointHealth.Service, snapshot: NetworkSnapshot, budget: RequestBudget,
        hedgeAfter: Duration? = nil, preferFirst: Bool = false,
        lowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    ) async throws -> Value {
        var attempts = Attempts()
        return try await run(
            candidates, original: original, category: category, service: service, snapshot: snapshot,
            budget: budget, attempts: &attempts, hedgeAfter: hedgeAfter, preferFirst: preferFirst, lowPower: lowPower)
    }

    // A handover may discard the active requests. It must not refill their slots.
    struct Attempts {
        fileprivate var remaining = 3
        var available: Bool { remaining > 0 }
    }

    func run<Value: Sendable>(
        _ candidates: [RequestCandidate<Value>], original: URLRequest, category: RequestCategory,
        service: EndpointHealth.Service, snapshot: NetworkSnapshot, budget: RequestBudget, attempts: inout Attempts,
        hedgeAfter: Duration? = nil, preferFirst: Bool = false,
        lowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    ) async throws -> Value {
        try budget.check()
        guard let origin = original.url, WebAddress.allowed(origin), !candidates.isEmpty,
            candidates.count <= routing.policy.candidateLimit(category),
            (candidates.count == 1 && candidates.first?.host == origin.host)
                || routing.policy.allowsAlternates(category, for: original)
        else { throw NetworkFailure(.policy) }
        if !snapshot.catalogEnabled && [.publicCatalog, .publicEpisodes, .search, .artwork].contains(category) {
            throw NetworkFailure(.policy)
        }
        guard snapshot.route != .invalid else { throw NetworkFailure(.policy, proxy: true) }
        guard snapshot.path?.status != .unsatisfied else { throw NetworkFailure(.offline) }
        let proxy = snapshot.route != .system
        // The first path sample may only arrive after the user opens a page.
        // Leave time for a serial fallback without racing on a possibly metered link.
        let serial =
            lowPower || snapshot.path?.status != .satisfied || snapshot.path?.constrained == true
            || snapshot.path?.metered == true
        let (events, sender) = AsyncStream<Event<Value>>.makeStream()
        let changes = routing.changes()
        let observer = Task {
            for await _ in changes where routing.snapshot.epoch != snapshot.epoch {
                sender.yield(.invalidated)
                return
            }
        }
        var hedge: Task<Void, Never>?
        var active: [Int: Attempt] = [:]
        defer {
            sender.finish()
            observer.cancel()
            hedge?.cancel()
            for attempt in active.values { attempt.cancel() }
        }

        var queue:
            [(candidate: RequestCandidate<Value>, key: EndpointHealth.Key, priority: EndpointHealth.Priority)] = []
        for candidate in candidates {
            let key = EndpointHealth.Key(snapshot, category, candidate.host)
            queue.append((candidate, key, await health.priority(key)))
        }
        // Respect index affinity and the user's explicit accelerator preference.
        // Open circuits still apply to the preferred host.
        let originFirst =
            candidates.first?.host == origin.host
            && routing.prefersOrigin(origin.host ?? "", snapshot: snapshot, now: budget.clock.now())
        let firstUnpinned = preferFirst || originFirst ? 1 : 0
        queue[firstUnpinned...].sort { $0.priority.precedes($1.priority) }

        var capacity = 1
        var next = 0
        var lastFailure = NetworkFailure(.connect, proxy: proxy)
        var iterator = events.makeAsyncIterator()
        do {
            while true {
                try Task.checkCancellation()
                guard snapshot.epoch == routing.snapshot.epoch else { throw CancellationError() }
                while active.count < capacity && attempts.available && next < queue.count && budget.remaining > .zero
                {
                    let index = next
                    next += 1
                    let entry = queue[index]
                    guard let permit = try await health.acquire(entry.key, service: service) else { continue }
                    // Reserve a slot only after the endpoint passes the circuit breaker.
                    let slots = min(attempts.remaining, queue.count - index)
                    attempts.remaining -= 1
                    let left = budget.remaining
                    // Leave at least one slot and a slice of time for the third endpoint.
                    let duration: Duration
                    if serial || hedgeAfter == nil {
                        duration = left / slots
                    } else {
                        duration = slots > 2 ? left * 2 / 3 : left
                    }
                    let slice = budget.limited(to: duration)
                    let work = Task {
                        do {
                            try slice.check()
                            guard routing.snapshot.epoch == snapshot.epoch else { throw CancellationError() }
                            let value: ValidatedResponse<Value>
                            if let gate = entry.candidate.gate {
                                value = try await gate.perform {
                                    try slice.check()
                                    guard routing.snapshot.epoch == snapshot.epoch else {
                                        throw CancellationError()
                                    }
                                    try await health.validate(permit, service: service)
                                    sender.yield(.started(index))
                                    return try await entry.candidate.load(snapshot, slice)
                                }
                            } else {
                                value = try await entry.candidate.load(snapshot, slice)
                            }
                            try slice.check()
                            sender.yield(.result(index, .success(value)))
                        } catch {
                            let failure = NetworkFailure.classify(error, proxy: proxy)
                            if failure.kind == .rateLimit {
                                await health.recordLimit(failure, service: service)
                            }
                            sender.yield(.result(index, .failure(failure)))
                        }
                    }
                    let timer = Task {
                        do {
                            try await slice.clock.sleep(slice.deadline)
                            sender.yield(.result(index, .failure(NetworkFailure(.connect, proxy: proxy))))
                        } catch { /* 计时取消后不再上报超时。 */ }
                    }
                    active[index] = Attempt(
                        permit: permit, work: work, timer: timer, started: entry.candidate.gate == nil)
                    if hedge == nil, !serial, attempts.available, next < queue.count, let hedgeAfter {
                        let start = budget.clock.now() + hedgeAfter
                        hedge = Task {
                            do {
                                try await budget.clock.sleep(start)
                                sender.yield(.hedge)
                            } catch { /* 取消等待后不再启动下一候选。 */ }
                        }
                    }
                }
                guard !active.isEmpty else { throw lastFailure }
                guard let event = await iterator.next() else { throw CancellationError() }
                try Task.checkCancellation()
                guard routing.snapshot.epoch == snapshot.epoch else { throw CancellationError() }
                switch event {
                case .invalidated: throw CancellationError()
                case .started(let index): active[index]?.started = true
                case .hedge:
                    capacity = 2
                case let .result(index, result):
                    guard let attempt = active.removeValue(forKey: index) else { continue }
                    attempt.cancel()
                    switch result {
                    case .success(let response):
                        guard budget.remaining > .zero else {
                            await health.finish(attempt.permit, .ignored, service: service)
                            throw NetworkFailure(.connect, proxy: proxy)
                        }
                        await health.finish(
                            attempt.permit, response.fromNetwork ? .validated : .ignored, service: service)
                        for other in active.values {
                            other.cancel()
                            await health.finish(other.permit, .ignored, service: service)
                        }
                        try Task.checkCancellation()
                        guard routing.snapshot.epoch == snapshot.epoch else { throw CancellationError() }
                        return response.value
                    case .failure(let failure):
                        await health.finish(
                            attempt.permit, attempt.started ? .failed(failure) : .ignored, service: service)
                        if failure.kind == .cancelled { throw CancellationError() }
                        // Only an already approved, distinct public endpoint can
                        // replace a TLS failure. Never retry the failed handshake,
                        // relax trust, or switch away from an explicit proxy.
                        let independentTLS =
                            failure.kind == .tls && !proxy && !failure.proxy
                            && candidates.count > 1 && routing.policy.allowsAlternates(category, for: original)
                            && Set(candidates.map(\.host)).count == candidates.count
                        guard failure.permitsAlternate || independentTLS else { throw failure }
                        // A final timeout cannot explain a rejected publication.
                        if lastFailure.kind != .ruleMismatch
                            && (lastFailure.kind != .tls || failure.kind == .ruleMismatch)
                        {
                            lastFailure = failure
                        }
                    }
                }
            }
        } catch {
            for attempt in active.values {
                attempt.cancel()
                await health.finish(attempt.permit, .ignored, service: service)
            }
            throw error
        }
    }
}
