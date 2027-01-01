#if canImport(KazumiECH)
import CFNetwork
import Foundation
import KazumiECH
import Synchronization

extension HTTPClient {
    // Called after catalog validation or explicit automatic artwork permission.
    func catalogPayload(
        _ request: URLRequest, category: RequestCategory, snapshot: NetworkSnapshot, budget: RequestBudget,
        catalogECH: CatalogECH = .standard
    ) async throws -> HTTPPayload {
        guard allowsPublicTransport, let url = request.url, CatalogECH.eligible(request, snapshot: snapshot),
            budget.remaining >= .seconds(3),
            !routing.prefersOrigin(url.host ?? "", snapshot: snapshot, now: budget.clock.now()),
            CatalogECH.direct(url)
        else { return try await fetch(request, category: category, snapshot: snapshot, budget: budget) }
        do {
            return try await fetch(
                request, category: category, snapshot: snapshot, budget: budget.limited(to: .seconds(2)))
        } catch {
            guard NetworkFailure.classify(error).connectionFailure else { throw error }
            try budget.check()
            guard snapshot.epoch == routing.snapshot.epoch else { throw CancellationError() }
            guard !routing.prefersOrigin(url.host ?? "", snapshot: snapshot, now: budget.clock.now()),
                CatalogECH.direct(url) else { throw error }
            if category == .publicCatalog {
                _ = measurements?.begin(category, request: request) { _, _ in (.catalogECH, .calendar) }
            }
            let config = try await catalogECH.configuration(snapshot.epoch, budget: budget)
            return try await catalogECH.read(request, config: config, budget: budget) { [routing] in
                routing.snapshot.epoch == snapshot.epoch && CatalogECH.direct(url)
                    && !routing.prefersOrigin(url.host ?? "", snapshot: snapshot, now: budget.clock.now())
            }
        }
    }
}

final class CatalogECH: Sendable {
    static let standard = CatalogECH()
    private let cached = Mutex<(NetworkEpoch, ContinuousClock.Instant, String)?>(nil)
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static func eligible(_ request: URLRequest, snapshot: NetworkSnapshot) -> Bool {
        guard snapshot.route == .system, snapshot.catalogEnabled, snapshot.catalogSources.mode == .automatic,
            snapshot.catalogSources.mirror == nil, let url = request.url,
            WebAddress.allowed(url), url.port == nil, url.fragment == nil, request.httpBodyStream == nil
        else { return false }
        if request.httpMethod == "GET" {
            return RequestCategory.publicCatalog.allowsAlternates(for: request)
                || RequestCategory.publicEpisodes.allowsAlternates(for: request)
                || (url.host == "lain.bgm.tv" && RequestCategory.artwork.allowsAlternates(for: request))
        }
        // Only the fixed, anonymous trending fallback. Never send typed queries or arbitrary filters.
        guard request.httpMethod == "POST", url.host == "api.bgm.tv",
            url.path(percentEncoded: true) == "/v0/search/subjects",
            let body = request.httpBody, (try? JSONValue(data: body)) == SearchOptions(sort: .heat).body,
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            items.count == 2, Set(items.map(\.name)) == ["limit", "offset"],
            items.allSatisfy({ ($0.value.flatMap(Int.init) ?? -1) >= 0 })
        else { return false }
        return request.allHTTPHeaderFields?.keys.allSatisfy {
            ["user-agent", "accept", "content-type", "cache-control"].contains($0.lowercased())
        } != false
    }

    // A PAC, proxy, ambiguous answer or unavailable configuration stays with URLSession.
    static func direct(_ url: URL) -> Bool {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue(),
            let choices = CFNetworkCopyProxiesForURL(url as CFURL, settings).takeRetainedValue() as? [[String: Any]],
            choices.count == 1, let type = choices.first?[kCFProxyTypeKey as String] as? String
        else { return false }
        return type == kCFProxyTypeNone as String
    }

