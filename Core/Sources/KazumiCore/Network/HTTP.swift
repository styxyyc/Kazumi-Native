import Foundation
import Synchronization

public final class SafeRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    enum Scope {
        case standard, sameOrigin, artwork, none

        init(managed category: RequestCategory) {
            switch category {
            case .artwork: self = .artwork
            case .customRepository: self = .sameOrigin
            default: self = .none
            }
        }
    }
    private let scope: Scope
    private let attempt: DiagnosticMetrics.Attempt?
    private let observeProxy: (@Sendable (String) -> Void)?
    public override init() {
        scope = .standard
        attempt = nil
        observeProxy = nil
        super.init()
    }
    init(
        _ scope: Scope, attempt: DiagnosticMetrics.Attempt? = nil,
        observeProxy: (@Sendable (String) -> Void)? = nil
    ) {
        self.observeProxy = observeProxy
        self.scope = scope
        self.attempt = attempt
        super.init()
    }
    /// The managed session denies redirects by default. Grant exceptions
    /// to this task only, never to a reused connection.
    static func bytes(
        for request: URLRequest, in session: URLSession, managed: RequestCategory?,
        attempt: DiagnosticMetrics.Attempt? = nil,
        observeProxy: (@Sendable (String) -> Void)? = nil
    )
        async throws -> (URLSession.AsyncBytes, URLResponse)
    {
        let policy = managed.map { SafeRedirects(.init(managed: $0), attempt: attempt, observeProxy: observeProxy) }
        return try await session.bytes(for: request, delegate: policy)
    }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics
    ) {
        attempt?.finish(metrics)
        guard let observeProxy else { return }
        for transaction in metrics.transactionMetrics
        where transaction.resourceFetchType == .networkLoad && transaction.isProxyConnection {
            if let host = transaction.request.url?.host { observeProxy(host) }
        }
    }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let original = task.originalRequest else { completionHandler(nil); return }
        if scope == .artwork && response.url != original.url { completionHandler(nil); return }
        completionHandler(Self.redirect(original, to: request, scope: scope))
    }

    static func redirect(_ original: URLRequest, to request: URLRequest, scope: Scope = .standard) -> URLRequest? {
        guard scope != .none else { return nil }
        if scope == .artwork {
            guard request.httpMethod == "GET", let url = request.url else { return nil }
            return PublicResourcePolicy.redirect(original, to: url)
        }
        // A signed endpoint is valid only for the original path.
        guard original.value(forHTTPHeaderField: "X-Signature") == nil else { return nil }
        guard let url = request.url, WebAddress.allowed(url), let from = original.url else { return nil }
        if from.host == url.host && from.port == url.port && from.scheme == url.scheme { return request }
        // A login response must never fall back to a different origin or an anonymous request.
        guard scope == .standard, original.value(forHTTPHeaderField: "Authorization") == nil,
            original.httpMethod == "GET", request.httpMethod == "GET"
        else {
            return nil
        }
        var clean = URLRequest(url: url)
        for name in ["Accept", "Accept-Language", "User-Agent"] {
            clean.setValue(original.value(forHTTPHeaderField: name), forHTTPHeaderField: name)
        }
        if let old = from.host?.lowercased(), let new = url.host?.lowercased(),
            (old == "www." + new || new == "www." + old), from.port == url.port,
            let referer = original.value(forHTTPHeaderField: "Referer"),
            let origin = try? WebAddress.checked(referer),
            origin.host == from.host, origin.query == nil, origin.fragment == nil
        {
            clean.setValue(referer, forHTTPHeaderField: "Referer")
        }
        return clean
    }
}

struct HTTPPayload: Sendable {
    let data: Data
    var cacheControl: String?
    var age: String?
    var expires: String?
    var serverDate: String?
}

public final class HTTPClient: Sendable {
    #if os(macOS)
    public static let userAgent = "KazumiNative/Kazumi-Mac/0.1 (macOS)"
    #else
    public static let userAgent = "KazumiNative/Kazumi-iOS/0.1 (iOS)"
    #endif
    public static let shared = HTTPClient()
    /// Keep an earlier session alive for requests already in flight. New requests capture
    /// the currently selected route, never reusing a connection and cookies from another one.
    private final class Connection: Sendable {
        let route: CatalogRoute
        let epoch: NetworkEpoch?
        let session: URLSession
        init(
            route: CatalogRoute, epoch: NetworkEpoch?, configuration: URLSessionConfiguration,
            redirects: SafeRedirects.Scope
        ) {
            self.epoch = epoch
            self.route = route
            session = URLSession(
                configuration: configuration, delegate: SafeRedirects(redirects), delegateQueue: nil)
        }
        deinit { session.finishTasksAndInvalidate() }
    }
    private let current = Mutex<Connection?>(nil)
    private let temporaryCookies: Bool
    private let privateSession: Bool
    let routing: CatalogRouting
    let executor: RequestExecutor
    private let managed = Mutex<Connection?>(nil)
    typealias Transport = @Sendable (URLRequest, NetworkSnapshot) async throws -> HTTPPayload
    private let transport: Transport?
    public let cache: URLCache
    private let measurements: DiagnosticMetrics?

