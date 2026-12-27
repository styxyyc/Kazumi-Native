import Foundation

public struct Bangumi: Sendable {
    public static let shared = Bangumi()
    public let http: HTTPClient
    public init(http: HTTPClient = .shared) { self.http = http }

    func request(
        _ path: String, parameters: [String: String] = [:], body: JSONValue? = nil,
        token: String? = nil, next: Bool = false
    ) throws -> URLRequest {
        let base = next ? "https://next.bgm.tv" : "https://api.bgm.tv"
        let url = try WebAddress.adding(parameters, to: WebAddress.checked(base + path))
        var request = URLRequest(url: url)
        request.setValue(HTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try body.encoded()
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token { try request.authorize(token, host: "api.bgm.tv") }
        return request
    }

    public func trending() async throws -> [Show] {
        do {
            let data = try await http.json(
                request("/p1/trending/subjects", parameters: ["type": "2", "limit": "24"], next: true))
            let shows = data["data"].items.compactMap { Show(json: $0["subject"]) }
            guard !shows.isEmpty else { throw MediaError.unexpectedData }
            return shows
        } catch {
            try Task.checkCancellation()
            return try await search(SearchOptions(sort: .heat)).items
        }
    }

    public func calendar() async throws -> [BroadcastDay] {
        let days = try await http.json(request("/calendar")).items
        let parsed = days.compactMap { day -> BroadcastDay? in
            guard let n = day["weekday"]["id"].int, (1...7).contains(n) else { return nil }
            let shows = day["items"].items.compactMap(Show.init(json:)).sorted { ($0.votes ?? 0) > ($1.votes ?? 0) }
            return BroadcastDay(id: n, shows: shows)
        }
        guard !parsed.isEmpty else { throw MediaError.unexpectedData }
        return parsed
    }

    public struct SearchPage: Sendable {
        public let items: [Show]
        public let next: Int?
        public var limited = false
    }

    public func search(_ options: SearchOptions, offset: Int = 0, limit: Int = 24) async throws -> SearchPage {
        guard (0...1_000_000).contains(offset), (1...100).contains(limit) else { throw MediaError.unexpectedData }
        var query = try request(
            "/v0/search/subjects", parameters: ["offset": String(offset), "limit": String(limit)],
            body: options.body)
        query.timeoutInterval = 6
        let data: JSONValue
        do {
            data = try await http.json(query)
        } catch {
            try Task.checkCancellation()
            let temporary =
                (error as? URLError)?.code == .timedOut
                || [502, 503, 504].contains(where: { (error as? MediaError) == .status($0) })
            guard temporary, options.tag == nil else { throw error }
            if let word = options.keyword.nonEmpty, options.sort == .match, options.year == nil,
                options.season == nil,
                word != ".", word != "..", word.count <= 180
            {
                return try await searchTitle(word, offset: offset, limit: min(25, limit))
            }
            if options.keyword.nonEmpty == nil, let season = options.season, options.sort == .heat, offset == 0 {
                return try await seasonalFallback(season, limit: limit)
            }
            throw error
        }
        let nodes = data["data"].items
        guard case .array = data["data"] else { throw MediaError.unexpectedData }
        let hasMore =
            !nodes.isEmpty && (data["total"].int.map { offset + nodes.count < $0 } ?? (nodes.count == limit))
        return SearchPage(items: nodes.compactMap(Show.init(json:)), next: hasMore ? offset + nodes.count : nil)
    }

    private func searchTitle(_ word: String, offset: Int, limit: Int) async throws -> SearchPage {
        var query = try request(
            "/search/subject/" + word.queryEncoded,
            parameters: [
                "type": "2", "responseGroup": "large", "start": String(offset), "max_results": String(limit),
            ])
        query.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        query.timeoutInterval = 7
        let result = try JSONValue(data: await http.data(for: query, retry: false))
        let rows = result["list"].items
        guard case .array = result["list"] else {
            if result["results"].int == 0 { return SearchPage(items: [], next: nil) }
            throw MediaError.unexpectedData
        }
        let more = !rows.isEmpty && (result["results"].int ?? 0) > offset + rows.count
        return SearchPage(items: rows.compactMap(Show.init(json:)), next: more ? offset + rows.count : nil)
    }

    private func seasonalFallback(_ season: Season, limit: Int) async throws -> SearchPage {
        let month = (season.quarter - 1) * 3 + 1
        var items = await withTaskGroup(of: [Show].self) { group in
            for n in month..<(month + 3) {
                group.addTask {
                    do {
                        var query = try request(
                            "/v0/subjects",
                            parameters: [
                                "type": "2", "sort": "rank", "year": String(season.year), "month": String(n),
                                "limit": "50",
                            ])
                        query.timeoutInterval = 5
                        let page = try JSONValue(data: await http.data(for: query, retry: false))
                        return page["data"].items.compactMap(Show.init(json:))
                    } catch { return [] }
                }
            }
            var combined: [Show] = []
            for await batch in group { combined += batch }
            return combined
        }
        try Task.checkCancellation()
        if items.isEmpty, season == Season() {
            items = try await calendar().flatMap(\.shows)
        }
        let matching = items.unique().filter { $0.date >= season.start && $0.date < season.end }
            .sorted { ($0.votes ?? 0, $0.id) > ($1.votes ?? 0, $1.id) }
        guard !matching.isEmpty else { throw URLError(.timedOut) }
        return SearchPage(items: Array(matching.prefix(limit)), next: nil, limited: true)
    }

    public func topRanked() async throws -> [Show] {
        let data = try await http.json(
            request("/v0/subjects", parameters: ["type": "2", "sort": "rank", "limit": "24"]))
        return data["data"].items.compactMap(Show.init(json:))
    }

    public func detail(_ id: Int) async throws -> Show {
        let data = try await http.json(request("/v0/subjects/\(id)"))
        guard let item = Show(json: data) else { throw MediaError.unexpectedData }
        return item
    }

    public func related(_ id: Int) async throws -> [Show] {
        try await http.json(request("/v0/subjects/\(id)/subjects")).items.compactMap(Show.init(json:)).unique()
    }

    public func credits(_ id: Int, staff: Bool) async throws -> [Credit] {
        let data = try await http.json(request("/v0/subjects/\(id)/" + (staff ? "persons" : "characters")))
        var seen = Set<Int>()
        return data.items.compactMap { node -> Credit? in
            guard let id = node["id"].int, let name = node["name"].text.nonEmpty, seen.insert(id).inserted else {
                return nil
            }
            let actor = node["actors"].items.first?["name"].text.nonEmpty
            let job = actor.map { "配音 · " + $0 } ?? node["relation"].text
            return Credit(
                id: id, name: name, job: job, avatar: Show.picture(node["images"]["medium"].text), person: staff)
        }
    }

    public func episodes(_ id: Int) async throws -> [Episode] {
        guard id > 0 else { throw MediaError.unexpectedData }
        do {
            return try await episodePages(id)
        } catch {
            try Task.checkCancellation()
            guard
                (error as? URLError)?.code == .timedOut
                    || [502, 503, 504].contains(where: { (error as? MediaError) == .status($0) })
            else { throw error }
            let other = try await http.json(request("/subject/\(id)/ep"))
            guard other["id"].int == id, case .array = other["eps"] else { throw MediaError.unexpectedData }
            return Self.mainEpisodes(other["eps"].items)
        }
    }

    static func mainEpisodes(_ rows: [JSONValue]) -> [Episode] {
        var seen = Set<Int>()
        return rows.filter { row in
            guard let id = row["id"].int, id > 0, row["type"].int == 0 else { return false }
            return seen.insert(id).inserted
        }
        .sorted {
            ($0["sort"].number ?? .greatestFiniteMagnitude) < ($1["sort"].number ?? .greatestFiniteMagnitude)
        }
        .enumerated().compactMap { index, row in
            guard let id = row["id"].int else { return nil }
            return Self.episode(row, id: id, number: index + 1)
        }
    }

    private static func episode(_ row: JSONValue, id: Int, number: Int) -> Episode {
        let duration = row["duration"].text.split(separator: ":").compactMap { Int($0) }
        var seconds = row["duration_seconds"].int
        if seconds == nil, duration.count == 3, (0...99).contains(duration[0]),
            (0...59).contains(duration[1]), (0...59).contains(duration[2])
        {
            seconds = duration[0] * 3600 + duration[1] * 60 + duration[2]
        }
        return Episode(
            id: id, number: number, title: row["name_cn"].text.nonEmpty ?? row["name"].text.trimmed,
            date: row["airdate"].text, duration: seconds, synopsis: row["desc"].text.trimmed,
            ordinal: row["sort"].text.nonEmpty ?? String(number))
    }

    private func episodePages(_ id: Int) async throws -> [Episode] {
        var results: [Episode] = []
        var seen = Set<Int>()
        var offset = 0
        repeat {
            var query = try request(
                "/v0/episodes",
                parameters: [
                    "subject_id": String(id), "type": "0", "limit": "100", "offset": String(offset),
                ])
            query.timeoutInterval = 6
            let data = try JSONValue(data: await http.data(for: query, retry: false))
            guard case .array = data["data"] else { throw MediaError.unexpectedData }
            let page = data["data"].items
            let before = results.count
            for node in page {
                guard let episodeID = node["id"].int, seen.insert(episodeID).inserted else { continue }
                results.append(Self.episode(node, id: episodeID, number: results.count + 1))
            }
            offset += page.count
            if offset >= (data["total"].int ?? offset) || before == results.count { break }
            try Task.checkCancellation()
        } while offset < 5000
        return results
    }
}

public extension Array where Element: Identifiable {
    func unique() -> Self {
        var seen = Set<Element.ID>()
        return filter { seen.insert($0.id).inserted }
    }
}
