import Foundation
import KazumiCore
import Network
import Observation

enum DiscoveryPart: String, Sendable, CaseIterable {
    case trends, season, ranking, calendar
    case latest
}

struct DiscoveryItems: Codable, Sendable {
    var trends: [Show] = []
    var season: [Show] = []
    var ranking: [Show] = []
    var days: [BroadcastDay] = []
    var fetched: Date?  // Older snapshots recorded one date for all four sections.
    var updates: [String: Date]?
    // Missing in older snapshots. Only the first page of each chart is persisted.
    var latest: [Show]?
    var cursors: [String: MacCatalogCursor]?

    func today(_ day: Int = BroadcastDay.today()) -> [Show] { days.first { $0.id == day }?.shows ?? [] }

    func hasContent(_ part: DiscoveryPart) -> Bool {
        switch part {
        case .trends: !trends.isEmpty
        case .season: !season.isEmpty
        case .ranking: !ranking.isEmpty
        case .calendar: !days.isEmpty
        case .latest: latest?.isEmpty == false
        }
    }

    func fresh(_ part: DiscoveryPart, at now: Date = Date()) -> Bool {
        guard let date = updates?[part.rawValue] ?? fetched, hasContent(part) else { return false }
        if part == .calendar, !Calendar.current.isDate(date, inSameDayAs: now) { return false }
        if part == .latest, !Calendar.current.isDate(date, inSameDayAs: now) { return false }
        if part == .season, Season(date: date) != Season(date: now) { return false }
        return (0..<1800).contains(now.timeIntervalSince(date))
    }

    mutating func merge(_ response: Discovery.Response, for part: DiscoveryPart, date: Date = Date()) throws {
        // Public charts and the weekly schedule have no user filters. An empty
        // payload must not evict a populated snapshot or mark it as refreshed.
        switch (part, response) {
        case (.calendar, .days(let days)):
            guard days.contains(where: { !$0.shows.isEmpty }) else { throw MediaError.unexpectedData }
        case (.trends, .shows(let shows)), (.season, .shows(let shows)), (.ranking, .shows(let shows)):
            guard !shows.isEmpty else { throw MediaError.unexpectedData }
        case (.latest, .chart(let page)), (.trends, .chart(let page)), (.ranking, .chart(let page)):
            guard !page.shows.isEmpty else { throw MediaError.unexpectedData }
        default: throw MediaError.unexpectedData
        }
        if let fetched, updates == nil {
            updates = Dictionary(
                uniqueKeysWithValues: DiscoveryPart.allCases.filter(hasContent).map { ($0.rawValue, fetched) })
        }
        fetched = nil
        switch (part, response) {
        case (.trends, .shows(let values)): trends = values.unique()
        case (.season, .shows(let values)): season = values.unique()
        case (.ranking, .shows(let values)): ranking = values.unique()
        case (.trends, .chart(let page)): trends = page.shows.unique()
        case (.ranking, .chart(let page)): ranking = page.shows.unique()
        case (.latest, .chart(let page)): latest = page.shows.unique()
        case (.calendar, .days(let values)): days = values
        default: throw MediaError.unexpectedData
        }
        if case .chart(let page) = response {
            if cursors == nil { cursors = [:] }
            cursors?[part.rawValue] = page.next
        }
        if updates == nil { updates = [:] }
        updates?[part.rawValue] = date
    }
}

private actor DiscoveryDisk {
    private let file: URL?
    private var lastWrite = -1
    init(file: URL?) { self.file = file }

    func read() -> DiscoveryItems? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(DiscoveryItems.self, from: data)
    }

    func write(_ items: DiscoveryItems, revision: Int) {
        guard let file, revision > lastWrite else { return }
        lastWrite = revision
        // Unstamped records may still be visible after clearing the disk cache.
        // Avoid saving them again when a different tab fetches another section.
        var snapshot = items
        if snapshot.updates?[DiscoveryPart.trends.rawValue] == nil { snapshot.trends = [] }
        if snapshot.updates?[DiscoveryPart.season.rawValue] == nil { snapshot.season = [] }
        if snapshot.updates?[DiscoveryPart.ranking.rawValue] == nil { snapshot.ranking = [] }
        if snapshot.updates?[DiscoveryPart.calendar.rawValue] == nil { snapshot.days = [] }
        if snapshot.updates?[DiscoveryPart.latest.rawValue] == nil { snapshot.latest = nil }
        snapshot.cursors = snapshot.cursors?.filter { snapshot.updates?[$0.key] != nil }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
    }

    func diskUsage() throws -> Int64 {
        guard let file else { return 0 }
        return try CacheFiles.bytes(at: file)
    }

    func clear(revision: Int) throws {
        guard let file, revision > lastWrite else { return }
        lastWrite = revision
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}

/// A failed chart should not block the calendar or discard cached shelves.
/// Concurrent tabs that need the same section share a single request.
@MainActor @Observable
final class Discovery {
    enum Response: Sendable {
        case shows([Show]), days([BroadcastDay])
        case chart(MacCatalogPage)
    }
    typealias Fetch = @Sendable (DiscoveryPart) async throws -> Response

