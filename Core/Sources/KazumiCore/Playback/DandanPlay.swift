import CryptoKit
import Foundation

/// Application credentials supplied by the owner of an approved integration.
/// Persist these only in the device keychain.
public struct DanmakuAccess: Codable, Sendable {
    private let appID: String
    private let secret: String

    public init(appID: String, secret: String) throws {
        self.appID = appID.trimmed
        self.secret = secret.trimmed
        guard
            [self.appID, self.secret].allSatisfy({ value in
                (1...256).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
            })
        else { throw MediaError.message("请核对弹弹play 的 AppId 和 AppSecret，不能包含空格或换行。") }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(appID: c.decode(String.self, forKey: .appID), secret: c.decode(String.self, forKey: .secret))
    }

    /// Sign the path without query parameters, as required by the v2 client
    /// contract. The URL contains the search query but no credentials.
    func request(_ path: String, query: [String: String], timestamp: Int) throws -> URLRequest {
        guard path.hasPrefix("/api/v2/"), let base = URL(string: "https://api.dandanplay.net" + path),
            base.path == path, base.host == "api.dandanplay.net", base.query == nil, base.fragment == nil
        else {
            throw MediaError.badAddress
        }
        let address = try WebAddress.adding(query, to: base)
        let payload = appID + String(timestamp) + path + secret
        let signature = Data(SHA256.hash(data: Data(payload.utf8))).base64EncodedString()
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(HTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(appID, forHTTPHeaderField: "X-AppId")
        request.setValue(String(timestamp), forHTTPHeaderField: "X-Timestamp")
        request.setValue(signature, forHTTPHeaderField: "X-Signature")
        return request
    }
}

/// An episode ID comes only from the selected server result. Season numbering,
/// specials and trailers make deriving it from the series ID unreliable.
public actor DandanPlay {
    public struct Series: Identifiable, Sendable, Equatable {
        public let id: Int
        public let title: String
        public let format: String
    }
    public struct Search: Sendable, Equatable {
        public let series: [Series]
        public let truncated: Bool
    }
    public struct Episode: Identifiable, Sendable, Equatable {
        public let id: Int
        public let title: String
        public let number: String

        public static func suggested(_ number: Int, in episodes: [Episode]) -> Episode? {
            guard number > 0 else { return nil }
            let matches = episodes.filter { Int($0.number) == number }
            return matches.count == 1 ? matches.first : nil
        }
    }
    private enum Key: Hashable { case query(String), series(Int), comments(Int) }
    private enum Answer { case search(Search), episodes([Episode]), text(Data) }
    private struct Record {
        let result: Answer
        let date = Date()
        let bytes: Int
    }
    private struct Status: Decodable { let success: Bool?; let errorCode: Int? }
    private struct TextResponse: Decodable { let comments: [Comment] }
    private struct Comment: Codable { let m: String; let p: String }

    private var cache: [Key: Record] = [:]
    private let access: DanmakuAccess
    private let fetch: @Sendable (URLRequest, Int) async throws -> Data
    private var revision = UUID()

    public init(access: DanmakuAccess) {
        let http = HTTPClient(privateSession: true)
        self.access = access
        self.fetch = { request, limit in
            try await http.data(for: request, limit: limit, retry: false, bounded: true)
        }
    }

    init(access: DanmakuAccess, fetch: @escaping @Sendable (URLRequest, Int) async throws -> Data) {
        self.access = access
        self.fetch = fetch
    }

    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    /// The debug test host supplies a closed, in-process test transport. It cannot
    /// send these synthetic requests over the network.
    public static func fixture(response: @escaping @Sendable (URLRequest) async throws -> Data) throws -> DandanPlay
    {
        let access = try DanmakuAccess(appID: "fixture", secret: UUID().uuidString)
        return DandanPlay(access: access) { request, _ in try await response(request) }
    }
    #endif

    public func clear() {
        cache.removeAll()
        revision = UUID()
    }

    private func lookup(_ key: Key) -> Answer? {
        guard let entry = cache[key], (0..<7_200).contains(-entry.date.timeIntervalSinceNow) else {
            cache[key] = nil
            return nil
        }
        return entry.result
    }

    private func store(_ key: Key, _ result: Answer, bytes: Int) {
        cache[key] = Record(result: result, bytes: bytes)
        while cache.count > 24 || cache.values.reduce(0, { $0 + $1.bytes }) > 18 << 20 {
            guard let oldest = cache.min(by: { $0.value.date < $1.value.date })?.key else { break }
            cache[oldest] = nil
        }
    }

    private func get(_ path: String, query: [String: String] = [:], limit: Int = 4 << 20) async throws -> Data {
        try Task.checkCancellation()
        let key = revision
        let request = try access.request(
            "/api/v2/" + path, query: query, timestamp: Int(Date().timeIntervalSince1970))
        let data: Data
        do { data = try await fetch(request, limit) } catch MediaError.status(let code)
            where code == 401 || code == 403
        {
            throw MediaError.message("弹弹play 未通过验证，请检查授权、设备时间和应用凭据。")
        }
        try Task.checkCancellation()
        guard key == revision else { throw CancellationError() }
        guard data.count <= limit else { throw MediaError.tooLarge }
        guard let status = try? JSONDecoder().decode(Status.self, from: data) else {
            throw MediaError.unexpectedData
        }
        guard status.success != false, status.errorCode ?? 0 == 0 else {
            // Server messages can contain the request or account. Keep them out of UI/logs.
            throw MediaError.message("弹弹play 未完成请求，请检查应用权限或稍后重试。")
        }
        return data
    }

    public func verify() async throws {
        let data = try await get("bangumi/season/anime")
        let root = try JSONValue(data: data)
        guard case .array = root["seasons"] else { throw MediaError.unexpectedData }
    }

    public func search(_ input: String) async throws -> Search {
        let keyword = input.trimmed
        guard (2...200).contains(keyword.count) else { throw MediaError.message("请输入 2 至 200 个字符的片名。") }
        if case .search(let result) = lookup(.query(keyword)) { return result }
        let data = try await get("search/episodes", query: ["anime": keyword, "v2": "true"])
        let root = try JSONValue(data: data)
        guard case .array(let entries) = root["animes"] else { throw MediaError.unexpectedData }
        var seen = Set<Int>()
        let series: [Series] = entries.prefix(200).compactMap { row in
            guard let id = row["animeId"].int, id > 0, let title = row["animeTitle"].text.nonEmpty,
                seen.insert(id).inserted
            else { return nil }
            return Series(
                id: id, title: String(title.prefix(220)), format: String(row["typeDescription"].text.prefix(90)))
        }
        let result = Search(series: series, truncated: root["hasMore"].flag || entries.count > 200)
        store(.query(keyword), .search(result), bytes: data.count)
        return result
    }

    public func episodes(for id: Int) async throws -> [Episode] {
        guard id > 0 else { throw MediaError.unexpectedData }
        if case .episodes(let result) = lookup(.series(id)) { return result }
        let data = try await get("bangumi/\(id)")
        let root = try JSONValue(data: data)["bangumi"]
        guard case .array(let entries) = root["episodes"], root["animeId"].int.map({ $0 == id }) ?? true else {
            throw MediaError.unexpectedData
        }
        var seen = Set<Int>()
        let result: [Episode] = entries.compactMap { row in
            guard let episode = row["episodeId"].int, episode > 0, seen.insert(episode).inserted else { return nil }
            let number = String(row["episodeNumber"].text.trimmed.prefix(60))
            guard let title = row["episodeTitle"].text.nonEmpty ?? number.nonEmpty else { return nil }
            return Episode(id: episode, title: String(title.prefix(260)), number: number)
        }
        store(.series(id), .episodes(result), bytes: data.count)
        return result
    }

    public func comments(for id: Int) async throws -> Data {
        guard id > 0 else { throw MediaError.unexpectedData }
        if case .text(let data) = lookup(.comments(id)) { return data }
        let data = try await get(
            "comment/\(id)", query: ["withRelated": "true", "chConvert": "0"], limit: 12 << 20)
        guard let response = try? JSONDecoder().decode(TextResponse.self, from: data) else {
            throw MediaError.unexpectedData
        }
        var cleaned: [Comment] = []
        for row in response.comments.prefix(100_000) {
            if cleaned.count.isMultiple(of: 256) { try Task.checkCancellation() }
            let fields = row.p.split(separator: ",", maxSplits: 3, omittingEmptySubsequences: false)
            guard fields.count >= 3, let time = Double(fields[0]), time.isFinite, (0..<10_000_000).contains(time),
                let mode = Int(fields[1]), let color = Int(fields[2]), let message = row.m.nonEmpty
            else { continue }
            // Drop publisher IDs, comment IDs and other metadata before caching or saving.
            cleaned.append(Comment(m: String(message.prefix(140)), p: "\(time),\(mode),\(color)"))
        }
        guard !cleaned.isEmpty else { throw MediaError.message("本集暂时没有可显示的弹幕。") }
        let output = try JSONEncoder().encode(cleaned)
        guard output.count <= 12 << 20 else { throw MediaError.tooLarge }
        store(.comments(id), .text(output), bytes: output.count)
        return output
    }
}
