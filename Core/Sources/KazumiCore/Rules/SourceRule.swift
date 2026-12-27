import Foundation

public struct RuleHit: Hashable, Identifiable, Sendable {
    public let title: String
    public let source: String
    public var id: String { source }
    public init(title: String, source: String) { self.title = title; self.source = source }
}

public struct SourceEpisode: Codable, Hashable, Identifiable, Sendable {
    public var name: String
    public var url: URL
    private var generatedName: Bool?
    public var id: String { url.absoluteString }
    public init(name: String, url: URL) { self.name = name; self.url = url }
    init(label: String, index: Int, url: URL) {
        let title = String(label.prefix(240)).nonEmpty
        self.init(name: title ?? "第\(index + 1)集", url: url)
        if title == nil { generatedName = true }
    }

    public static func bareNumber(in name: String) -> Int? {
        let label = name.trimmed.folding(options: .widthInsensitive, locale: nil).lowercased()
        let ordinal = label.wholeMatch(of: /(?:第\s*|ep(?:isode)?\.?\s*)?([0-9]+)(?:\s*(?:集|话|話|回))?/)
        return ordinal.flatMap { Int($0.1) }
    }

    /// A generated row number, trailer, range or special isn't proof of an episode.
    var explicitlyNumbered: Bool {
        generatedName != true && Self.bareNumber(in: name) != nil
    }

    public var number: Int? {
        let text = name.trimmed.folding(options: .widthInsensitive, locale: nil).lowercased()
        let prefix = text.replacingOccurrences(
            of: #"^(?:第\s*|ep(?:isode)?\.?\s*)"#, with: "", options: .regularExpression)
        let digits = prefix.prefix(while: { $0.isNumber })
        let rest = prefix.dropFirst(digits.count)
        guard rest.first != ".", rest.first != "．", let number = Int(digits), (0...100_000).contains(number) else {
            return nil
        }
        let trimmed = rest.drop(while: \.isWhitespace)
        if let suffix = trimmed.first {
            guard !"pki年月日×x".contains(suffix) else { return nil }
            if "-–—~至".contains(suffix), trimmed.dropFirst().drop(while: \.isWhitespace).first?.isNumber == true {
                return nil
            }
        }
        return number
    }
}

public struct SourceRoad: Codable, Hashable, Sendable {
    public let name: String
    public let episodes: [SourceEpisode]
    public init(name: String, episodes: [SourceEpisode]) { self.name = name; self.episodes = episodes }

    /// Explicit episode numbers win over array order. Never treat an absent numbered episode as another one.
    public func index(for number: Int) -> Int? {
        EpisodeNumbering(episodes).index(for: number)
    }
}

public struct SourceRule: Codable, Identifiable, Equatable, Sendable {
    public static let currentLevel = 10
    public let raw: JSONValue
    public let name: String
    public let level: Int
    public let version: String
    public let base: URL
    public var id: String { name.lowercased() }
    public var apiSearch: Bool { raw["searchMode"].text.lowercased() == "api" }
    public var apiChapter: Bool { raw["chapterMode"].text.lowercased() == "api" }
    public var mode: String { (apiSearch ? "API" : "XPath") + " → " + (apiChapter ? "API" : "XPath") }
    public var deprecated: Bool { raw["deprecated"].flag }
    public var isExample: Bool { base.host?.lowercased().hasSuffix(".invalid") == true }
    public var canExecute: Bool {
        guard WebAddress.allowed(base), !isExample else { return false }
        let search = apiSearch ? searchConfig["request"]["url"].text : raw["searchURL"].text
        let urls = [search] + (apiChapter ? [chapterConfig["request"]["url"].text] : [])
        return urls.allSatisfy { candidate in
            guard let url = URL(string: candidate), WebAddress.allowed(url) else { return false }
            return url.host?.lowercased().hasSuffix(".invalid") == false
        }
    }
    public var useWebView: Bool { raw["useWebview"] != .bool(false) }
    public var userAgent: String? { raw["userAgent"].text.nonEmpty }
    public var referrer: String? { raw["referer"].text.nonEmpty }
    public var targets: [String] {
        var hosts = Set([base.host() ?? ""])
        for item in [
            raw["searchURL"], raw["searchApiConfig"]["request"]["url"], raw["searchApiConfig"]["sourceTemplate"],
            raw["chapterApiConfig"]["request"]["url"], raw["chapterApiConfig"]["episodePage"]["url"],
        ] {
            if let host = URL(string: item.text)?.host() { hosts.insert(host) }
        }
        return hosts.sorted()
    }
    public var json: String { (try? String(decoding: raw.encoded(pretty: true), as: UTF8.self)) ?? "" }
    public var shareLink: String { "kazumi://" + Data(json.utf8).base64EncodedString() }
    public func encode(to encoder: Encoder) throws { try raw.encode(to: encoder) }
    public init(from decoder: Decoder) throws { try self.init(JSONValue(from: decoder)) }

