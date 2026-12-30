import Foundation

/// The public trending endpoint covers the last 30 days. Daily and weekly
/// charts use this week's broadcast calendar, which exposes watching counts.
public enum CatalogFeed: String, Codable, Hashable, Sendable, CaseIterable {
    case latest, popular, acclaimed, daily, weekly, annual

    public var title: String {
        switch self {
        case .latest: "最新动画"
        case .popular: "热门动画"
        case .acclaimed: "高分佳作"
        case .daily: "日榜"
        case .weekly: "周榜"
        case .annual: "年榜"
        }
    }
}

public struct CatalogEntry: Identifiable, Codable, Sendable, Equatable {
    public let show: Show
    public let activity: Int?
    public var id: Int { show.id }

    public init(_ show: Show, activity: Int? = nil) {
        self.show = show
        self.activity = activity.flatMap { $0 >= 0 ? $0 : nil }
    }
}

/// Pin the time window for the life of a list. A page requested after
/// midnight must not silently jump to another month or skip its first page.
public struct CatalogCursor: Hashable, Codable, Sendable {
    public let feed: CatalogFeed
    public let cutoff: String
    public let weekday: Int
    public private(set) var year: Int
    public private(set) var month: Int
    public private(set) var offset: Int

    public init(_ feed: CatalogFeed, now: Date = Date(), timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.feed = feed
        weekday = BroadcastDay.today(now, calendar: calendar)
        year = calendar.component(.year, from: now)
        month = calendar.component(.month, from: now)
        cutoff = String(format: "%04d-%02d-%02d", year, month, calendar.component(.day, from: now))
        offset = 0
    }

    var limit: Int { feed == .latest ? 80 : 48 }

    private var previousMonth: Self? {
        guard feed == .latest, year > 1900 || month > 1 else { return nil }
        var next = self
        next.offset = 0
        next.month = month == 1 ? 12 : month - 1
        if month == 1 { next.year -= 1 }
        return next
    }

    public func page(_ json: JSONValue) throws -> CatalogPage {
        if feed == .daily || feed == .weekly {
            guard case .array(let days) = json else { throw MediaError.unexpectedData }
            var entries = [CatalogEntry]()
            var seen = Set<Int>()
            var found = false
            for day in days {
                guard let index = day["weekday"]["id"].int, (1...7).contains(index),
                    (feed == .weekly || weekday == index), case .array(let items) = day["items"]
                else { continue }
                found = true
                for row in items {
                    if let show = Show(json: row), seen.insert(show.id).inserted {
                        entries.append(CatalogEntry(show, activity: row["collection"]["doing"].int))
                    }
                }
            }
            guard found else { throw MediaError.unexpectedData }
            entries.sort {
                ($0.activity ?? -1, $0.show.votes ?? 0, $0.id) > ($1.activity ?? -1, $1.show.votes ?? 0, $1.id)
            }
            return CatalogPage(entries: entries, next: nil)
        }

        guard case .array(let rows) = json["data"] else { throw MediaError.unexpectedData }
        var seen = Set<Int>()
        var entries = rows.compactMap { row -> CatalogEntry? in
            let item = feed == .popular ? row["subject"] : row
            guard let show = Show(json: item) else { return nil }
            switch feed {
            case .latest:
                guard released(show.date, inMonth: month) else { return nil }
            case .annual:
                guard released(show.date, inMonth: nil), (show.rank ?? 0) > 0 else { return nil }
            case .acclaimed:
                guard (show.rank ?? 0) > 0 else { return nil }
            default: break
            }
            guard seen.insert(show.id).inserted else { return nil }
            return CatalogEntry(show, activity: feed == .popular ? row["count"].int : nil)
        }
        if feed == .latest {
            entries.sort { $0.show.date > $1.show.date }
        }
        // Advance by server rows, including duplicates, filtered entries and
        // future premieres. Some endpoints silently cap the requested limit.
        var next = self
        next.offset += rows.count
        let more = !rows.isEmpty && (json["total"].int.map { next.offset < $0 } ?? (rows.count == limit))
        return CatalogPage(entries: entries, next: more ? next : previousMonth)
    }

