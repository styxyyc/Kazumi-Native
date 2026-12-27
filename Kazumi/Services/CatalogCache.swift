import CryptoKit
import Foundation
import KazumiCore

struct CachedSearch: Codable, Sendable {
    let items: [Show]
    let next: Int?
    let date: Date
}

struct CachedDetail: Codable, Sendable {
    let show: Show
    let episodes: [Episode]
    let date: Date
    var cast: [Credit]? = nil
    var staff: [Credit]? = nil
    var related: [Show]? = nil
}

/// A small offline index of successful public metadata responses. The first search page is keyed by every filter.
actor CatalogCache {
    static let shared = CatalogCache()
    private var files: CacheFiles
    private var root: URL { files.folder }
    private var requests: [Int: Task<[Episode], Error>] = [:]
    private var generation = 0
    init(root: URL = LocalFiles.cache.appending(path: "CatalogPages", directoryHint: .isDirectory)) {
        files = CacheFiles(folder: root, suffix: "json", count: 130, bytes: 40 << 20)
    }

    private func searchURL(_ options: SearchOptions) -> URL? {
        guard let data = try? options.body.encoded() else { return nil }
        let key = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent("query-" + key + ".json")
    }
    private func detailURL(_ id: Int) -> URL {
        root.appendingPathComponent("show-" + String(id) + ".json")
    }
    private func read<T: Decodable>(_ url: URL?) -> T? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    private func save(_ item: some Encodable, to url: URL?) {
        guard let url, let data = try? JSONEncoder().encode(item), data.count < 5 << 20 else { return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            files.didStore(url)
        } catch { return }
    }
    func search(_ options: SearchOptions) -> CachedSearch? { read(searchURL(options)) }
    func store(_ page: CachedSearch, for options: SearchOptions) {
        if !page.items.isEmpty { save(page, to: searchURL(options)) } else { clearSearch(options) }
    }
    func detail(_ id: Int) -> CachedDetail? { read(detailURL(id)) }
    /// Keep the home screen independent of per-subject network calls and private file names.
    func homeHighlights(
        library: MediaLibrary, feed: DiscoveryItems, recent: Bool, suggestions: Bool,
        today: Date = Date()
    ) -> HomeHighlights {
        var episodes: [Int: [Episode]] = [:]
        var enriched = library
        let entries = library.collected.filter { $0.id > 0 && $0.shelf != .dropped }
        if recent {
            for entry in entries.lazy.filter({ $0.shelf == .watching }).prefix(24) {
                if Task.isCancelled { return HomeHighlights() }
                if let cached = detail(entry.id), cached.show.id == entry.id {
                    episodes[entry.id] = cached.episodes
                }
            }
        }
        if suggestions {
            for entry in entries.lazy.filter({ $0.favorite && $0.show.tags.isEmpty }).prefix(24) {
                if Task.isCancelled { return HomeHighlights() }
                if let show = detail(entry.id)?.show, show.id == entry.id {
                    enriched.entries[entry.id]?.show.tags = show.tags
                    if entry.show.studio == nil { enriched.entries[entry.id]?.show.studio = show.studio }
                }
            }
        }
        return HomeHighlights(
            recent: recent ? library.recentBroadcasts(episodes: episodes, today: today) : [],
            suggestions: suggestions
                ? enriched.suggestions(in: feed.season + feed.ranking + feed.trends + feed.today()) : []
        )
    }
    func store(_ update: CachedDetail) {
        var merged = update
        // Metadata requests are independent. A refresh of the episode list alone must not
        // discard the previously displayed cast when the credits endpoint is unavailable.
        if update.cast == nil || update.staff == nil || update.related == nil, let previous = detail(update.show.id)
        {
            merged.cast = merged.cast ?? previous.cast
            merged.staff = merged.staff ?? previous.staff
            merged.related = merged.related ?? previous.related
        }
        save(merged, to: detailURL(update.show.id))
    }
    /// The local matcher and the detail screen can ask for the same series a few seconds apart.
    /// Only public identifiers and metadata are used in the shared catalog.
    func episodeMetadata(_ id: Int, known: Show? = nil) async throws -> [Episode] {
        guard id > 0, known == nil || known?.id == id else { throw MediaError.unexpectedData }
        let cached = detail(id)
        if let cached, !cached.episodes.isEmpty, abs(cached.date.timeIntervalSinceNow) < 900 {
            return cached.episodes
        }
        if let request = requests[id] { return try await request.value }
        let token = generation
        let task = Task {
            let list = try await Bangumi.shared.episodes(id)
            var subject = cached?.show ?? known
            if subject == nil { subject = try? await Bangumi.shared.detail(id) }
            if let subject, subject.id == id, !list.isEmpty, token == generation {
                let existing = detail(id)?.show
                store(CachedDetail(show: existing ?? subject, episodes: list, date: Date()))
            }
            return list
        }
        requests[id] = task
        defer { if generation == token { requests[id] = nil } }
        return try await task.value
    }
    func clearSearch(_ options: SearchOptions) {
        if let url = searchURL(options) { try? FileManager.default.removeItem(at: url) }
    }
    func diskUsage() throws -> Int64 { try files.usage() }

    @discardableResult func clear(queriesOnly: Bool = false) -> Bool {
        if queriesOnly { return files.clear(prefix: "query-") }
        generation += 1
        for request in requests.values { request.cancel() }
        requests.removeAll()
        return files.clear()
    }
}
