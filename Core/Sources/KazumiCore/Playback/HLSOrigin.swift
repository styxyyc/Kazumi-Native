import Foundation

/// A selected rule page can name a media CDN. Only its selected root and
/// the references published by HLSRegistry are reachable from the player.
public struct HLSGrant: Sendable {
    let root: URL
    let rule: SourceRule?
    let referer: URL?
    let snapshot: NetworkSnapshot
    let token: PlaybackToken
    let resumeAt: Double?
    var authorize: (@Sendable (inout URLRequest) throws -> Void)? = nil

    var authorizedOrigin: (@Sendable (URL) -> Bool)? = nil

    func sameOrigin(_ first: URL, _ second: URL) -> Bool {
        if rule == nil, authorize != nil, let authorizedOrigin {
            return authorizedOrigin(first) && authorizedOrigin(second)
        }
        return WebAddress.sameOrigin(first, second)
    }

    public static func hasPlaylistExtension(_ media: URL) -> Bool {
        ["m3u8", "m3u"].contains(media.pathExtension.lowercased())
    }

    /// A format mismatch can be skipped only after the same origin and header
    /// checks as an HLS grant. A denied request must still stop selection.
    public static func canSkipProxyMP4(
        page: URL, media: URL, rule: SourceRule, snapshot: NetworkSnapshot
    ) throws -> Bool {
        guard case .proxy = snapshot.route, !media.isFileURL, media.pathExtension.lowercased() == "mp4"
        else { return false }
        _ = try validateOriginAndReferer(page: page, media: media, rule: rule, proxy: true)
        return true
    }

    public static func selected(
        page: URL, media: URL, rule: SourceRule?, snapshot: NetworkSnapshot, token: PlaybackToken,
        resumeAt: Double? = nil
    ) throws -> Self? {
        let denied = PlaybackFailure(.preparing, .init(.policy, proxy: snapshot.route != .system))
        if media.isFileURL { return nil }
        guard snapshot.route != .invalid else { throw denied }
        let playlist = hasPlaylistExtension(media)
        if snapshot.route == .system && (!playlist || rule?.referrer == nil) { return nil }

        guard playlist || (rule?.useWebView == true && media.pathExtension.isEmpty) else { throw denied }
        let referer = try validateOriginAndReferer(
            page: page, media: media, rule: rule, proxy: snapshot.route != .system)
        return Self(root: media, rule: rule, referer: referer, snapshot: snapshot, token: token, resumeAt: resumeAt)
    }

    private static func validateOriginAndReferer(
        page: URL, media: URL, rule: SourceRule?, proxy: Bool
    ) throws -> URL? {
        let denied = PlaybackFailure(.preparing, .init(.policy, proxy: proxy))
        if let rule {
            guard rule.canExecute, WebAddress.sameOrigin(rule.base, page),
                WebAddress.sameOrigin(page, media) || (rule.useWebView && Self.publicCDN(media))
            else { throw denied }
        } else {
            guard page == media, WebAddress.allowed(media) else { throw denied }
        }
        guard media.fragment == nil, media.absoluteString.utf8.count <= 16384 else { throw denied }
        if let raw = rule?.referrer {
            guard let value = URL(string: raw), WebAddress.sameOrigin(value, page),
                value.fragment == nil
            else { throw denied }
            return value
        }
        return nil
    }

    // Cross-origin access is scoped to HTTPS media references. It never
    // authorizes an arbitrary redirect, a personal link or a new service port.
    func permits(_ url: URL) -> Bool {
        url.fragment == nil && url.absoluteString.utf8.count <= 16384
            && (sameOrigin(root, url) || (rule != nil && Self.publicCDN(url)))
    }

    private static func publicCDN(_ url: URL) -> Bool {
        guard WebAddress.allowed(url), (url.port ?? 443) == 443,
            let host = url.host(), !host.contains("%")
        else { return false }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}

struct HLSResponse: Sendable {
    let data: Data
    let status: Int
    var location: String?
    var contentRange: String?
    var retryAfter: String?
    var proxyObserved: Bool = false
}

protocol HLSFetching: Sendable {
    func send(_ request: URLRequest, limit: Int) async throws -> HLSResponse
    /// Idempotent. Once this returns no new transfer may start.
    func stop()
}

/// Rebuild all headers and cookie scope at each hop. No header supplied by
/// the local socket is copied into this request.
struct HLSOrigin: Sendable {
    let grant: HLSGrant
    let routing: CatalogRouting
    let client: any HLSFetching

    func check() throws {
        try Task.checkCancellation()
        guard routing.snapshot.transportEpoch == grant.snapshot.transportEpoch else { throw CancellationError() }
    }

