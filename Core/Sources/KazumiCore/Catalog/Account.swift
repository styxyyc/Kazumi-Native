import Foundation

public struct BangumiProfile: Codable, Sendable, Equatable {
    public let id: Int
    public let username: String
    public let nickname: String

    init(_ node: JSONValue) throws {
        guard let id = node["id"].int, id > 0, let name = node["username"].text.nonEmpty,
            name.count <= 128, name != ".", name != "..", !name.contains("/"), !name.contains("\\")
        else {
            throw MediaError.unexpectedData
        }
        self.id = id
        username = name
        nickname = node["nickname"].text.nonEmpty ?? name
    }
}

public struct BangumiRating: Equatable, Sendable {
    public var shelf: Shelf
    public var score: Int
    public var isPrivate: Bool

    public init(shelf: Shelf, score: Int = 0, isPrivate: Bool = true) {
        self.shelf = shelf
        self.score = score
        self.isPrivate = isPrivate
    }

    init(_ json: JSONValue, for id: Int) throws {
        guard id > 0, json["subject_id"].int == id, json["subject_type"].int == 2,
            let raw = json["type"].int, let shelf = Shelf(rawValue: raw),
            let score = json["rate"].int, (0...10).contains(score), case .bool(let hidden) = json["private"]
        else { throw MediaError.unexpectedData }
        self.init(shelf: shelf, score: score, isPrivate: hidden)
    }

    func changes(since original: Self?) throws -> JSONValue {
        guard (0...10).contains(score) else { throw MediaError.unexpectedData }
        var fields: [String: JSONValue] = [:]
        if shelf != original?.shelf { fields["type"] = .int(shelf.rawValue) }
        if score != (original?.score ?? 0) { fields["rate"] = .int(score) }
        if isPrivate != original?.isPrivate { fields["private"] = .bool(isPrivate) }
        guard !fields.isEmpty else { throw MediaError.message("收藏没有变化。") }
        return .object(fields)
    }
}

public struct CollectedShow: Identifiable, Sendable {
    public let show: Show
    public let shelf: Shelf
    public var id: Int { show.id }

    init?(_ node: JSONValue) {
        guard let show = Show(json: node["subject"]), show.id == node["subject_id"].int,
            node["subject_type"].int == 2, let raw = node["type"].int, let shelf = Shelf(rawValue: raw)
        else { return nil }
        self.show = show
        self.shelf = shelf
    }
}

public struct CollectionPreview: Sendable {
    public let additions: [CollectedShow]
    public let conflicts: [CollectedShow]
    public let unchanged: Int

    public init(_ rows: [CollectedShow], local: MediaLibrary) {
        var additions: [CollectedShow] = [], conflicts: [CollectedShow] = [], same = 0
        for item in rows.unique() {
            if let shelf = local.entries[item.id]?.shelf {
                if shelf == item.shelf { same += 1 } else { conflicts.append(item) }
            } else {
                additions.append(item)
            }
        }
        self.additions = additions
        self.conflicts = conflicts
        unchanged = same
    }

    public func apply(to library: inout MediaLibrary, replace: Set<Int> = []) {
        for item in additions where library.entries[item.id]?.shelf == nil {
            library.edit(library.entries[item.id]?.show ?? item.show) { $0.shelf = item.shelf }
        }
        for item in conflicts where replace.contains(item.id) {
            library.edit(library.entries[item.id]?.show ?? item.show) { $0.shelf = item.shelf }
        }
    }
}

/// Authenticated operations have a separate no-store session and never share the public catalog cache.
public struct BangumiAccount: Sendable {
    private let api: Bangumi
    private let token: String
    private let fetch: @Sendable (URLRequest) async throws -> Data

    public init(token: String) {
        let http = HTTPClient(privateSession: true)
        api = Bangumi(http: http)
        self.token = token
        fetch = { try await http.data(for: $0, limit: 5 << 20, retry: false) }
    }

    init(token: String, fetch: @escaping @Sendable (URLRequest) async throws -> Data) {
        api = Bangumi.shared
        self.token = token
        self.fetch = fetch
    }

    public func profile() async throws -> BangumiProfile {
        let data = try await fetch(api.request("/v0/me", token: token))
        return try BangumiProfile(JSONValue(data: data))
    }

    private func path(_ profile: BangumiProfile) throws -> String {
        guard let name = profile.username.nonEmpty, name != ".", name != "..", !name.contains("/"),
            !name.contains("\\")
        else {
            throw MediaError.unexpectedData
        }
        return "/v0/users/" + name.queryEncoded + "/collections"
    }

    public func collections(_ profile: BangumiProfile) async throws -> [CollectedShow] {
        let rows: [CollectedShow] = try await pages(try path(profile), filters: ["subject_type": "2"],
                                                   limit: 50, strict: false, decode: CollectedShow.init)
        return rows.unique()
    }

