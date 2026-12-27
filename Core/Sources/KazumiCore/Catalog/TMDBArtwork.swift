import Foundation

public struct TMDBSeason: Hashable, Codable, Sendable {
    public let series: Int
    public let season: Int
    public let offset: Int

    public init?(series: Int, season: Int = 1, offset: Int = 0) {
        guard (1...999_999_999).contains(series), (0...9999).contains(season), (-5000...5000).contains(offset)
        else { return nil }
        self.series = series
        self.season = season
        self.offset = offset
    }
}

public struct SeasonStills: Sendable {
    public let source: TMDBSeason
    public let images: [Int: URL]
}

public actor TMDBArtwork {
    private let token: String
    private let fetch: @Sendable (URLRequest) async throws -> Data
    private struct Key: Hashable {
        let id: Int
        let link: TMDBSeason?
        let show: Show
    }
    private var cache: [Key: (Date, SeasonStills?)] = [:]

    public init(token: String) {
        self.token = token
        let http = HTTPClient(privateSession: true)
        fetch = { try await http.data(for: $0, limit: 5 << 20, retry: false) }
    }

    init(token: String, fetch: @escaping @Sendable (URLRequest) async throws -> Data) {
        self.token = token
        self.fetch = fetch
    }

    public func clear() { cache.removeAll() }

    private func get(_ path: String, parameters: [String: String] = [:]) async throws -> JSONValue {
        let base = try WebAddress.checked("https://api.themoviedb.org/3/" + path)
        var request = URLRequest(url: try WebAddress.adding(parameters, to: base))
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        try request.authorize(token, host: "api.themoviedb.org")
        return try JSONValue(data: await fetch(request))
    }

    public func verify() async throws {
        guard try await get("authentication")["success"].flag else { throw MediaError.message("读取令牌验证失败。") }
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)).joined()
    }

    static func match(_ show: Show, rows: [JSONValue]) -> TMDBSeason? {
        guard let year = show.year, show.id > 0 else { return nil }
        let titles = Set([show.title, show.original].map(normalized)).subtracting([""])
        let candidates = rows.compactMap { row -> Int? in
            let genres = row["genre_ids"].items.compactMap(\.int)
            guard !row["adult"].flag, row["first_air_date"].text.prefix(4) == year,
                genres.contains(16), let id = row["id"].int, id > 0,
                titles.contains(normalized(row["original_name"].text))
                    || titles.contains(normalized(row["name"].text))
            else { return nil }
            return id
        }
        guard Set(candidates).count == 1, let id = candidates.first else { return nil }
        return TMDBSeason(series: id)
    }

    private func locate(_ show: Show) async throws -> TMDBSeason? {
        guard let year = show.year, let title = show.original.nonEmpty ?? show.title.nonEmpty,
            !["剧场版", "电影", "Movie"].contains(show.format), title.count <= 180
        else { return nil }
        let result = try await get(
            "search/tv",
            parameters: [
                "query": title, "language": "zh-CN", "include_adult": "false", "first_air_date_year": year,
            ])
        return Self.match(show, rows: result["results"].items)
    }

    static func still(_ path: String) -> URL? {
        guard path.hasPrefix("/"), path.utf8.count < 150 else { return nil }
        let parts = path.dropFirst().split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, ["jpg", "png", "webp"].contains(String(parts[1])),
            parts[0].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/w300" + path)
    }

    /// Per-episode images stay separate from Bangumi metadata and are never written to the portable library.
    public func stills(_ show: Show, link: TMDBSeason? = nil) async throws -> SeasonStills? {
        guard show.id > 0 else { return nil }
        let key = Key(id: show.id, link: link, show: show)
        if let (expires, value) = cache[key], expires > Date() { return value }
        let target: TMDBSeason?
        if let link { target = link } else { target = try await locate(show) }
        try Task.checkCancellation()
        cache = cache.filter { $0.value.0 > Date() }
        if cache.count >= 100, let old = cache.min(by: { $0.value.0 < $1.value.0 })?.key { cache[old] = nil }
        guard let target else {
            cache[key] = (Date().addingTimeInterval(900), nil)
            return nil
        }
        guard TMDBSeason(series: target.series, season: target.season, offset: target.offset) != nil else {
            throw MediaError.unexpectedData
        }
        let response = try await get(
            "tv/\(target.series)/season/\(target.season)", parameters: ["language": "zh-CN"])
        guard response["season_number"].int == target.season, case .array(let rows) = response["episodes"] else {
            throw MediaError.unexpectedData
        }
        var images: [Int: URL] = [:]
        for row in rows {
            guard let n = row["episode_number"].int, (1...100_000).contains(n), n > target.offset,
                let url = Self.still(row["still_path"].text)
            else { continue }
            images[n - target.offset] = url
        }
        let value = SeasonStills(source: target, images: images)
        try Task.checkCancellation()
        cache[key] = (Date().addingTimeInterval(3600), value)
        return value
    }
}