    public init(_ json: JSONValue) throws {
        guard let name = json["name"].text.nonEmpty, name.count <= 100, !name.contains(where: \.isNewline),
            let base = URL(string: json["baseURL"].text.trimmed), base.host()?.nonEmpty != nil,
            base.user == nil, base.password == nil,
            ["http", "https"].contains(base.scheme?.lowercased())
        else {
            throw MediaError.message("规则需要名称与有效的 baseURL。")
        }
        let api = json["api"] == .null ? 1 : json["api"].int ?? 0
        guard (1...Self.currentLevel).contains(api) else { throw MediaError.message("规则 API 版本不受支持。当前支持 1 至 10。") }
        self.name = name
        self.level = api
        self.version = json["version"].text.nonEmpty ?? "1"
        self.raw = json
        self.base = base
        try validate()
    }

    private func validate() throws {
        for key in ["searchApiConfig", "chapterApiConfig"] {
            for (name, value) in raw[key]["request"]["headers"].object {
                try Self.validateHeader(value.text, name: name)
            }
        }
        for address in [
            raw["searchURL"], raw["referer"], raw["searchApiConfig"]["sourceTemplate"],
            raw["searchApiConfig"]["request"]["url"], raw["chapterApiConfig"]["request"]["url"],
            raw["chapterApiConfig"]["episodePage"]["url"],
        ] {
            if let url = URL(string: address.text), url.user != nil || url.password != nil {
                throw MediaError.message("请移除规则网址中嵌入的账号或密码。")
            }
        }
        for field in ["searchMode", "chapterMode"] {
            if let mode = raw[field].text.nonEmpty, !["xpath", "api"].contains(mode.lowercased()) {
                throw MediaError.message("不支持的规则模式。")
            }
        }
        for field in ["userAgent", "referer"] { try Self.validateHeader(raw[field].text) }
        if apiSearch {
            let cfg = searchConfig
            try validateRequest(cfg["request"])
            for key in ["listPath", "namePath", "sourcePath"] { _ = try JSONPath(cfg[key].text) }
            if let template = cfg["sourceTemplate"].text.nonEmpty, !template.contains("@source") {
                throw MediaError.message("详情模板需要使用 @source。")
            }
        } else {
            guard let searchEndpoint = URL(string: raw["searchURL"].text.trimmed),
                searchEndpoint.host()?.nonEmpty != nil,
                ["http", "https"].contains(searchEndpoint.scheme?.lowercased())
            else {
                throw MediaError.message("请输入有效的搜索网址。")
            }
            for key in ["searchList", "searchName"] { try HTMLDocument.validate(selector(key)) }
            try HTMLDocument.validate(raw["searchResult"].text.nonEmpty ?? ".")
        }
        if apiChapter {
            let cfg = chapterConfig
            try validateRequest(cfg["request"])
            for path in cfg["variables"].object.values { _ = try JSONPath(path.text) }
            switch cfg["format"].text {
            case "delimited":
                _ = try JSONPath(cfg["roadEpisodesPath"].text)
                if let path = cfg["roadNamesPath"].text.nonEmpty { _ = try JSONPath(path) }
                for key in ["roadSeparator", "episodeSeparator", "fieldSeparator"]
                where cfg[key] != .null && cfg[key].text.isEmpty {
                    throw MediaError.message("分隔符不能为空。")
                }
            case "nested", "":
                for key in ["episodesPath", "episodeNamePath"] { _ = try JSONPath(cfg[key].text) }
                for key in ["roadsPath", "roadNamePath", "episodeUrlPath"] {
                    if let path = cfg[key].text.nonEmpty { _ = try JSONPath(path) }
                }
                if cfg["episodeUrlPath"].text.isEmpty && cfg["episodePage"]["url"].text.isEmpty {
                    throw MediaError.message("缺少剧集地址或播放页模板。")
                }
            default: throw MediaError.message("不支持的分集格式。")
            }
        } else {
            for key in ["chapterRoads", "chapterResult"] { try HTMLDocument.validate(selector(key)) }
        }
    }

