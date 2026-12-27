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
        var rows: [CollectedShow] = []
        var offset = 0
        let endpoint = try path(profile)
        while offset < 50_000 {
            try Task.checkCancellation()
            let request = try api.request(
                endpoint,
                parameters: [
                    "subject_type": "2", "limit": "50", "offset": String(offset),
                ], token: token)
            let response = try JSONValue(data: await fetch(request))
            guard case .array(let list) = response["data"], let count = response["total"].int, count >= 0 else {
                throw MediaError.unexpectedData
            }
            rows.append(contentsOf: list.compactMap(CollectedShow.init))
            offset += list.count
            if offset >= count { return rows.unique() }
            guard !list.isEmpty else { throw MediaError.message("收藏未完全读取，请重试。") }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw MediaError.tooLarge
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
