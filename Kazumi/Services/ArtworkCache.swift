import Foundation
import ImageIO
import KazumiCore

struct ArtworkOptions: Equatable, Sendable {
    let mode: String
    let permitted: Bool
    var preference: ArtworkPreference { ArtworkPreference(rawValue: mode) ?? .original }

    func allowsAcceleration(for url: URL) -> Bool {
        permitted && preference != .original && PublicImageID(url) != nil
    }
}

actor ArtworkCache {
    static let shared = ArtworkCache()
    typealias Fetch = @Sendable (URLRequest) async throws -> Data
    private let routing: CatalogRouting
    private let scheduler: ArtworkRequestScheduler
    private let responseCache: URLCache
    private let fetch: Fetch?
    private var observer: Task<Void, Never>?
    private var epoch: NetworkEpoch
    private var generation = UUID()
    private let images = NSCache<NSString, WillDisplay>()
    private var inFlight: [String: Flight] = [:]
    private var pending: [Request] = []
    private var prefetchOwner: UUID?
    private var recentlyDisplayed: [DisplayedCover] = []
    #if DEBUG
    private(set) var visibleJoinCount = 0
    var warmingCount: Int { inFlight.values.count { $0.owner != nil } + pending.count }
    #endif

    private struct Request: Sendable {
        let url: URL
        let pixels: Int
        let options: ArtworkOptions
        var identity: String { "\(options.mode):\(options.allowsAcceleration(for: url))@\(url.absoluteString)" }
        var key: String { "\(pixels):\(identity)" }
    }

    // Eviction must not hide an image still owned by the view. Keep weak references only.
    private struct DisplayedCover {
        let identity: String
        weak var image: CGImage?
    }

    private final class WillDisplay {
        let image: CGImage
        let expiry: Date?
        init(_ image: CGImage, expiry: Date?) {
            self.image = image
            self.expiry = expiry
        }
    }

    private struct Flight {
        let id: UUID
        let job: Task<Void, Never>
        let request: Request
        var owner: UUID?
        var readers: [UUID: CheckedContinuation<CGImage, Error>] = [:]
    }

    init(routing: CatalogRouting = .shared, responseCache: URLCache? = nil, fetch: Fetch? = nil) {
        // A custom route must never be checked against the global client's epoch.
        let http = routing === CatalogRouting.shared ? HTTPClient.shared : HTTPClient(routing: routing)
        self.scheduler = ArtworkRequestScheduler.catalog(http: http)
        self.responseCache = responseCache ?? http.cache
        self.routing = routing
        self.epoch = routing.snapshot.epoch
        self.fetch = fetch
        images.totalCostLimit = 85 << 20
    }

    deinit { observer?.cancel() }

    /// Control Center cannot start or join a request, or publish unseen prefetches.
    func displayedCover(for show: Show, mode: String, permitted: Bool = false) -> CGImage? {
        guard !show.isPersonal else { return nil }
        let options = ArtworkOptions(mode: mode, permitted: permitted)
        for url in [show.image, show.thumbnail].compactMap({ $0 }) {
            let id = Request(url: url, pixels: 0, options: options).identity
            if let image = recentlyDisplayed.last(where: { $0.identity == id })?.image { return image }
        }
        return nil
    }

    func clear() {
        generation = UUID()
        cancelAll()
        images.removeAllObjects()
        recentlyDisplayed.removeAll()
    }

    func selectionChanged(to options: ArtworkOptions) {
        func obsolete(_ request: Request) -> Bool {
            request.options.mode != options.mode
                || request.options.allowsAcceleration(for: request.url)
                    != options.allowsAcceleration(for: request.url)
        }
        pending.removeAll(where: obsolete)
        for (key, flight) in inFlight where obsolete(flight.request) { cancel(key) }
        fillWindow()
    }

    private func synchronizeNetwork() {
        if observer == nil {
            let updates = routing.changes()
            observer = Task { [weak self] in
                for await _ in updates {
                    guard let self, !Task.isCancelled else { return }
                    await self.synchronizeNetwork()
                }
            }
        }
        let snapshot = routing.snapshot
        if snapshot.epoch != epoch {
            epoch = snapshot.epoch
            cancelAll()
        } else if !canPrefetch(snapshot.path), let owner = prefetchOwner {
            stopPrefetch(owner: owner)
        }
    }

    private func cancelAll() {
        pending.removeAll()
        prefetchOwner = nil
        for key in inFlight.keys { cancel(key) }
    }

    private func cancel(_ key: String) {
        guard let flight = inFlight.removeValue(forKey: key) else { return }
        flight.job.cancel()
        for reader in flight.readers.values { reader.resume(throwing: CancellationError()) }
    }

    private func cached(_ key: String) -> CGImage? {
        guard let value = images.object(forKey: key as NSString) else { return nil }
        if let expiry = value.expiry, expiry <= Date() {
            images.removeObject(forKey: key as NSString)
            return nil
        }
        return value.image
    }

    func load(
        _ url: URL, maxPixels: Int, mode: String, permitted: Bool = false, epoch expected: NetworkEpoch? = nil
    ) async throws -> CGImage {
        try Task.checkCancellation()
        synchronizeNetwork()
        if let expected, expected != epoch { throw CancellationError() }
        let request = Request(
            url: url, pixels: maxPixels, options: ArtworkOptions(mode: mode, permitted: permitted))
        let key = request.key
        let started = generation
        let version = epoch
        let image: CGImage
        if let decoded = cached(key) {
            image = decoded
        } else {
            let reader = UUID()
            image = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    if Task.isCancelled || version != epoch || started != generation {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    if inFlight[key] == nil {
                        start(request, owner: nil)
                    } else {
                        #if DEBUG
                        visibleJoinCount += 1
                        #endif
                    }
                    inFlight[key]?.readers[reader] = continuation
                }
            } onCancel: {
                Task { await self.detach(reader, from: key) }
            }
        }
        try Task.checkCancellation()
        guard started == generation, version == routing.snapshot.epoch else { throw CancellationError() }
        let identity = request.identity
        recentlyDisplayed.removeAll { $0.identity == identity || $0.image == nil }
        if recentlyDisplayed.count >= 256 { recentlyDisplayed.removeFirst() }
        recentlyDisplayed.append(DisplayedCover(identity: identity, image: image))
        return image
    }

    private func detach(_ reader: UUID, from key: String) {
        guard let continuation = inFlight[key]?.readers.removeValue(forKey: reader) else { return }
        continuation.resume(throwing: CancellationError())
        if let flight = inFlight[key], flight.readers.isEmpty, flight.owner == nil { cancel(key) }
    }

    private func start(_ request: Request, owner: UUID?) {
        let id = UUID()
        let key = request.key
        let job = Task<Void, Never>(priority: owner == nil ? .userInitiated : .utility) {
            [weak self, fetch, scheduler, responseCache, epoch] in
            do {
                let response: LoadedArtwork<CGImage>?
                let image: CGImage
                if let fetch {
                    try Task.checkCancellation()
                    let bytes = try await fetch(URLRequest(url: request.url))
                    try Task.checkCancellation()
                    guard let decoded = Self.decode(bytes, request.pixels) else { throw MediaError.unexpectedData }
                    image = decoded
                    response = nil
                } else {
                    let loaded = try await scheduler.load(
                        request.url, allowAcceleration: request.options.allowsAcceleration(for: request.url),
                        preference: request.options.preference, epoch: epoch, responseCache: responseCache
                    ) { Self.decode($0, request.pixels) }
                    response = loaded
                    image = loaded.image
                }
                try Task.checkCancellation()
                await self?.finish(key, id: id, result: .success(image), response: response)
            } catch {
                await self?.finish(key, id: id, result: .failure(error))
            }
        }
        inFlight[key] = Flight(id: id, job: job, request: request, owner: owner)
    }

    static func decode(_ bytes: Data, _ pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
    }

    private func finish(
        _ key: String, id: UUID, result: Result<CGImage, Error>, response: LoadedArtwork<CGImage>? = nil
    ) {
        synchronizeNetwork()
        guard inFlight[key]?.id == id, let flight = inFlight.removeValue(forKey: key) else { return }
        // Publish before waking any visible readers, including readers that
        // joined a prefetch. A discarded task cannot remove its replacement.
        // A substitute may be displayed but must not occupy the requested size's key.
        if case .success(let image) = result, response?.source != .cachedVariant,
            response?.validUntil.map({ Date() < $0 }) ?? true
        {
            response?.storeResponse()
            images.setObject(
                WillDisplay(image, expiry: response?.validUntil), forKey: key as NSString,
                cost: image.height * image.bytesPerRow)
        }
        for reader in flight.readers.values { reader.resume(with: result) }
        fillWindow()
    }

    private func canPrefetch(_ path: NetworkPathFingerprint?) -> Bool {
        guard routing.snapshot.catalogEnabled else { return false }
        guard let path else { return fetch != nil }
        if path.status != .satisfied || path.constrained || path.metered { return false }
        return fetch != nil || !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    static func canWarm(_ url: URL) -> Bool {
        guard WebAddress.allowed(url), url.port == nil, url.fragment == nil else { return false }
        if case .subject = PublicImageID(url) { return true }
        guard url.query == nil else { return false }
        #if os(macOS)
        // Retain the original-only path for legacy short filenames.
        return url.host == "lain.bgm.tv" && url.path.hasPrefix("/pic/cover/")
            && url.path.split(separator: "/").count == 4
        #else
        return true
        #endif
    }

    func prefetch(
        _ addresses: [URL], mode: String, permitted: Bool = false, owner: UUID, epoch expected: NetworkEpoch? = nil
    ) {
        guard !Task.isCancelled else { return }
        synchronizeNetwork()
        if let expected, expected != epoch { return }
        guard canPrefetch(routing.snapshot.path) else { return }
        #if os(macOS)
        let limit = 16
        #else
        let limit = 24
        #endif
        if let previous = prefetchOwner, previous != owner { stopPrefetch(owner: previous) }
        prefetchOwner = owner
        let options = ArtworkOptions(mode: mode, permitted: permitted)
        var seen = Set<URL>()
        pending = addresses.prefix(limit).compactMap { url in
            guard Self.canWarm(url), seen.insert(url).inserted else { return nil }
            let request = Request(url: url, pixels: 540, options: options)
            guard inFlight[request.key] == nil, cached(request.key) == nil else { return nil }
            return request
        }
        fillWindow()
    }

    func stopPrefetch(owner: UUID) {
        guard owner == prefetchOwner else { return }
        pending.removeAll()
        prefetchOwner = nil
        for (key, flight) in inFlight where flight.owner == owner {
            if flight.readers.isEmpty {
                cancel(key)
            } else {
                inFlight[key]?.owner = nil
            }
        }
    }

    private func fillWindow() {
        guard let owner = prefetchOwner, !pending.isEmpty, canPrefetch(routing.snapshot.path) else { return }
        #if os(macOS)
        let concurrency = 3
        #else
        let concurrency = 2
        #endif
        var active = inFlight.values.count { $0.owner == owner }
        while active < concurrency, !pending.isEmpty {
            let request = pending.removeFirst()
            guard inFlight[request.key] == nil, cached(request.key) == nil else { continue }
            start(request, owner: owner)
            active += 1
        }
    }
}
