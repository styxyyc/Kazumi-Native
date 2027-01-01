import Foundation

/// Explicit, read-only checks. No user query, media URL, arbitrary image or
/// account input is accepted. The configured metadata and repository sources
/// obey the same selection and validation as ordinary requests.
public struct PublicNetworkProbes: Sendable {
    private typealias Row = NetworkDiagnostic
    private let source: HTTPClient
    public init(http: HTTPClient = .shared) { source = http }

    private struct Run: Sendable {
        let http: HTTPClient
        let meter: DiagnosticMetrics
        let snapshot: NetworkSnapshot

        init(_ source: HTTPClient) {
            meter = DiagnosticMetrics()
            http = HTTPClient(probing: source, measurements: meter)
            snapshot = source.routing.snapshot
        }

        func check() throws {
            try Task.checkCancellation()
            guard snapshot.epoch == http.routing.snapshot.epoch else { throw CancellationError() }
        }

        func measure<T: Sendable>(
            _ step: Row.Step, target: Row.Target? = nil, limit: Duration,
            _ operation: @escaping @Sendable () async throws -> (T, Row.Target)
        ) async throws -> (T?, Row) {
            try check()
            let start = ContinuousClock.now
            let mode = Row.Mode(snapshot.route)
            let result: Row.Result
            let value: T?
            var selected = target
            var status: Int?
            do {
                let validated = try await withThrowingTaskGroup(of: (T, Row.Target).self) { tasks in
                    tasks.addTask {
                        try await DiagnosticMetrics.$phase.withValue(step) { try await operation() }
                    }
                    tasks.addTask {
                        try await Task.sleep(for: limit); throw URLError(.timedOut)
                    }
                    defer { tasks.cancelAll() }
                    guard let first = try await tasks.next() else { throw CancellationError() }
                    return first
                }
                value = validated.0
                selected = validated.1
                result = .validated
            } catch {
                let failure = NetworkFailure.classify(error, proxy: mode == .proxy)
                if failure.kind == .cancelled { throw CancellationError() }
                value = nil
                result = .failed(failure.kind)
                status = failure.status
            }
            try check()
            let (evidence, order) = meter.take(step, target: selected)
            let row = Row(
                step, target: selected ?? evidence?.target ?? (order.count == 1 ? order[0] : .unknown),
                mode: mode, result: result, proxyObserved: evidence?.proxy ?? false,
                status: status ?? evidence?.status, elapsed: start.duration(to: .now),
                networkMilliseconds: evidence?.milliseconds, attemptedTargets: order)
            return (value, row)
        }
    }

    public func calendar() async throws -> NetworkDiagnostic {
        let run = Run(source)
        let (_, row) = try await run.measure(.calendar, limit: .seconds(8)) {
            let api = Bangumi(http: run.http).scoped()
            _ = try await api.calendar()
            return (true, api.operation?.target ?? .unknown)
        }
        return row
    }

    /// Same fixed public test subject as the online catalogue check.
    /// Probe exactly the selected path. A fallback must never appear to
    /// confirm that the requested accelerator was reachable.
    public func artwork(
        accelerated: Bool, allowAcceleration: Bool, cache: URLCache? = nil,
        decode: @escaping @Sendable (Data) -> Bool
    ) async throws -> [NetworkDiagnostic] {
        let run = Run(source)
        let step: Row.Step = accelerated ? .accelerated : .original
        let target: Row.Target = accelerated ? .accelerated : .original
        if accelerated && !allowAcceleration {
            return [Row(step, target: target, mode: .local, result: .skipped)]
        }
        let url = try WebAddress.checked("https://lain.bgm.tv/r/400/pic/cover/l/13/c5/400602_ZI8Y9.jpg")
        let address = accelerated ? try ArtworkRequestScheduler.acceleratedURL(url) : url
        let original = PublicResourcePolicy.imageRequest(url)
        let request = PublicResourcePolicy.imageRequest(address)
        var rows: [Row] = []
        if let cache {
            let hit = ArtworkResponse.read(address, in: cache, now: Date()).map { decode($0.bytes) } ?? false
            rows.append(Row(step, target: target, mode: .local, result: hit ? .cached : .absent))
        }
        let (_, result) = try await run.measure(step, target: target, limit: .seconds(8)) {
            let candidate = RequestCandidate<Bool>(
                host: address.host ?? "", gate: ArtworkRequestScheduler.downloads
            ) {
                snapshot, budget in
                let response = try await run.http.fetch(
                    request, category: .artwork, snapshot: snapshot, budget: budget,
                    limit: ArtworkResponse.byteLimit)
                guard decode(response.data) else { throw NetworkFailure(.invalidData) }
                return ValidatedResponse(value: true)
            }
            let valid = try await run.http.executor.run(
                [candidate], original: original, category: .artwork,
                service: .artwork, snapshot: run.snapshot, budget: RequestBudget(.seconds(8)))
            return (valid, target)
        }
        rows.append(result)
        return rows
    }

    public func rules(
        _ address: String, mode: RuleSourceMode, store: RuleSnapshotStore? = nil,
        includeFile: Bool = true
    ) async throws -> [NetworkDiagnostic] {
        let run = Run(source)
        let official = address.trimmed.isEmpty || address.trimmed == RuleRepository.official
        var rows: [Row] = []
        let prior = official ? await store?.diagnosticBaseline() : nil
        // No ticket, write, installation, or fallback to a stale snapshot.
        let previous = prior.flatMap { try? RuleCatalogIndex(data: $0.data) }
        if official, store != nil {
            let now = Date()
            let state: Row.Result
            if let prior, prior.usable(at: now), previous != nil, mode.endpoints.contains(prior.source) {
                state = now.timeIntervalSince(prior.date) < 6 * 3600 ? .cached : .stale
            } else {
                state = .absent
            }
            rows.append(
                Row(
                    .index, target: state == .absent ? .unknown : .init(prior?.source),
                    mode: .local, result: state))
        }
        let (selection, index) = try await run.measure(
            .index, target: official ? nil : .custom, limit: .seconds(10)
        ) {
            let repository = try RuleRepository(
                address.trimmed, mode: mode,
                refresh: true, http: run.http, publication: .reviewed)
            let catalog = try await repository.catalog(pinnedTo: run.snapshot.epoch)
            if let previous { try catalog.checkVersions(against: previous) }
            guard let item = catalog.rules.first, catalog.invalidCount == 0 else {
                throw NetworkFailure(.invalidData)
            }
            return ((repository, item), .init(item.receipt?.source))
        }
        rows.append(index)
        guard includeFile else { return rows }
        guard let (repository, item) = selection else {
            rows.append(Row(.rule, target: .unknown, mode: .local, result: .skipped))
            return rows
        }
        let (_, file) = try await run.measure(
            .rule, target: official ? nil : .custom, limit: .seconds(10)
        ) {
            let (rule, endpoint) = try await repository.verifiedDownload(item)
            guard rule.canExecute && !rule.deprecated else { throw NetworkFailure(.invalidData) }
            return (true, .init(endpoint))
        }
        rows.append(file)
        return rows
    }
}