    // Queue time, redirects, and the one transient retry share a wall-clock
    // deadline. URLRequest.timeoutInterval alone restarts on incoming data.
    func fetch(_ item: HLSResource, gate: RequestGate? = nil) async throws -> (Data, URL) {
        let budget = RequestBudget(.seconds(item.kind == .playlist ? 9 : 12))
        return try await withThrowingTaskGroup(of: (Data, URL).self) { tasks in
            tasks.addTask {
                if let gate {
                    return try await gate.perform { try await transfer(item, budget: budget) }
                }
                return try await transfer(item, budget: budget)
            }
            tasks.addTask {
                try await budget.waitUntilExpired()
                throw PlaybackFailure(item.stage, .init(.connect, proxy: grant.snapshot.route != .system))
            }
            defer { tasks.cancelAll() }
            guard let result = try await tasks.next() else { throw CancellationError() }
            return result
        }
    }

    private func transfer(_ item: HLSResource, budget: RequestBudget) async throws -> (Data, URL) {
        var url = item.url
        let limit = item.bytes?.count ?? item.limit
        var retried = false
        var visited: Set<URL> = []
        do {
            for _ in 0...2 {
                try check()
                guard grant.permits(item.url), grant.sameOrigin(item.url, url),
                    url.fragment == nil, visited.insert(url).inserted
                else { throw NetworkFailure(.policy) }
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
                if let authorize = grant.authorize {
                    guard grant.rule == nil, grant.sameOrigin(grant.root, url) else { throw NetworkFailure(.policy) }
                    try authorize(&request)
                }
                request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                request.setValue(grant.rule?.userAgent ?? HTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
                request.httpShouldHandleCookies = false
                let site = item.siteContext && grant.rule.map { WebAddress.sameOrigin($0.base, url) } == true
                if let referer = grant.referer {
                    let home = try WebAddress.checked("/", relativeTo: referer).absoluteString
                    // Never export a query or a dynamically resolved page URL.
                    let value = !site && referer.query != nil ? home : referer.absoluteString
                    request.setValue(value, forHTTPHeaderField: "Referer")
                    if site {
                        request.setValue(String(home.dropLast()), forHTTPHeaderField: "Origin")
                    }
                }
                if let bytes = item.bytes {
                    request.setValue(
                        "bytes=\(bytes.lowerBound)-\(bytes.upperBound - 1)", forHTTPHeaderField: "Range")
                }
                if site, let rule = grant.rule {
                    let cookies = try await RuleConnections.shared.cookies(
                        for: rule, at: url, epoch: grant.snapshot.transportEpoch)
                    if !cookies.isEmpty {
                        for (name, value) in HTTPCookie.requestHeaderFields(with: cookies) {
                            request.setValue(value, forHTTPHeaderField: name)
                        }
                    }
                }
                let result: HLSResponse
                while true {
                    try check()
                    try budget.check()
                    request.timeoutInterval = budget.remaining / .seconds(1)
                    do {
                        let response = try await client.send(request, limit: limit)
                        try check()
                        try budget.check()
                        if grant.snapshot.route != .system && !response.proxyObserved {
                            throw NetworkFailure(.policy, proxy: true)
                        }
                        if retried || ![502, 503, 504].contains(response.status)
                            || response.retryAfter != nil || budget.remaining < .seconds(1)
                        {
                            result = response
                            break
                        }
                    } catch let error as URLError {
                        guard !retried, error.code == .networkConnectionLost, budget.remaining >= .seconds(1)
                        else { throw error }
                    }
                    retried = true
                    try await Task.sleep(for: .milliseconds(250))
                }
                if [301, 302, 303, 307, 308].contains(result.status) {
                    guard let value = result.location, value.utf8.count <= 16384, !value.contains("\\"),
                        let target = URL(string: value, relativeTo: url)?.absoluteURL
                    else { throw NetworkFailure(.policy) }
                    url = target
                    continue
                }
                guard [200, 206].contains(result.status) else {
                    throw NetworkFailure.http(result.status, retryAfter: result.retryAfter)
                }
                guard !result.data.isEmpty, result.data.count <= limit else { throw NetworkFailure(.invalidData) }
                if let requested = item.bytes {
                    let prefix = "bytes \(requested.lowerBound)-\(requested.upperBound - 1)/"
                    guard result.status == 206, result.data.count == limit,
                        let header = result.contentRange, header.hasPrefix(prefix),
                        let total = Int(header.dropFirst(prefix.count)), total >= requested.upperBound
                    else { throw NetworkFailure(.invalidData) }
                } else if result.status != 200 || result.contentRange != nil {
                    throw NetworkFailure(.invalidData)
                }
                return (result.data, url)
            }
            throw NetworkFailure(.policy)
        } catch {
            try check()
            if let uri = error as? URLError {
                throw PlaybackFailure(
                    item.stage, NetworkFailure.classify(uri, proxy: grant.snapshot.route != .system))
            }
            throw PlaybackFailure(item.stage, error: error)
        }
    }
}