    private func released(_ value: String, inMonth expected: Int?) -> Bool {
        value <= cutoff && validCatalogDate(value, inYear: year, month: expected)
    }
}

private func validCatalogDate(
    _ value: String, inYear expectedYear: Int? = nil, month expectedMonth: Int? = nil
) -> Bool {
    guard value.utf8.count == 10 else { return false }
    let parts = value.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[1].count == 2, parts[2].count == 2, let year = Int(parts[0]), year > 0,
        let month = Int(parts[1]), let day = Int(parts[2]),
        String(format: "%04d-%02d-%02d", year, month, day) == value
    else { return false }
    if let expectedYear, parts[0] != String(expectedYear) { return false }
    if let expectedMonth, month != expectedMonth { return false }
    return DateComponents(year: year, month: month, day: day).isValidDate(in: Calendar(identifier: .gregorian))
}

/// Known calendar dates only. A scheduled episode need not be available for playback.
public struct EpisodeSchedule: Sendable, Equatable {
    public struct Group: Sendable, Equatable {
        public let date: String
        public let isToday: Bool
        /// Season positions. Keep the original episode's ordinal for display.
        public let numbers: [Int]
    }

    public let latest: Group?
    public let next: Group?

    public init(_ episodes: [Episode], now: Date = Date(), timeZone: TimeZone = .current) {
        let today = CatalogCursor(.daily, now: now, timeZone: timeZone).cutoff
        var days: [String: Set<Int>] = [:]
        for episode in episodes where episode.id > 0 && episode.number > 0 && validCatalogDate(episode.date) {
            days[episode.date, default: []].insert(episode.number)
        }
        func group(_ date: String) -> Group {
            Group(date: date, isToday: date == today, numbers: days[date, default: []].sorted())
        }
        latest = days.keys.lazy.filter { $0 <= today }.max().map(group)
        next = days.keys.lazy.filter { $0 > today }.min().map(group)
    }
}

public struct CatalogPage: Codable, Equatable, Sendable {
    public let entries: [CatalogEntry]
    public let next: CatalogCursor?

    public init(entries: [CatalogEntry], next: CatalogCursor?) {
        self.entries = entries
        self.next = next
    }
}

extension Bangumi {
    func catalogRequest(_ cursor: CatalogCursor) throws -> URLRequest {
        guard (0...1_000_000).contains(cursor.offset), (1...12).contains(cursor.month),
            (1900...9999).contains(cursor.year)
        else { throw MediaError.unexpectedData }
        var parameters = ["type": "2", "limit": String(cursor.limit), "offset": String(cursor.offset)]
        switch cursor.feed {
        case .daily, .weekly:
            return try request("/calendar")
        case .popular:
            return try request("/p1/trending/subjects", parameters: parameters, next: true)
        case .latest:
            parameters["sort"] = "date"
            parameters["year"] = String(cursor.year)
            parameters["month"] = String(cursor.month)
        case .annual, .acclaimed:
            parameters["sort"] = "rank"
            if cursor.feed == .annual { parameters["year"] = String(cursor.year) }
        }
        return try request("/v0/subjects", parameters: parameters)
    }

    public func catalog(_ cursor: CatalogCursor, refresh: Bool = false) async throws -> CatalogPage {
        let query = try catalogRequest(cursor)
        let popular = cursor.feed == .popular && cursor.offset == 0
        return try await read(query, reserve: popular ? .seconds(3) : .zero, retry: !popular) { data in
            let page = try cursor.page(data)
            if cursor.offset == 0 && (popular || cursor.feed == .acclaimed) && page.entries.isEmpty {
                throw MediaError.unexpectedData
            }
            return page
        }
    }
}
