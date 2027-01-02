import Foundation

/// Stored values are compatible with the existing image source setting.
/// Permission to share the public image address is checked separately.
public enum ArtworkPreference: String, Sendable {
    case automatic, original = "direct", relay
}

public struct LoadedArtwork<Value: Sendable>: Sendable {
    public enum Source: Sendable { case cache, cachedVariant, original, accelerator }
    public let image: Value
    public let source: Source
    public let validUntil: Date?
    fileprivate var publish: (@Sendable () -> Void)?

    /// Call synchronously from the owning cache after its generation check.
    public func storeResponse() {
        if !Task.isCancelled { publish?() }
    }
}

/// Only canonical public Bangumi images can use alternate sources. Callers
/// must disable acceleration for every other original, including TMDB stills.
public struct ArtworkRequestScheduler: Sendable {
    public static let shared = ArtworkRequestScheduler()
    static let downloads = RequestGate(slots: 6)
    // Admit paired sources before taking a global slot. A stalled side
    // must leave room for the other side within the same deadline.
    private struct PairedGates: Sendable {
        let origin, relay: RequestGate

        init(_ global: RequestGate) {
            origin = RequestGate(slots: 4, parent: global)
            relay = RequestGate(slots: 4, parent: global)
        }
    }
    private static let paired = PairedGates(downloads)
    private let lanes: PairedGates
    private let http: HTTPClient
    private let gate: RequestGate
    private let clock: NetworkClock
    private let now: @Sendable () -> Date
    typealias OriginReader = @Sendable (URLRequest, NetworkSnapshot, RequestBudget) async throws -> HTTPPayload
    var originReader: OriginReader?

    public init(http: HTTPClient = .shared) {
        self.init(http: http, gate: Self.downloads, clock: NetworkClock())
    }

    init(
        http: HTTPClient, gate: RequestGate, clock: NetworkClock, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.http = http
        self.gate = gate
        lanes = gate === Self.downloads ? Self.paired : PairedGates(gate)
        self.clock = clock
        self.now = now
    }

    public func load<Value: Sendable>(
        _ url: URL, allowAcceleration: Bool, preference: ArtworkPreference = .automatic, cached: Value? = nil,
        lowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled, epoch: NetworkEpoch? = nil,
        responseCache: URLCache? = nil, decode: @escaping @Sendable (Data) throws -> Value?
    ) async throws -> LoadedArtwork<Value> {
        try Task.checkCancellation()
        let budget = RequestBudget(.seconds(8), clock: clock)
        let snapshot = http.routing.snapshot
        if let epoch, epoch != snapshot.epoch { throw CancellationError() }
        if let cached { return .init(image: cached, source: .cache, validUntil: nil) }
        let original = Self.imageRequest(url)
        let recognized = RequestCategory.artwork.allowsAlternates(for: original)
        guard WebAddress.allowed(url),
            let host = url.host(percentEncoded: false)?.lowercased().trimmingCharacters(
                in: CharacterSet(charactersIn: ".")),
            host != "wsrv.nl", !host.hasSuffix(".wsrv.nl"),
            recognized || !allowAcceleration
        else { throw NetworkFailure(.policy) }
        // Unknown originals get neither the API redirect exception nor a
        // shared rate limit with unrelated providers. They use the same gate.
        let category: RequestCategory = recognized ? .artwork : .unknown
        let service: EndpointHealth.Service =
            ["lain.bgm.tv", "api.bgm.tv"].contains(host) ? .artwork : .other(host)
        var sources = [url]
        if allowAcceleration, preference != .original {
            let relay = try Self.acceleratedURL(url)
            sources = preference == .relay ? [relay, url] : [url, relay]
        }
        // Only look up currently permitted endpoints. This runs before the
        // network gate, so an offline reader can use an unexpired image.
        let storage = recognized ? responseCache : nil
        func cachedImage(_ keys: [URL], as source: LoadedArtwork<Value>.Source) throws -> LoadedArtwork<Value>? {
            try cachedResponse(keys, source: source, storage: storage, snapshot: snapshot, budget: budget, decode: decode)
        }
        if let exact = try cachedImage(sources, as: .cache) { return exact }
        // Decode a local preview inside the original budget. It remains available
        // even if the live request times out, without another round of I/O.
        var preview: LoadedArtwork<Value>?
        if storage != nil {
            let variants = ArtworkResponse.otherCoverSizes(url)
            var keys = variants
            if sources.count == 2 {
                let alternate = try variants.map(Self.acceleratedURL)
                keys = preference == .relay ? alternate + variants : variants + alternate
            }
            preview = try cachedImage(keys, as: .cachedVariant)
            if let preview,
                !snapshot.catalogEnabled || snapshot.path?.status == .unsatisfied
                    || snapshot.path?.constrained == true || snapshot.path?.metered == true || lowPower
            {
                return preview
            }
        }
        // Also cover unrecognised originals that intentionally use .unknown.
        guard snapshot.catalogEnabled else { throw NetworkFailure(.policy) }
        let candidates = candidates(
            sources, original: url, category: category, storage: storage,
            reader: allowAcceleration && preference == .automatic ? originReader : nil, decode: decode)
        do {
            return try await http.executor.run(
                candidates, original: original, category: category, service: service,
                snapshot: snapshot, budget: budget, hedgeAfter: .milliseconds(600),
                preferFirst: preference == .relay, lowPower: lowPower)
        } catch {
            try Task.checkCancellation()
            guard http.routing.snapshot.epoch == snapshot.epoch else { throw CancellationError() }
            // A cache hit cannot change the failed endpoint's health, switch
            // transports or conceal an explicit proxy or certificate error.
            guard snapshot.route == .system, let preview, let expiry = preview.validUntil, now() < expiry,
                [.connect, .dns, .offline, .rateLimit].contains(NetworkFailure.classify(error).kind)
            else { throw error }
            return preview
        }
    }