    private(set) var items = DiscoveryItems()
    private(set) var revision = 0
    private(set) var offline = false
    private var failures: [DiscoveryPart: String] = [:]
    private var cleared = Set<DiscoveryPart>()
    private var pending: [DiscoveryPart: Task<Void, Never>] = [:]
    private var restoring: Task<DiscoveryItems?, Never>?
    @ObservationIgnored private let monitor: NWPathMonitor?
    @ObservationIgnored private let disk: DiscoveryDisk
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var streams: [MacChart: MacCatalogStream] = [:]

    func stream(_ chart: MacChart) -> MacCatalogStream {
        if let stream = streams[chart] { return stream }
        let stream = MacCatalogStream()
        stream.reset(chart.seed(items))
        streams[chart] = stream
        return stream
    }

    init(cache: URL? = LocalFiles.discovery, observePath: Bool = true, fetch: Fetch? = nil) {
        let disk = DiscoveryDisk(file: cache)
        self.disk = disk
        self.fetch = fetch ?? Self.fetchPart
        monitor = observePath ? NWPathMonitor() : nil
        if cache != nil { restoring = Task { await disk.read() } }
        monitor?.pathUpdateHandler = { [weak self] path in
            let disconnected = path.status == .unsatisfied
            Task { @MainActor in
                guard let self else { return }
                let reconnect = self.offline && !disconnected
                self.offline = disconnected
                if reconnect { await self.retry(Set(self.failures.keys)) }
            }
        }
        monitor?.start(queue: DispatchQueue(label: "app.kazuminative.network"))
    }

    isolated deinit {
        monitor?.cancel()
        restoring?.cancel()
        for task in pending.values { task.cancel() }
    }

    func loading(_ parts: Set<DiscoveryPart>) -> Bool {
        !parts.isEmpty && (restoring != nil || !parts.isDisjoint(with: pending.keys))
    }

    func issue(_ parts: Set<DiscoveryPart>) -> String? {
        if let error = DiscoveryPart.allCases.lazy.filter(parts.contains).compactMap({ self.failures[$0] }).first {
            return error
        }
        return cleared.isDisjoint(with: parts) ? nil : "已清除缓存，可重新载入。"
    }

    func retry(_ parts: Set<DiscoveryPart>) async {
        await load(parts.intersection(cleared.union(failures.keys)), refresh: true)
    }

    func load(_ parts: Set<DiscoveryPart>, refresh: Bool = false) async {
        guard !parts.isEmpty, !Task.isCancelled else { return }
        let key = generation
        if let read = restoring {
            let saved = await read.value
            guard key == generation, !Task.isCancelled else { return }
            if restoring != nil {
                if let saved {
                    items = saved
                    for (chart, stream) in streams { stream.reset(chart.seed(saved)) }
                    revision &+= 1
                }
                restoring = nil
            }
        }
        var requests: [Task<Void, Never>] = []
        for part in DiscoveryPart.allCases where parts.contains(part) {
            if let job = pending[part] {
                requests.append(job)
                continue
            }
            guard refresh || !items.fresh(part) else { continue }
            failures[part] = nil
            cleared.remove(part)
            let job = Task { [weak self, fetch] in
                do {
                    let result = try await fetch(part)
                    guard let self, self.generation == key, !Task.isCancelled else { return }
                    try self.items.merge(result, for: part)
                    for (chart, stream) in self.streams where chart.part == part {
                        stream.reset(chart.seed(self.items))
                    }
                    self.pending[part] = nil
                    self.revision &+= 1
                    await self.disk.write(self.items, revision: self.revision)
                } catch {
                    guard let self, self.generation == key else { return }
                    self.pending[part] = nil
                    if !Task.isCancelled { self.failures[part] = readableError(error) }
                }
            }
            requests.append(job)
            pending[part] = job
        }
        for job in requests { await job.value }
    }

    func diskUsage() async throws -> Int64 { try await disk.diskUsage() }

    func clearDiskCache() async throws {
        generation = UUID()
        restoring?.cancel()
        restoring = nil
        for job in pending.values { job.cancel() }
        pending.removeAll()
        for stream in streams.values { stream.cancel() }
        failures.removeAll()
        cleared = Set(DiscoveryPart.allCases.filter { !items.hasContent($0) })
        items.fetched = nil
        items.updates = nil
        revision &+= 1
        try await disk.clear(revision: revision)
    }

    private nonisolated static func fetchPart(_ part: DiscoveryPart) async throws -> Response {
        let api = Bangumi.shared
        switch part {
        case .trends, .ranking, .latest:
            let cursor: MacCatalogCursor = part == .latest ? .newest() : part == .ranking ? .ranking(0) : .popular(0)
            let page = try await api.catalogPage(from: cursor)
            return .chart(page)
        case .season: return .shows(try await api.search(.init(season: Season(), sort: .heat), limit: 48).items)
        case .calendar: return .days(try await api.calendar())
        }
    }
}
