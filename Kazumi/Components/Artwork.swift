import ImageIO
import KazumiCore
import SwiftUI

actor ArtworkCache {
    static let shared = ArtworkCache()
    typealias Fetch = @Sendable (URLRequest) async throws -> Data
    private let fetch: Fetch
    private let images = NSCache<NSString, WillDisplay>()
    // Index already decoded images without retaining any extra pixel data.
    private let recentlyDisplayed = NSCache<NSString, NSString>()
    private var originProbe: Task<Bool, Never>?
    private var probeDate = Date.distantPast
    private var inFlight: [String: Task<CGImage, Error>] = [:]
    private var queue: [(url: URL, mode: String)] = []
    private var workers = 0
    private var queueOwner: UUID?
    private var generation = UUID()
    private final class WillDisplay {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    init(fetch: @escaping Fetch = { try await HTTPClient.shared.data(for: $0, limit: 18 << 20, retry: false) }) {
        self.fetch = fetch
        images.totalCostLimit = 85 << 20
        recentlyDisplayed.countLimit = 256
    }

    /// Control Center only reuses a cover the user has already seen. Do not
    /// probe a CDN or wait for an in-flight image from this path.
    func displayedCover(for show: Show, mode: String) -> CGImage? {
        guard !show.isPersonal else { return nil }
        for url in [show.image, show.thumbnail].compactMap({ $0 }) {
            let id = "\(mode)@\(url.absoluteString)" as NSString
            if let key = recentlyDisplayed.object(forKey: id), let image = images.object(forKey: key) {
                return image.image
            }
        }
        return nil
    }

    func clear() {
        generation = UUID()
        queue.removeAll()
        queueOwner = nil
        for task in inFlight.values { task.cancel() }
        inFlight = [:]
        images.removeAllObjects()
        recentlyDisplayed.removeAllObjects()
        originProbe?.cancel()
        originProbe = nil
    }

    private func imageAddresses(_ url: URL, mode: String) async -> [URL] {
        // Only known public artwork paths can be offered to the optional image CDN.
        guard mode != "direct", url.host == "lain.bgm.tv", url.query == nil, url.fragment == nil,
            url.path.contains("/pic/"), !url.path.contains(".."),
            let relay = URL(string: "https://wsrv.nl/?url=" + ("lain.bgm.tv" + url.path).queryEncoded)
        else { return [url] }
        if mode == "relay" { return [relay, url] }
        if originProbe == nil || Date().timeIntervalSince(probeDate) > 900 {
            probeDate = Date()
            originProbe = Task {
                var req = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 2.0)
                req.setValue("image/*", forHTTPHeaderField: "Accept")
                do {
                    let data = try await fetch(req)
                    return CGImageSourceCreateWithData(data as CFData, nil) != nil
                } catch { return false }
            }
        }
        if await originProbe?.value == true { return [url, relay] }
        return [relay]
    }

    /// A new viewport supersedes queued work. At most three already-started
    /// decodes can finish, and a visible tile can join any of those requests.
    func prefetch(_ urls: [URL], mode: String, owner: UUID) {
        guard !Task.isCancelled else { return }
        queueOwner = owner
        var seen = Set<URL>()
        queue = urls.prefix(16).compactMap { url in
            guard url.scheme == "https", url.host == "lain.bgm.tv", url.path.hasPrefix("/pic/cover/"),
                url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
                seen.insert(url).inserted, WebAddress.allowed(url),
                images.object(forKey: "\(mode):540@\(url.absoluteString)" as NSString) == nil
            else { return nil }
            return (url, mode)
        }
        drainQueue()
    }

    func stopPrefetch(owner: UUID) {
        guard queueOwner == owner else { return }
        queue.removeAll()
        queueOwner = nil
    }

    private func drainQueue() {
        while workers < 3, !queue.isEmpty {
            let job = queue.removeFirst()
            let epoch = generation
            workers += 1
            Task(priority: .utility) {
                if generation == epoch {
                    _ = try? await load(job.url, maxPixels: 540, mode: job.mode, displayed: false)
                }
                workers -= 1
                drainQueue()
            }
        }
    }

    func load(_ url: URL, maxPixels: Int, mode: String, displayed: Bool = true) async throws -> CGImage {
        let key = "\(mode):\(maxPixels)@\(url.absoluteString)"
        let identity = "\(mode)@\(url.absoluteString)" as NSString
        func markVisible() {
            if displayed && !Task.isCancelled {
                recentlyDisplayed.setObject(key as NSString, forKey: identity)
            }
        }
        if let cached = images.object(forKey: key as NSString) {
            markVisible()
            return cached.image
        }
        let started = generation
        if let active = inFlight[key] {
            let image = try await active.value
            guard started == generation else { throw CancellationError() }
            markVisible()
            return image
        }
        let task = Task { () throws -> CGImage in
            let candidates = await imageAddresses(url, mode: mode)
            for address in candidates {
                try Task.checkCancellation()
                var request = URLRequest(url: address, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 9)
                request.setValue("image/*", forHTTPHeaderField: "Accept")
                guard let data = try? await fetch(request) else { continue }
                try Task.checkCancellation()
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                    let image = CGImageSourceCreateThumbnailAtIndex(
                        source, 0,
                        [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceShouldCacheImmediately: true,
                        ] as CFDictionary)
                else { continue }
                return image
            }
            throw MediaError.unexpectedData
        }
        inFlight[key] = task
        defer { if started == generation { inFlight[key] = nil } }
        let image = try await task.value
        guard started == generation, !task.isCancelled else { throw CancellationError() }
        images.setObject(WillDisplay(image), forKey: key as NSString, cost: image.height * image.bytesPerRow)
        markVisible()
        return image
    }
}

