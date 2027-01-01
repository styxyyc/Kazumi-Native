import Foundation
import Synchronization

extension NetworkSnapshot {
    public var catalogSources: PublicCatalogSources { source(default: PublicCatalogSources()) }
}

extension CatalogRouting {
    public func setCatalogSources(_ value: PublicCatalogSources) {
        selectSource(value, default: PublicCatalogSources())
    }
}

/// One user operation, including fallback calls and any pages skipped by a grid.
/// All attempts see the same route, budget and most restrictive cache deadline.
public final class CatalogOperation: Sendable {
    let snapshot: NetworkSnapshot
    let budget: RequestBudget
    let routing: CatalogRouting
    private let selected = Mutex<NetworkDiagnostic.Target?>(nil)
    var target: NetworkDiagnostic.Target? { selected.withLock { $0 } }
    private let limit = Mutex<Date?>(nil)
    public var cacheExpiry: Date? { limit.withLock { $0 } }
    public var serial: Bool {
        snapshot.path?.constrained == true || snapshot.path?.metered == true
            || ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    public var epoch: NetworkEpoch { snapshot.epoch }
    public var current: Bool { routing.snapshot.epoch == snapshot.epoch }

    public init(routing: CatalogRouting = .shared, budget: RequestBudget = .init(.seconds(8))) {
        self.routing = routing
        self.snapshot = routing.snapshot
        self.budget = budget
    }

    func accept(_ target: NetworkDiagnostic.Target, expiry: Date?) {
        selected.withLock { $0 = target }
        restrictCache(expiry)
    }

    func restrictCache(_ expiry: Date?) {
        guard let expiry else { return }
        limit.withLock { $0 = min($0 ?? expiry, expiry) }
    }

}

/// A mirror receives a newly built, anonymous request for a known public path.
/// Search compatibility (including the keyword in the path) stays on the origin.
enum PublicCatalogPolicy {
    static func candidates(
        for original: URLRequest, category: RequestCategory,
        sources: PublicCatalogSources = .init()
    ) throws -> [URLRequest] {
        guard let url = original.url, WebAddress.allowed(url), url.port == nil, url.fragment == nil,
            original.allHTTPHeaderFields?.keys.allSatisfy({
                ["accept", "accept-language", "user-agent", "cache-control", "content-type"].contains(
                    $0.lowercased())
            }) != false
        else { throw NetworkFailure(.policy) }
        switch category {
        case .search:
            let method = original.httpMethod
            let path = url.path(percentEncoded: true)
            let search = method == "POST" && path == "/v0/search/subjects" && original.httpBody != nil
            let title =
                method == "GET" && path.hasPrefix("/search/subject/") && path.split(separator: "/").count == 3
                && original.httpBody == nil
            guard url.host == "api.bgm.tv", (search || title) else { throw NetworkFailure(.policy) }
        case .publicEpisodes:
            let parts = url.path(percentEncoded: true).split(separator: "/")
            let legacy =
                url.host == "api.bgm.tv" && url.query == nil && original.httpMethod == "GET"
                && original.httpBody == nil && parts.count == 3 && parts[0] == "subject" && parts[2] == "ep"
                && Int(parts[1]).map { $0 > 0 } == true
            guard category.allowsAlternates(for: original) || legacy else { throw NetworkFailure(.policy) }
        case .publicCatalog:
            guard category.allowsAlternates(for: original) else { throw NetworkFailure(.policy) }
        default:
            throw NetworkFailure(.policy)
        }
        guard category.allowsAlternates(for: original), let base = sources.mirrorBase(for: url)
        else { return [original] }
        guard var destination = URLComponents(url: base, resolvingAgainstBaseURL: false),
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { throw NetworkFailure(.policy) }
        destination.path = destination.path + parts.path.dropFirst()
        destination.queryItems = parts.queryItems
        guard let address = destination.url, WebAddress.sameOrigin(base, address) else {
            throw NetworkFailure(.policy)
        }
        var mirror = URLRequest(url: address)
        mirror.setValue("application/json", forHTTPHeaderField: "Accept")
        return sources.mode == .preferMirror ? [mirror, original] : [original, mirror]
    }
}

extension Bangumi {
    /// Independent resources on the same detail page share a network snapshot,
    /// not a deadline. A resource's own pagination and retries keep its deadline.
    public func independentResource() throws -> Self {
        guard let operation else { return scoped() }
        try Task.checkCancellation()
        let child = CatalogOperation(
            routing: http.routing, budget: RequestBudget(.seconds(8), clock: operation.budget.clock))
        guard operation.routing === http.routing, child.epoch == operation.epoch else { throw CancellationError() }
        return Self(http: http, operation: child)
    }

