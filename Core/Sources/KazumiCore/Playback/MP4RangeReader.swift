import Foundation
import Synchronization

/// One explicitly selected MP4. The player receives verified bytes, never the remote URL.
public final class MP4RangeReader: Sendable {
    public let token: PlaybackToken
    public let epoch: NetworkEpoch
    public let length: Int64
    public var isActive: Bool { source.isActive }

    private let source: MP4Source
    private let probe: MP4Part
    private let gate = RequestGate(slots: 2)

    public static func open(
        page: URL, media: URL, rule: SourceRule, snapshot: NetworkSnapshot, token: PlaybackToken
    ) async throws -> MP4RangeReader {
        try await open(page: page, media: media, rule: rule, snapshot: snapshot, token: token,
            routing: .shared, transport: nil)
    }

    static func open(
        page: URL, media: URL, rule: SourceRule, snapshot: NetworkSnapshot, token: PlaybackToken,
        routing: CatalogRouting, transport: MP4Transport?
    ) async throws -> MP4RangeReader {
        try Task.checkCancellation()
        let current = routing.snapshot
        guard current.transportEpoch == snapshot.transportEpoch, current.route == snapshot.route else {
            throw CancellationError()
        }
        // This admission check already validates the rule page, HTTPS target, CDN and Referer.
        guard try HLSGrant.canSkipProxyMP4(page: page, media: media, rule: rule, snapshot: snapshot) else {
            throw PlaybackFailure(.preparing, .init(.policy, proxy: true))
        }
        do {
            let client = try transport ?? MP4Transport.connect(snapshot.route)
            let source = MP4Source(media: media, rule: rule, routing: routing, epoch: snapshot.transportEpoch,
                transport: client)
            let probe = try await source.part(0..<2, matching: nil)
            try source.check()
            return MP4RangeReader(token: token, source: source, probe: probe)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw PlaybackFailure(.preparing, error: error)
        }
    }

    static func authenticated(media: URL, snapshot: NetworkSnapshot,
                              authorize: @escaping @Sendable (inout URLRequest) throws -> Void,
                              token: PlaybackToken, routing: CatalogRouting,
                              transport: MP4Transport? = nil) async throws -> MP4RangeReader {
        let source = MP4Source(media: media, rule: nil, routing: routing, epoch: snapshot.transportEpoch,
            transport: try transport ?? MP4Transport.connect(snapshot.route), authorize: authorize)
        let probe = try await source.part(0..<2, matching: nil)
        try source.check()
        return MP4RangeReader(token: token, source: source, probe: probe)
    }

    private init(token: PlaybackToken, source: MP4Source, probe: MP4Part) {
        self.token = token
        self.source = source
        self.probe = probe
        epoch = source.epoch
        length = probe.length
    }

    /// Read a nonempty prefix of the remaining AVFoundation request. One large
    /// request can span many bounded transfers. Never prefetch beyond its end.
    public func read(_ range: Range<Int64>) async throws -> Data {
        try source.check()
        guard range.lowerBound >= 0, !range.isEmpty, range.upperBound <= length else {
            throw PlaybackFailure(.segment, .init(.invalidData))
        }
        if range.upperBound <= 2 {
            return probe.data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound))
        }
        let count = min(range.upperBound - range.lowerBound, 256 << 10)
        let bytes = range.lowerBound..<(range.lowerBound + count)
        let result = try await gate.perform { [source, probe] in
            do {
                return try await source.part(bytes, matching: probe)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Retire the grant before a queued seek can take this slot.
                source.stop()
                throw PlaybackFailure(.segment, error: error)
            }
        }
        try source.check()
        return result.data
    }

    public func stop() { source.stop() }
    deinit { stop() }
}

private struct MP4Part: Sendable {
    let data: Data
    let length: Int64
    let tag: String
}

