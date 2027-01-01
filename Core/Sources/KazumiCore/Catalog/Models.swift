import Foundation

public struct Show: Codable, Hashable, Identifiable, Sendable {
    public let id: Int
    public var title: String
    public var original: String
    /// Catalog names for local filtering and manual searches only.
    public internal(set) var catalogAliases: [String]?
    public var image: URL?
    public var thumbnail: URL?
    public var summary: String
    public var score: Double?
    public var votes: Int?
    public var rank: Int?
    public var date: String
    public var format: String
    public var tags: [String]
    public var episodeCount: Int?
    public var studio: String?
    public var weekday: Int?
    public var year: String? { Int(date.prefix(4)).flatMap { (1800...9999).contains($0) ? String($0) : nil } }
    public var isPersonal: Bool { id < 0 }
    public var webURL: URL? { id > 0 ? URL(string: "https://bgm.tv/subject/\(id)") : nil }
    public var differentTitle: String? { original == title ? nil : original.nonEmpty }
    public var scoreLabel: String? { score.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil } }

    public func matchesLibraryTitle(_ query: String) -> Bool {
        title.localizedStandardContains(query) || differentTitle?.localizedStandardContains(query) == true
            || catalogAliases?.contains { $0.localizedStandardContains(query) } == true
    }

    public init(
        id: Int, title: String, original: String = "", image: URL? = nil, thumbnail: URL? = nil,
        summary: String = "",
        score: Double? = nil, votes: Int? = nil, rank: Int? = nil, date: String = "", format: String = "",
        tags: [String] = [], episodeCount: Int? = nil, studio: String? = nil, weekday: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.original = original
        self.image = image
        self.thumbnail = thumbnail
        self.summary = summary
        self.score = score
        self.votes = votes
        self.rank = rank
        self.date = date
        self.format = format
        self.tags = tags
        self.episodeCount = episodeCount
        self.studio = studio
        self.weekday = weekday
    }

    public init?(json: JSONValue) {
        guard let id = json["id"].int, id > 0, (json["type"].int ?? 2) == 2, !json["nsfw"].flag,
            let title = json["name_cn"].text.nonEmpty ?? json["nameCN"].text.nonEmpty ?? json["name"].text.nonEmpty
        else { return nil }
        let images = json["images"]
        let art = Self.picture(images["large"].text) ?? Self.picture(json["image"].text)
        let thumb = Self.picture(images["common"].text) ?? Self.picture(images["medium"].text)
        let rating = json["rating"]
        let info = json["infobox"].items
        let metadata = json["meta_tags"].items + json["metaTags"].items
        var tags: [String] = []
        for t in metadata.map(\.text) + json["tags"].items.map({ $0["name"].text }) {
            if !tags.contains(t), t.nonEmpty != nil, t.count < 24 { tags.append(t) }
        }
        let day = json["air_weekday"].int
        let count = json["eps"].int ?? json["total_episodes"].int ?? 0
        let date = json["date"].text.nonEmpty ?? json["air_date"].text.nonEmpty ?? ""
        let studio = info.first(where: { $0["key"].text == "动画制作" })?["value"]
        let agency = studio?.text.nonEmpty ?? studio?.items.first?["v"].text.nonEmpty
        self.init(
            id: id, title: title, original: json["name"].text.trimmed, image: art ?? thumb, thumbnail: thumb ?? art,
            summary: json["summary"].text.trimmed, score: rating["score"].number, votes: rating["total"].int,
            rank: rating["rank"].int,
            date: date == "0000-00-00" ? "" : date,
            format: json["platform"].text.nonEmpty ?? json["platform"]["type"].text, tags: Array(tags.prefix(12)),
            episodeCount: count > 0 ? count : nil, studio: agency, weekday: day)
        catalogAliases = aliases(from: info)
    }

    private func aliases(from info: [JSONValue]) -> [String]? {
        guard !info.isEmpty else { return nil }
        func key(_ name: String) -> String {
            name.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
        }
        var seen = Set([key(title), key(original)])
        var names: [String] = []
        for field in info where field["key"] == .string("别名") {
            let value = field["value"]
            let items = if case .array(let list) = value { list } else { [value] }
            for item in items {
                let text = if case .object = item { item["v"] } else { item }
                guard case .string(let raw) = text, let alias = raw.nonEmpty, alias.count <= 120,
                    !alias.contains("://"), alias.rangeOfCharacter(from: .controlCharacters) == nil,
                    seen.insert(key(alias)).inserted
                else { continue }
                names.append(alias)
                if names.count == 8 { return names }
            }
        }
        return names.isEmpty ? nil : names
    }

    public static func picture(_ value: String) -> URL? {
        guard var parts = URLComponents(string: value), let host = parts.host else { return nil }
        if host == "lain.agm.lat" {
            // Keep the user's independent artwork policy and canonical cache key.
            parts.host = "lain.bgm.tv"
            guard let original = parts.url, PublicImageID(original) != nil else { return nil }
            return original
        }
        guard host == "bgm.tv" || host.hasSuffix(".bgm.tv") || host.hasSuffix(".bangumi.tv") else { return nil }
        parts.scheme = "https"
        return parts.url.flatMap { WebAddress.allowed($0) ? $0 : nil }
    }

    public static func personal(title: String, count: Int = 1) -> Show {
        Show(id: -Int.random(in: 1...9_000_000_000_000), title: title.nonEmpty ?? "我的视频", episodeCount: count)
    }
}

