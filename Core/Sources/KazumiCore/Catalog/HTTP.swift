import Foundation
import Darwin
import Synchronization

public enum WebAddress {
    public static func checked(_ input: String, relativeTo base: URL? = nil) throws -> URL {
        guard let url = URL(string: input.trimmed, relativeTo: base)?.absoluteURL, allowed(url),
            !input.trimmed.isEmpty
        else {
            throw MediaError.badAddress
        }
        return url
    }

    /// Rejects literal private hosts and credentials. This is a syntax check, not a DNS firewall.
    public static func allowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
            let host = url.host(percentEncoded: false)?.lowercased().trimmingCharacters(
                in: CharacterSet(charactersIn: ".")),
            host.contains("."), !host.contains(":"), !host.contains("%"), !host.contains("\\"),
            ![".local", ".localhost", ".internal", ".lan", ".home.arpa"].contains(where: host.hasSuffix)
        else { return false }
        var address = in_addr()
        if inet_aton(host, &address) != 0 {
            let ip = UInt32(bigEndian: address.s_addr)
            let first = ip >> 24, second = (ip >> 16) & 255
            if first == 10 || first == 127 || first == 0 || first >= 224 || (first == 169 && second == 254)
                || (first == 172 && (16...31).contains(second)) || (first == 192 && second == 168)
                || (first == 100 && (64...127).contains(second))
            {
                return false
            }
        }
        return true
    }

    public static func adding(_ query: [String: String], to url: URL) throws -> URL {
        guard !query.isEmpty else { return url }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            throw MediaError.badAddress
        }
        let old = (parts.percentEncodedQueryItems ?? []).filter {
            !query.keys.contains($0.name.removingPercentEncoding ?? $0.name)
        }
        parts.percentEncodedQueryItems =
            old
            + query.keys.sorted().map {
                URLQueryItem(name: $0.queryEncoded, value: query[$0]?.queryEncoded)
            }
        guard let result = parts.url else { throw MediaError.badAddress }
        return result
    }
}

public final class SafeRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    public override init() { super.init() }
    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let original = task.originalRequest else { completionHandler(nil); return }
        completionHandler(Self.redirect(original, to: request))
    }

    static func redirect(_ original: URLRequest, to request: URLRequest) -> URLRequest? {
        // A signed endpoint is valid only for the original path.
        guard original.value(forHTTPHeaderField: "X-Signature") == nil else { return nil }
        guard let url = request.url, WebAddress.allowed(url), let from = original.url else { return nil }
        if from.host == url.host && from.port == url.port && from.scheme == url.scheme { return request }
        // A login response must never fall back to a different origin or an anonymous request.
        guard original.value(forHTTPHeaderField: "Authorization") == nil, request.httpMethod == "GET" else {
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
        let session: URLSession
        init(route: CatalogRoute, configuration: URLSessionConfiguration) {
            self.route = route
            session = URLSession(configuration: configuration, delegate: SafeRedirects(), delegateQueue: nil)
        }
        deinit { session.finishTasksAndInvalidate() }
    }
    private let current = Mutex<Connection?>(nil)
    private let temporaryCookies: Bool
    private let privateSession: Bool
    private let routing: CatalogRouting
    public let cache: URLCache

    public init(temporaryCookies: Bool = false, privateSession: Bool = false, routing: CatalogRouting = .shared) {
        self.temporaryCookies = temporaryCookies
        self.privateSession = privateSession
        self.routing = routing
        let transient = temporaryCookies || privateSession
        cache = URLCache(
            memoryCapacity: transient ? 0 : 20 << 20, diskCapacity: transient ? 0 : 140 << 20, directory: nil)
    }

    func route(for request: URLRequest) -> CatalogRoute {
        if privateSession || request.value(forHTTPHeaderField: "Authorization") != nil
            || request.value(forHTTPHeaderField: "X-Signature") != nil
        {
            return .system
        }
        return routing.route
    }

    private func connection(for request: URLRequest) throws -> Connection {
        let route = route(for: request)
        return try current.withLock { value in
            if let value, value.route == route { return value }
            let config = configuration()
            try route.apply(to: config)
            let next = Connection(route: route, configuration: config)
            value = next
            return next
        }
    }

    private func configuration() -> URLSessionConfiguration {
        let transient = temporaryCookies || privateSession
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
        do {
            try Task.checkCancellation()
            let current = try connection(for: request)
            defer { withExtendedLifetime(current) {} }
            let session = current.session
            if bounded {
                let (stream, response) = try await session.bytes(for: request)
                do {
                    try check(response, limit: limit)
                    var data = Data()
                    data.reserveCapacity(min(limit, 128 * 1024))
                    for try await byte in stream {
                        guard data.count < limit else { throw MediaError.tooLarge }
                        data.append(byte)
                    }
                    return data
                } catch { stream.task.cancel(); throw error }
            }
            let (data, response) = try await session.data(for: request)
            try check(response, limit: limit)
            guard data.count <= limit else { throw MediaError.tooLarge }
            return data
        } catch {
            let temporary =
                (error as? URLError).map { [.networkConnectionLost, .timedOut].contains($0.code) } ?? false
            let server =
                (error as? MediaError).map { [.status(502), .status(503), .status(504)].contains($0) } ?? false
            guard retry, request.httpMethod == "GET", temporary || server else { throw error }
            try await Task.sleep(for: .milliseconds(400))
            return try await data(for: request, limit: limit, retry: false, bounded: bounded)
        }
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