    private func cachedResponse<Value: Sendable>(
        _ keys: [URL], source: LoadedArtwork<Value>.Source, storage: URLCache?,
        snapshot: NetworkSnapshot, budget: RequestBudget, decode: (Data) throws -> Value?
    ) throws -> LoadedArtwork<Value>? {
        guard let storage else { return nil }
        for key in keys {
            try budget.check()
            guard let saved = ArtworkResponse.read(key, in: storage, now: now()) else { continue }
            let value: Value
            do {
                guard let decoded = try decode(saved.bytes) else { continue }
                value = decoded
            } catch {
                if NetworkFailure.classify(error).kind == .cancelled { throw CancellationError() }
                continue
            }
            try budget.check()
            guard snapshot.epoch == http.routing.snapshot.epoch else { throw CancellationError() }
            if now() < saved.expiry {
                return .init(image: value, source: source, validUntil: saved.expiry)
            }
        }
        return nil
    }

    private func candidates<Value: Sendable>(
        _ sources: [URL], original url: URL, category: RequestCategory, storage: URLCache?,
        reader: OriginReader?, decode: @escaping @Sendable (Data) throws -> Value?
    ) -> [RequestCandidate<LoadedArtwork<Value>>] {
        let recognized = category == .artwork
        return sources.map { source in
            let admission = sources.count == 1 ? gate : (source == url ? lanes.origin : lanes.relay)
            return RequestCandidate<LoadedArtwork<Value>>(host: source.host ?? "", gate: admission) { active, slice in
                let start = now()
                let request = Self.imageRequest(source)
                let payload: HTTPPayload
                if recognized, source == url, let reader {
                    payload = try await reader(request, active, slice)
                } else {
                    payload = try await http.fetch(
                        request, category: category, snapshot: active, budget: slice,
                        limit: recognized ? ArtworkResponse.byteLimit : 18 << 20)
                }
                try Task.checkCancellation()
                guard !payload.data.isEmpty, let value = try decode(payload.data) else {
                    throw NetworkFailure(.invalidData)
                }
                let maximum = start.addingTimeInterval(ArtworkResponse.lifetime)
                let expiry = min(maximum, payload.cacheExpiry(at: start) ?? maximum)
                var result = LoadedArtwork(
                    image: value, source: source == url ? .original : .accelerator,
                    validUntil: !recognized && url.query != nil ? start : expiry)
                if let storage, expiry > start {
                    let entry = ArtworkResponse(url: source, bytes: payload.data, start: start, expiry: expiry)
                    result.publish = { [routing = http.routing, epoch = active.epoch, now] in
                        guard routing.snapshot.epoch == epoch else { return }
                        entry.store(in: storage, now: now())
                    }
                }
                return ValidatedResponse(value: result)
            }
        }
    }

    static func acceleratedURL(_ url: URL) throws -> URL {
        guard RequestCategory.artwork.allowsAlternates(for: imageRequest(url)) else {
            throw NetworkFailure(.policy)
        }
        let endpoint = try WebAddress.checked("https://wsrv.nl/")
        return try WebAddress.adding(["url": url.absoluteString], to: endpoint)
    }

    static func imageRequest(_ url: URL) -> URLRequest {
        PublicResourcePolicy.imageRequest(url)
    }
}