struct Artwork: View {
    let url: URL?
    var pixels = 540
    var alignment: Alignment = .center
    var symbol = "film.stack"
    @AppStorage("imageMode") private var mode = "automatic"
    @State private var bitmap: CGImage?
    @State private var displayedKey: String?
    @State private var failed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var key: String { "\(mode):\(pixels)@" + (url?.absoluteString ?? "") }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.artworkFill
                if displayedKey == key, let bitmap {
                    Image(decorative: bitmap, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: alignment)
                        .clipped()
                        .transition(.opacity)
                } else if url == nil || failed {
                    Image(systemName: symbol)
                        .font(.system(size: min(proxy.size.width, proxy.size.height) * 0.25, weight: .light))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
        .task(id: key) {
            let requested = key
            guard displayedKey != requested || bitmap == nil else { return }
            failed = false
            bitmap = nil
            guard let url else { return }
            do {
                let result = try await ArtworkCache.shared.load(url, maxPixels: pixels, mode: mode)
                try Task.checkCancellation()
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                    displayedKey = requested
                    bitmap = result
                }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

struct Poster: View {
    let show: Show
    var badge = true
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if show.posterURL == nil, let file = app.library.entries[show.id]?.previewFile {
                EpisodeStill(file: file)
            } else {
                Artwork(url: show.posterURL, alignment: .top)
            }
        }
        .aspectRatio(0.70, contentMode: .fit)
        .overlay(alignment: .topTrailing) {
            if badge, let label = show.scoreLabel {
                Label(label, systemImage: "star.fill")
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .labelStyle(ScoreStyle())
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(.black.opacity(0.68), in: Capsule())
                    .padding(7)
            }
        }
        .overlay(alignment: .bottom) {
            if let latest = app.library.entries[show.id]?.latest, !latest.completed, latest.fraction > 0 {
                ProgressView(value: latest.fraction)
                    .padding(.horizontal, 9).padding(.vertical, 8)
                    .background(
                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
            }
        }
        .clipShape(.rect(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(
                .primary.opacity(0.07), lineWidth: 0.6)
        }
    }
}

extension LibraryEntry {
    var previewFile: SavedFile? {
        files[nextEpisode] ?? latest.flatMap { files[$0.episode] } ?? files.keys.min().flatMap { files[$0] }
    }
}

struct ScoreStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.foregroundStyle(.yellow).imageScale(.small)
            configuration.title.foregroundStyle(.white)
        }
    }
}

struct PosterTile: View {
    let show: Show
    var subtitle: String?
    var inShelf = false
    // The same show can appear in several shelves at once. The origin must
    // identify the concrete tile, including when navigating back into a shelf.
    @Namespace private var origin
    var body: some View {
        NavigationLink(value: Destination.artwork(show, origin)) {
            VStack(alignment: .leading, spacing: 8) {
                Poster(show: show)
                    .matchedTransitionSource(id: show.id, in: origin) {
                        $0.clipShape(.rect(cornerRadius: 13, style: .continuous))
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(show.title).font(.system(size: 14, weight: .medium)).foregroundStyle(.primary)
                        .lineLimit(2, reservesSpace: inShelf || subtitle != nil)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if let subtitle {
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            [show.title, show.scoreLabel.map { "评分 \($0)" }, subtitle].compactMap { $0 }.joined(separator: "，")
        )
        .accessibilityIdentifier("poster-\(show.id)")
        .contextMenu { ShowMenu(show: show) }
        #if os(macOS)
        .modifier(MacPosterPlay(show: show))
        #endif
    }
}

extension Show {
    var posterURL: URL? {
        if thumbnail?.path.contains("/pic/cover/c/") == true { return image ?? thumbnail }
        return thumbnail ?? image
    }
}