    /// A fresh in-memory pool for an explicit probe. Reuse the same circuit
    /// breaker and rate limits as the application without inheriting cookies.
    init(probing source: HTTPClient, measurements: DiagnosticMetrics) {
        self.measurements = measurements
        routing = source.routing
        executor = source.executor
        transport = source.transport
        privateSession = false
        temporaryCookies = false
        cache = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)
    }

    public convenience init(
        temporaryCookies: Bool = false, privateSession: Bool = false, routing: CatalogRouting = .shared
    ) {
        self.init(
            temporaryCookies: temporaryCookies, privateSession: privateSession, routing: routing, transport: nil)
    }

    init(
        temporaryCookies: Bool = false, privateSession: Bool = false, routing: CatalogRouting,
        clock: NetworkClock = NetworkClock(), transport: Transport?
    ) {
        measurements = nil
        executor = RequestExecutor(routing: routing, clock: clock)
        self.transport = transport
        self.temporaryCookies = temporaryCookies
        self.privateSession = privateSession
        self.routing = routing
        let transient = temporaryCookies || privateSession
        cache = URLCache(
            memoryCapacity: transient ? 0 : 20 << 20, diskCapacity: transient ? 0 : 140 << 20, directory: nil)
    }

    private func usesPrivateRoute(_ request: URLRequest) -> Bool {
        privateSession || request.value(forHTTPHeaderField: "Authorization") != nil
            || request.value(forHTTPHeaderField: "X-Signature") != nil
    }

    func route(for request: URLRequest) -> CatalogRoute {
        usesPrivateRoute(request) ? .system : routing.route
    }

    private func connection(_ snapshot: NetworkSnapshot?, controlled: Bool = false) throws -> Connection {
        let route = snapshot?.route ?? .system
        let epoch = controlled ? snapshot?.epoch : snapshot?.transportEpoch
        let redirects: SafeRedirects.Scope =
            controlled ? .none : (temporaryCookies || snapshot == nil ? .sameOrigin : .standard)
        func prepare(_ value: inout Connection?) throws -> Connection {
            if let value, value.route == route, value.epoch == epoch { return value }
            let config = configuration(isolated: controlled || snapshot == nil)
            try route.apply(to: config)
            let next = Connection(route: route, epoch: epoch, configuration: config, redirects: redirects)
            value = next
            return next
        }
        if controlled { return try managed.withLock { try prepare(&$0) } }
        return try current.withLock { try prepare(&$0) }
    }

    func ruleCookies(epoch: NetworkEpoch) throws -> HTTPCookieStorage {
        let snapshot = routing.snapshot
        guard snapshot.transportEpoch == epoch.transport else { throw CancellationError() }
        guard temporaryCookies, !privateSession,
            let jar = try connection(snapshot).session.configuration.httpCookieStorage
        else { throw NetworkFailure(.policy) }
        return jar
    }

    private func configuration(isolated: Bool) -> URLSessionConfiguration {
        let transient = isolated || temporaryCookies || privateSession
        let config: URLSessionConfiguration = transient ? .ephemeral : .default
        config.urlCache = transient ? nil : cache
        if privateSession { config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData }
        if !temporaryCookies { config.httpCookieStorage = nil }
        config.httpShouldSetCookies = temporaryCookies
        config.httpCookieAcceptPolicy = temporaryCookies ? .onlyFromMainDocumentDomain : .never
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 34
        config.httpMaximumConnectionsPerHost = 5
        config.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
        return config
    }

    public func data(
        for request: URLRequest, limit: Int = 8 << 20, retry: Bool = true, bounded: Bool = false
    ) async throws -> Data {
        guard let url = request.url, WebAddress.allowed(url) else { throw MediaError.badAddress }
        let snapshot = usesPrivateRoute(request) ? nil : routing.snapshot
        var canRetry =
            retry && request.httpMethod == "GET" && request.httpBody == nil && request.httpBodyStream == nil
        while true {
            try Task.checkCancellation()
            if let snapshot, snapshot.transportEpoch != routing.snapshot.transportEpoch {
                throw CancellationError()
            }
            do {
                let data = try await transfer(request, snapshot: snapshot, limit: limit, bounded: bounded).data
                try Task.checkCancellation()
                if let snapshot, snapshot.transportEpoch != routing.snapshot.transportEpoch {
                    throw CancellationError()
                }
                return data
            } catch {
                if let snapshot, snapshot.transportEpoch != routing.snapshot.transportEpoch {
                    throw CancellationError()
                }
                let temporary =
                    (error as? URLError).map { [.networkConnectionLost, .timedOut].contains($0.code) } ?? false
                let server =
                    (error as? MediaError).map { [.status(502), .status(503), .status(504)].contains($0) } ?? false
                guard canRetry, temporary || server else { throw error }
                canRetry = false
                try await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    /// One attempt without credentials, URLCache or automatic retries.
    /// A custom repository can redirect within its origin. Only the public
    /// image API can redirect once to a matching CDN file on another host.
    /// Health is committed by the executor only after the adapter validates the body.
    func fetch(
        _ original: URLRequest, category: RequestCategory, snapshot: NetworkSnapshot,
        budget: RequestBudget, limit: Int = 8 << 20
    )
        async throws -> HTTPPayload
    {
        try budget.check()
        guard snapshot.route != .invalid else { throw NetworkFailure(.policy, proxy: true) }
        guard let url = original.url, WebAddress.allowed(url), !usesPrivateRoute(original), !temporaryCookies,
            original.value(forHTTPHeaderField: "Cookie") == nil
        else { throw NetworkFailure(.policy) }
        guard snapshot.epoch == routing.snapshot.epoch else { throw CancellationError() }
        var request = original
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let time = budget.remaining.components
        request.timeoutInterval = max(0.001, Double(time.seconds) + Double(time.attoseconds) / 1e18)
        let result = try await transfer(
            request, snapshot: snapshot, limit: limit, bounded: true, managed: category)
        try budget.check()
        guard snapshot.epoch == routing.snapshot.epoch else { throw CancellationError() }
        return result
    }

    private func transfer(
        _ request: URLRequest, snapshot: NetworkSnapshot?, limit: Int, bounded: Bool,
        managed: RequestCategory? = nil
    ) async throws -> HTTPPayload {
        let current = try connection(snapshot, controlled: managed != nil)
        defer { withExtendedLifetime(current) {} }
        let attempt = measurements?.begin(managed, request: request)
        if let snapshot, let transport {
            let result = try await transport(request, snapshot)
            guard result.data.count <= limit else { throw MediaError.tooLarge }
            return result
        }
        if bounded {
            var observeProxy: (@Sendable (String) -> Void)?
            if let snapshot, snapshot.route == .system, let managed,
                [.publicCatalog, .publicEpisodes, .artwork, .ruleIndex, .ruleFile].contains(managed)
            {
                observeProxy = { [routing, epoch = snapshot.epoch] host in
                    routing.observedProxy(for: host, epoch: epoch)
                }
            }
            let (stream, response) = try await SafeRedirects.bytes(
                for: request, in: current.session, managed: managed, attempt: attempt, observeProxy: observeProxy)
            attempt?.status((response as? HTTPURLResponse)?.statusCode)
            do {
                if managed != nil, let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    if (300..<400).contains(http.statusCode) {
                        // Managed rule requests never follow Location. A redirect
                        // supplies no usable file. Allow a separate approved root
                        // to serve it within the existing operation budget.
                        if managed == .ruleIndex || managed == .ruleFile {
                            throw NetworkFailure(.invalidData)
                        }
                        throw NetworkFailure(.policy)
                    }
                    throw NetworkFailure.http(
                        http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
                }
                try check(response, limit: limit)
                var data = Data()
                data.reserveCapacity(min(limit, 128 * 1024))
                for try await byte in stream {
                    guard data.count < limit else { throw MediaError.tooLarge }
                    data.append(byte)
                }
                return HTTPPayload(
                    data: data,
                    cacheControl: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Cache-Control"),
                    age: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Age"),
                    expires: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Expires"),
                    serverDate: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Date"))
            } catch { stream.task.cancel(); throw error }
        }
        let (data, response) = try await current.session.data(for: request)
        try check(response, limit: limit)
        guard data.count <= limit else { throw MediaError.tooLarge }
        return HTTPPayload(data: data)
    }

    private func check(_ response: URLResponse, limit: Int) throws {
        guard let response = response as? HTTPURLResponse else { throw MediaError.unexpectedData }
        guard (200..<300).contains(response.statusCode) else { throw MediaError.status(response.statusCode) }
        if response.expectedContentLength > Int64(limit) { throw MediaError.tooLarge }
    }

    public func json(_ request: URLRequest) async throws -> JSONValue {
        try JSONValue(data: await data(for: request))
    }
}

extension URLRequest {
    mutating func authorize(_ token: String, host: String) throws {
        guard let url, url.host == host, url.scheme == "https", url.port == nil,
            (1...8192).contains(token.utf8.count),
            token.utf8.allSatisfy({ (33...126).contains($0) })
        else {
            throw MediaError.message("请检查令牌格式。")
        }
        cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        setValue("no-store", forHTTPHeaderField: "Cache-Control")
    }
}