    func read<Value: Sendable>(
        _ request: URLRequest, category: RequestCategory = .publicCatalog,
        reserve: Duration = .zero, retry: Bool = true,
        validate: @escaping @Sendable (JSONValue) throws -> Value
    ) async throws -> Value {
        let op = operation ?? CatalogOperation(routing: http.routing)
        guard op.current, op.routing === http.routing else { throw CancellationError() }
        let policy = op.snapshot.catalogSources
        let sources = try PublicCatalogPolicy.candidates(for: request, category: category, sources: policy)
        typealias Result = (value: Value, expiry: Date?, target: NetworkDiagnostic.Target)
        let candidates = sources.map { source in
            RequestCandidate<Result>(host: source.url?.host ?? "") { snapshot, budget in
                let started = Date()
                #if canImport(KazumiECH)
                let data = try await http.catalogPayload(source, category: category, snapshot: snapshot, budget: budget)
                #else
                let data = try await http.fetch(source, category: category, snapshot: snapshot, budget: budget)
                #endif
                let value = try validate(JSONValue(data: data.data))
                try budget.check()
                let target: NetworkDiagnostic.Target =
                    data.usedAlternateTransport ? .catalogECH : (source.url == request.url ? .catalog : .catalogMirror)
                return ValidatedResponse(value: (value, data.cacheExpiry(at: started), target))
            }
        }
        let time = op.budget.remaining
        // Next's fallback is a search at the original host. Give the public
        // mirror time to finish when that host is also unreachable.
        let builtIn = sources.count > 1 && policy.mirror == nil
        let reserved = builtIn && request.url?.host == "next.bgm.tv" ? min(reserve, .seconds(1)) : reserve
        let overall = op.budget.limited(to: max(time / 2, time - reserved))
        let canRetry =
            retry && request.httpMethod == "GET" && sources.count == 1 && category.allowsAlternates(for: request)
            && time >= .seconds(1)
        let winner: Result
        do {
            // A retry against the same origin cannot outrun a slow response by
            // cutting it short. Only a distinct fallback gets reserved time.
            winner = try await http.executor.run(
                candidates, original: request, category: category, service: .catalog,
                snapshot: op.snapshot, budget: overall, hedgeAfter: .milliseconds(builtIn ? 300 : 800),
                preferFirst: policy.mode == .preferMirror)
        } catch {
            try Task.checkCancellation()
            guard op.current else { throw CancellationError() }
            guard canRetry, NetworkFailure.classify(error).transient,
                overall.remaining > .milliseconds(400)
            else { throw error }
            try await overall.clock.sleep(overall.clock.now() + .milliseconds(300))
            winner = try await http.executor.run(
                candidates, original: request, category: category, service: .catalog,
                snapshot: op.snapshot, budget: overall)
        }
        // Only the winning response contributes cache policy or diagnostic evidence.
        try Task.checkCancellation()
        guard op.current else { throw CancellationError() }
        op.accept(winner.target, expiry: winner.expiry)
        return winner.value
    }
}

extension ArtworkRequestScheduler {
    public static func catalog(http: HTTPClient) -> Self {
        #if canImport(KazumiECH)
        var scheduler = Self(http: http)
        scheduler.originReader = { request, snapshot, budget in
            try await http.catalogPayload(request, category: .artwork, snapshot: snapshot, budget: budget)
        }
        return scheduler
        #else
        return Self(http: http)
        #endif
    }
}
