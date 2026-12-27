import Foundation

public struct SceneMatch: Sendable, Identifiable, Equatable {
    public let id: Int
    public let title: String
    public let other: String?
    public let episode: String?
    public let seconds: Double?
    public let score: Double

    init?(_ row: JSONValue) {
        let anime = row["anilist"], titles = anime["title"]
        guard let id = anime["id"].int, id > 0, anime["isAdult"] == .bool(false),
            let title = titles["native"].text.nonEmpty ?? titles["romaji"].text.nonEmpty
                ?? titles["english"].text.nonEmpty,
            title.count <= 180, let score = row["similarity"].number, (0...1).contains(score)
        else { return nil }
        self.id = id
        self.title = title
        self.score = score
        other = [titles["english"], titles["romaji"]].compactMap(\.text.nonEmpty).first {
            $0 != title && $0.count <= 180
        }
        let start = row["episode_start"].int ?? row["episode"].int ?? row["episode"].items.first?.int
        let end = row["episode_end"].int ?? row["episode"].items.last?.int
        if let start, (1...100_000).contains(start) {
            if let end, end > start, end <= 100_000 {
                episode = "第 \(start)–\(end) 集"
            } else {
                episode = "第 \(start) 集"
            }
        } else {
            episode = nil
        }
        seconds = (row["at"].number ?? row["from"].number).flatMap { (0...86400).contains($0) ? $0 : nil }
    }
}

public enum SceneLookup {
    static func request(_ jpeg: Data) throws -> URLRequest {
        guard jpeg.count <= 2 << 20 else { throw MediaError.tooLarge }
        guard jpeg.starts(with: [0xff, 0xd8, 0xff]) else { throw MediaError.unexpectedData }
        let url = try WebAddress.checked("https://api.trace.moe/search?anilistInfo&cutBorders=1")
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 25)
        req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        req.httpMethod = "POST"
        req.httpBody = jpeg
        return req
    }

    static func parse(_ data: Data) throws -> [SceneMatch] {
        let root = try JSONValue(data: data)
        guard root["error"].text.nonEmpty == nil, case .array(let matches) = root["result"] else {
            throw MediaError.message("识别服务未能处理图片，请换一张截图或稍后重试。")
        }
        let filtered = matches.compactMap(SceneMatch.init).sorted { $0.score > $1.score }.unique()
        return Array(filtered.prefix(6))
    }

    public static func search(jpeg: Data) async throws -> [SceneMatch] {
        let client = HTTPClient(privateSession: true)
        do {
            let data = try await client.data(for: request(jpeg), limit: 1 << 20, retry: false, bounded: true)
            return try parse(data)
        } catch MediaError.status(429) {
            throw MediaError.message("在线识别次数已达服务上限，请稍后再试或使用本机识别的片名。")
        } catch MediaError.status(503) {
            throw MediaError.message("在线识别正在排队，请稍后再试。")
        }
    }
}