    private func validateRequest(_ req: JSONValue) throws {
        guard let path = req["url"].text.nonEmpty, let url = URL(string: path), url.host()?.nonEmpty != nil,
            ["http", "https"].contains(url.scheme?.lowercased()),
            ["", "GET", "POST"].contains(req["method"].text.uppercased()),
            ["", "none", "json", "form"].contains(req["bodyType"].text.lowercased())
        else {
            throw MediaError.message("API 规则请求地址、方法或请求体类型无效。")
        }
    }

    static func validateHeader(_ value: String, name: String? = nil) throws {
        if value.utf8.count > 4096 || value.rangeOfCharacter(from: .controlCharacters) != nil {
            throw MediaError.message("请求头含有无效字符。")
        }
        if let name,
            ![
                "accept", "accept-language", "content-type", "referer", "origin", "user-agent", "x-requested-with",
                "cache-control", "connect-protocol-version", "x-bangumi-app",
            ].contains(name.lowercased())
        {
            throw MediaError.message("规则包含不允许的请求头。")
        }
    }

    public static func importing(_ text: String) throws -> [SourceRule] {
        guard text.utf8.count <= 2 << 20 else { throw MediaError.tooLarge }
        let input = text.trimmed
        var entries: [JSONValue] = []
        if input.first == "{" || input.first == "[" {
            do {
                let json = try JSONValue(data: Data(input.utf8))
                entries = input.first == "[" ? json.items : [json]
            } catch { throw MediaError.message("无法读取规则 JSON，请检查括号与引号。") }
        } else {
            let normalized = input.replacingOccurrences(
                of: #"(?i)kazumi:(?://)?"#, with: "kazumi://", options: .regularExpression)
            for segment in normalized.components(separatedBy: "kazumi://").dropFirst() {
                let payload = segment.trimmed.removingPercentEncoding ?? ""
                var base64 = String(
                    payload.prefix {
                        $0.isASCII && ($0.isLetter || $0.isNumber || "+/_=-".contains($0) || $0.isWhitespace)
                    }
                )
                .filter { !$0.isWhitespace }.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
                    of: "_", with: "/")
                while base64.count % 4 != 0 { base64.append("=") }
                guard let data = Data(base64Encoded: base64) else { throw MediaError.message("规则分享链接不完整。") }
                entries.append(try JSONValue(data: data))
            }
        }
        guard !entries.isEmpty, entries.count <= 200 else {
            throw MediaError.message("请选择包含 1 至 200 条规则的 JSON 文件或 kazumi:// 链接。")
        }
        var result: [SourceRule] = []
        for entry in entries {
            let rule = try SourceRule(entry)
            if let found = result.first(where: { $0.id == rule.id }) {
                guard found == rule else {
                    throw MediaError.message("输入中包含多个不同版本的“\(rule.name)”，请分别导入。")
                }
            } else {
                result.append(rule)
            }
        }
        return result
    }
}

public struct CatalogRule: Identifiable, Codable, Hashable, Sendable {
    public var id: String { name.lowercased() }
    public let name: String
    public let version: String
    public let lastUpdate: Int?
    public let antiCrawlerEnabled: Bool?
    public func newer(than local: String) -> Bool {
        version.compare(local, options: .numeric) == .orderedDescending
    }