    func configuration(_ epoch: NetworkEpoch, budget: RequestBudget) async throws -> String {
        if let value = cached.withLock({ $0 }), value.0 == epoch, value.1 > .now { return value.2 }
        let address = try WebAddress.checked("https://dns.alidns.com/resolve?name=crypto.cloudflare.com&type=65")
        let options = URLSessionConfiguration.ephemeral
        options.httpCookieStorage = nil
        options.urlCredentialStorage = nil
        options.urlCache = nil
        options.timeoutIntervalForResource = 2
        let session = URLSession(configuration: options, delegate: SafeRedirects(.none), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(from: address)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw NetworkFailure(.dns) }
        var data = Data()
        for try await byte in stream {
            guard data.count < 16384 else { throw NetworkFailure(.dns) }
            data.append(byte)
        }
        try budget.check()
        let record = try JSONValue(data: data)["Answer"].items.first { $0["type"].int == 65 }
        guard let field = record?["data"].text.split(separator: " ").first(where: { $0.hasPrefix("ech=") }),
            let bytes = Data(base64Encoded: String(field.dropFirst(4)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))),
            (5...2048).contains(bytes.count) else { throw NetworkFailure(.dns) }
        let config = "ecl:" + bytes.base64EncodedString()
        let lifetime = min(300, max(0, record?["TTL"].int ?? 0))
        cached.withLock { $0 = (epoch, .now + .seconds(lifetime), config) }
        return config
    }

    func read(
        _ request: URLRequest, config: String, budget: RequestBudget, current: @Sendable @escaping () -> Bool
    ) async throws -> HTTPPayload {
        let cancellation = Cancellation()
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HTTPPayload, Error>) in
                queue.addOperation {
                    continuation.resume(with: Result {
                        guard current(), !cancellation.stopped else { throw CancellationError() }
                        return try Self.transfer(request, config, budget, cancellation)
                    })
                }
            }
        } onCancel: {
            cancellation.stop()
        }
        try budget.check()
        guard current() else { throw CancellationError() }
        return result
    }

    private final class Cancellation: Sendable {
        private let flag = Mutex(false)
        var stopped: Bool { flag.withLock { $0 } }
        func stop() { flag.withLock { $0 = true } }
    }

    private static func transfer(
        _ request: URLRequest, _ config: String, _ budget: RequestBudget, _ cancellation: Cancellation
    ) throws -> HTTPPayload {
        guard let url = request.url, request.httpBodyStream == nil,
            (request.httpMethod == "GET" && request.httpBody == nil)
                || (url.path == "/v0/search/subjects" && request.httpMethod == "POST" && request.httpBody != nil)
        else { throw NetworkFailure(.policy) }
        let time = budget.remaining.components
        let ms = Int(time.seconds * 1000 + time.attoseconds / 1_000_000_000_000_000)
        guard ms > 0 else { throw NetworkFailure(.connect) }
        let result = (request.httpBody ?? Data()).withUnsafeBytes { bytes in
            kz_catalog_ech(
                url.absoluteString, HTTPClient.userAgent, config,
                bytes.isEmpty ? nil : bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, ms,
                { opaque in
                    guard let opaque else { return 1 }
                    return Unmanaged<Cancellation>.fromOpaque(opaque).takeUnretainedValue().stopped ? 1 : 0
                }, Unmanaged.passUnretained(cancellation).toOpaque())
        }
        defer { free(result.bytes) }
        if cancellation.stopped { throw CancellationError() }
        if result.trust_error != 0 { throw NetworkFailure(.tls) }
        if result.overflow != 0 { throw MediaError.tooLarge }
        guard result.verified == 1, result.status > 0 else { throw NetworkFailure(.connect) }
        guard (200..<300).contains(result.status) else { throw NetworkFailure.http(result.status) }
        guard let bytes = result.bytes else { throw NetworkFailure(.invalidData) }
        return HTTPPayload(data: Data(bytes: bytes, count: result.count), cacheControl: "no-store", usedAlternateTransport: true)
    }
}
#endif