private final class MP4Source: Sendable {
    let epoch: NetworkEpoch
    private let media: URL
    private let rule: SourceRule?
    private let authorize: (@Sendable (inout URLRequest) throws -> Void)?
    private let routing: CatalogRouting
    private let transport: MP4Transport
    private let monitor = Mutex<Task<Void, Never>?>(nil)

    init(media: URL, rule: SourceRule?, routing: CatalogRouting, epoch: NetworkEpoch,
         transport: MP4Transport, authorize: (@Sendable (inout URLRequest) throws -> Void)? = nil) {
        self.authorize = authorize
        self.media = media
        self.rule = rule
        self.routing = routing
        self.epoch = epoch
        self.transport = transport
        let changes = routing.changes()
        monitor.withLock { slot in
            slot = Task { [weak self] in
                for await _ in changes {
                    if Task.isCancelled { return }
                    if routing.snapshot.transportEpoch != epoch {
                        self?.stop()
                        return
                    }
                }
            }
        }
    }

    var isActive: Bool { routing.snapshot.transportEpoch == epoch && monitor.withLock { $0 != nil } }

    func check() throws {
        try Task.checkCancellation()
        guard isActive else { throw CancellationError() }
    }

    func stop() {
        let observer = monitor.withLock { task in
            defer { task = nil }
            return task
        }
        if let observer {
            observer.cancel()
            transport.stop()
        }
    }
    deinit { stop() }

    func part(_ range: Range<Int64>, matching probe: MP4Part?) async throws -> MP4Part {
        try check()
        let span = "\(range.lowerBound)-\(range.upperBound - 1)"
        var request = URLRequest(url: media, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpShouldHandleCookies = false
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("bytes=" + span, forHTTPHeaderField: "Range")
        request.setValue(probe?.tag, forHTTPHeaderField: "If-Range")
        request.setValue(rule?.userAgent ?? HTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        if rule == nil { try authorize?(&request) }
        let site = rule.map { WebAddress.sameOrigin($0.base, media) } == true
        if let raw = rule?.referrer, let referer = URL(string: raw) {
            let home = try WebAddress.checked("/", relativeTo: referer).absoluteString
            request.setValue(!site && referer.query != nil ? home : raw, forHTTPHeaderField: "Referer")
            if site { request.setValue(String(home.dropLast()), forHTTPHeaderField: "Origin") }
        }
        if site, let rule {
            let cookies = try await RuleConnections.shared.cookies(for: rule, at: media, epoch: epoch)
            if !cookies.isEmpty {
                for (name, value) in HTTPCookie.requestHeaderFields(with: cookies) {
                    request.setValue(value, forHTTPHeaderField: name)
                }
            }
        }

        let response: MP4Transport.Response
        try check()
        do {
            response = try await transport.send(request, range.count)
        } catch {
            try check()
            throw NetworkFailure.classify(error, proxy: true)
        }
        try check()
        let http = response.http
        guard http.statusCode == 206 else {
            if (300..<400).contains(http.statusCode) { throw NetworkFailure(.policy) }
            throw NetworkFailure.http(http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
        }
        guard response.proxied || (rule == nil && authorize != nil && routing.route == .system) else { throw NetworkFailure(.policy, proxy: true) }
        let prefix = "bytes \(span)/"
        guard http.url == media, response.data.count == range.count,
            (http.value(forHTTPHeaderField: "Content-Encoding") ?? "identity").lowercased() == "identity",
            let header = http.value(forHTTPHeaderField: "Content-Range"), header.hasPrefix(prefix),
            let length = Int64(header.dropFirst(prefix.count)), length >= range.upperBound,
            header == prefix + String(length),
            let tag = http.value(forHTTPHeaderField: "ETag"), tag.first == "\"", tag.last == "\"",
            tag.utf8.count > 2, tag.utf8.dropFirst().dropLast().allSatisfy({ $0 == 33 || (35...126).contains($0) }),
            probe == nil || (probe?.length == length && probe?.tag == tag)
        else { throw NetworkFailure(.invalidData) }
        return MP4Part(data: response.data, length: length, tag: tag)
    }
}