public struct Episode: Codable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let number: Int
    public let title: String
    public let date: String
    public let duration: Int?
    public let synopsis: String
    public let ordinal: String
    public init(
        id: Int, number: Int, title: String = "", date: String = "", duration: Int? = nil, synopsis: String = "",
        ordinal: String? = nil
    ) {
        self.id = id
        self.number = number
        self.title = title
        self.date = date
        self.duration = duration
        self.synopsis = synopsis
        self.ordinal = ordinal ?? String(number)
    }
    public var label: String { "第 \(ordinal) 集" }
    public var caption: String { [label, title.nonEmpty].compactMap { $0 }.joined(separator: "  ") }
}

public struct Credit: Codable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let job: String
    public let avatar: URL?
    public let person: Bool
    public var link: URL? { URL(string: "https://bgm.tv/\(person ? "person" : "character")/\(id)") }
}

public struct BroadcastDay: Codable, Identifiable, Sendable {
    public let id: Int
    public var shows: [Show]
    public init(id: Int, shows: [Show]) { self.id = id; self.shows = shows }
    public static func today(_ date: Date = Date(), calendar: Calendar = .current) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7 + 1
    }
}

public struct Season: Hashable, Codable, Sendable, Identifiable {
    public let year: Int
    public let quarter: Int
    public var id: String { "\(year)-\(quarter)" }
    public init(year: Int, quarter: Int) { self.year = year; self.quarter = min(4, max(1, quarter)) }
    public init(date: Date = Date()) {
        let cal = Calendar(identifier: .gregorian)
        self.init(year: cal.component(.year, from: date), quarter: (cal.component(.month, from: date) - 1) / 3 + 1)
    }
    public var title: String { "\(year) 年 \(["冬","春","夏","秋"][quarter - 1])季" }
    public var start: String { String(format: "%04d-%02d-01", year, (quarter - 1) * 3 + 1) }
    public var end: String { shifted(1).start }
    public func shifted(_ by: Int) -> Season {
        let count = year * 4 + quarter - 1 + by
        return Season(year: count / 4, quarter: count % 4 + 1)
    }
}

public enum SortOrder: String, CaseIterable, Sendable {
    case match, heat, rank, score
    public var label: String {
        switch self {
        case .match: "相关度"
        case .heat: "热度"
        case .rank: "排名"
        case .score: "评分"
        }
    }
}

public struct SearchOptions: Hashable, Sendable {
    public var keyword: String
    public var tag: String?
    public var year: Int?
    public var season: Season?
    public var sort: SortOrder
    public init(
        _ keyword: String = "", tag: String? = nil, year: Int? = nil, season: Season? = nil,
        sort: SortOrder = .match
    ) {
        self.keyword = keyword; self.tag = tag; self.year = year; self.season = season; self.sort = sort
    }
    public var body: JSONValue {
        var filter: [String: JSONValue] = ["type": .array([.int(2)])]
        if let tag = tag?.nonEmpty { filter["tag"] = .array([.string(tag)]) }
        if let season {
            filter["air_date"] = .array([.string(">=\(season.start)"), .string("<\(season.end)")])
        } else if let year {
            filter["air_date"] = .array([.string(">=\(year)-01-01"), .string("<\(year + 1)-01-01")])
        }
        return .object([
            "keyword": .string(keyword.trimmed), "sort": .string(sort.rawValue), "filter": .object(filter),
        ])
    }
}