    /// A preview may omit unreadable titles. Synchronization needs a complete
    /// snapshot, including IDs whose public metadata is currently unavailable.
    public func trackedSubjects(_ profile: BangumiProfile) async throws -> [TrackedSubject] {
        try await pages(try path(profile), filters: ["subject_type": "2"], limit: 50, strict: true) {
            try TrackedSubject($0)
        }
    }

    private func pages<Row: Identifiable & Sendable>(
        _ endpoint: String, filters: [String: String], limit: Int, strict: Bool,
        decode: (JSONValue) throws -> Row?
    ) async throws -> [Row] where Row.ID == Int {
        var rows: [Row] = []
        var seen = Set<Int>()
        var total: Int?
        var offset = 0
        while offset < 50_000 {
            try Task.checkCancellation()
            var parameters = filters
            parameters["limit"] = String(limit)
            parameters["offset"] = String(offset)
            let request = try api.request(endpoint, parameters: parameters, token: token)
            let response = try JSONValue(data: await fetch(request))
            try Task.checkCancellation()
            guard case .array(let list) = response["data"], let count = response["total"].int,
                  (0...50_000).contains(count) else {
                throw MediaError.unexpectedData
            }
            if strict, (total != nil && total != count) || offset + list.count > count
                || (response["offset"].int ?? offset) != offset || list.count > limit {
                throw MediaError.message("读取期间线上收藏发生变化，请重新同步。")
            }
            total = count
            for node in list {
                guard let item = try decode(node) else { continue }
                if strict, !seen.insert(item.id).inserted {
                    throw MediaError.message("收到重复收藏，已停止本次同步。")
                }
                rows.append(item)
            }
            offset += list.count
            if offset >= count { return rows }
            guard !list.isEmpty else { throw MediaError.message("收藏未完全读取，请重试。") }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw MediaError.tooLarge
    }

    public func trackedEpisodes(_ id: Int) async throws -> [TrackedEpisode] {
        guard id > 0 else { throw MediaError.unexpectedData }
        let rows: [TrackedEpisode] = try await pages(
            "/v0/users/-/collections/\(id)/episodes", filters: ["episode_type": "0"], limit: 500, strict: true
        ) { try TrackedEpisode($0, subject: id) }
        // Use the same ordinal projection as Bangumi.mainEpisodes. Season
        // two may start at 13, and a special must never shift the numbering.
        let ordered = rows.sorted { $0.sort < $1.sort }
        guard Set(ordered.map(\.sort)).count == ordered.count else {
            throw MediaError.message("普通集排序有重复，已保留本机进度。")
        }
        return ordered
    }

    public func updateEpisodes(
        _ id: Int, profile expected: BangumiProfile, from previous: [TrackedEpisode], watched: Bool
    ) async throws {
        guard id > 0, !previous.isEmpty, previous.count <= 50, Set(previous.map(\.id)).count == previous.count,
              previous.allSatisfy({ $0.id > 0 && $0.state == (watched ? 0 : 2) })
        else { throw MediaError.unexpectedData }
        let current = try await profile()
        guard current.id == expected.id, try await rating(id, profile: current) != nil else {
            throw MediaError.message("账号或线上追番已改变，未提交分集。")
        }
        let online = try await trackedEpisodes(id)
        guard Set(previous).isSubset(of: Set(online)) else {
            throw MediaError.message("其他设备刚刚修改了分集，请重新同步。")
        }
        try Task.checkCancellation()
        var request = try api.request("/v0/users/-/collections/\(id)/episodes",
                                      body: .object(["episode_id": .array(previous.map { .int($0.id) }),
                                                     "type": .int(watched ? 2 : 0)]), token: token)
        request.httpMethod = "PATCH"
        _ = try await fetch(request)
    }

    public func rating(_ id: Int, profile: BangumiProfile) async throws -> BangumiRating? {
        guard id > 0 else { throw MediaError.unexpectedData }
        do {
            let data = try await fetch(api.request(path(profile) + "/\(id)", token: token))
            return try BangumiRating(JSONValue(data: data), for: id)
        } catch MediaError.status(404) { return nil }
    }

    public func update(
        _ id: Int, profile expected: BangumiProfile, from previous: BangumiRating?, to next: BangumiRating
    ) async throws {
        guard id > 0 else { throw MediaError.unexpectedData }
        let payload = try next.changes(since: previous)
        let current = try await profile()
        guard current.id == expected.id, try await rating(id, profile: current) == previous else {
            throw MediaError.message("账号或线上收藏已变化，请重新打开后再编辑。")
        }
        try Task.checkCancellation()
        var request = try api.request("/v0/users/-/collections/\(id)", body: payload, token: token)
        if previous != nil { request.httpMethod = "PATCH" }
        _ = try await fetch(request)
    }
}