    var validEntry: Bool {
        guard name == name.trimmed, !name.isEmpty, name != ".", !name.contains(".."), name.count <= 100,
            !name.contains(where: { "/\\%?#".contains($0) }), !version.trimmed.isEmpty,
            version.count <= 80
        else { return false }
        return ![name, version].contains {
            $0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        }
    }
}

public struct RuleCatalogIndex: Sendable {
    public let rules: [CatalogRule]
    public let invalidCount: Int

    /// Drop only malformed records and ambiguous names. The rest of the catalog remains usable.
    public init(data: Data) throws {
        struct Row: Decodable {
            let value: CatalogRule?
            init(from decoder: any Decoder) throws {
                value = try? CatalogRule(from: decoder)
            }
        }
        let rows = try JSONDecoder().decode([Row].self, from: data)
        var valid = [CatalogRule]()
        var versions = [String: String]()
        var conflicts = Set<String>()
        var invalid = 0
        var counts = [String: Int]()
        for row in rows {
            guard let item = row.value, item.validEntry else { invalid += 1; continue }
            counts[item.id, default: 0] += 1
            if let version = versions[item.id] {
                if version != item.version { conflicts.insert(item.id) }
                continue
            }
            versions[item.id] = item.version
            valid.append(item)
        }
        rules = valid.filter { !conflicts.contains($0.id) }
        invalidCount = conflicts.reduce(invalid) { $0 + (counts[$1] ?? 0) }
    }
}

public struct RuleRepository: Sendable {
    public static let official = "https://raw.githubusercontent.com/Predidit/KazumiRules/main/"
    public let base: URL
    public init(_ address: String = Self.official) throws {
        let url = try WebAddress.checked(address.nonEmpty ?? Self.official)
        guard url.query == nil, url.fragment == nil else { throw MediaError.badAddress }
        self.base = url
    }
    private func fetch(_ name: String) async throws -> Data {
        var request = URLRequest(url: base.appendingPathComponent(name))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return try await HTTPClient.shared.data(for: request, limit: 1 << 20, bounded: true)
    }
    public func index() async throws -> [CatalogRule] {
        try await catalog().rules
    }
    public func catalog() async throws -> RuleCatalogIndex {
        try await RuleCatalogIndex(data: fetch("index.json"))
    }
    public func download(_ item: CatalogRule) async throws -> SourceRule {
        guard item.validEntry else { throw MediaError.badAddress }
        let rule = try SourceRule(JSONValue(data: await fetch(item.name + ".json")))
        guard rule.id == item.id && rule.version == item.version else {
            throw MediaError.message("规则名称或版本与索引不符，请刷新仓库后重试。")
        }
        return rule
    }
}

extension SourceRule {
    var searchConfig: JSONValue {
        .object(
            ["listPath": .string("$.data[*]"), "namePath": .string("$.name"), "sourcePath": .string("$.url")]
                .merging(raw["searchApiConfig"].object) { _, new in new })
    }
    var chapterConfig: JSONValue {
        .object(
            [
                "roadsPath": .string("$.data.roads[*]"), "roadNamePath": .string("$.name"),
                "episodesPath": .string("$.episodes[*]"), "episodeNamePath": .string("$.name"),
                "episodeUrlPath": .string("$.url"),
            ]
            .merging(raw["chapterApiConfig"].object) { _, new in new })
    }

    func selector(_ key: String) -> String {
        let path = raw[key].text.trimmed
        if key == "chapterRoads", path == "//" { return "/*" }
        if key == "searchResult", path.isEmpty { return "." }
        // Legacy selector dialect allowed [@class*='value'].
        return path.replacingOccurrences(
            of: #"\[@([\w-]+)\s*\*=\s*('[^']*'|"[^"]*")\]"#,
            with: "[contains(@$1,$2)]", options: .regularExpression)
    }

    func resolve(_ value: String) throws -> URL {
        guard !value.trimmed.isEmpty, value.utf8.count < 16_384 else { throw MediaError.badAddress }
        if var c = URLComponents(string: value), c.scheme == "http", c.host == base.host(), c.port == base.port,
            base.scheme == "https"
        {
            c.scheme = "https"
            return try WebAddress.checked(c.string ?? "")
        }
        return try WebAddress.checked(value, relativeTo: base)
    }
}
