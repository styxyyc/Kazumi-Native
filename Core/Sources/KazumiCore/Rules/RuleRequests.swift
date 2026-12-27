import Foundation

/// A narrow transport boundary lets the rule editor and tests run against owned response data.
/// Request validation, parsing, cancellation, and episode matching are shared in both cases.
public protocol RuleTransport: Sendable {
    func load(_ request: URLRequest, for rule: SourceRule) async throws -> Data
}

struct RuleTemplate {
    let variables: [String: JSONValue]

    func string(_ input: String, encoded: Bool = false) throws -> String {
        var result = ""
        var end = input.startIndex
        for match in input.matches(of: /@([A-Za-z_][A-Za-z_0-9]*)/) {
            let key = String(match.1)
            guard let value = variables[key] else { throw MediaError.message("规则缺少模板变量 @\(key)。") }
            result += input[end..<match.range.lowerBound]
            result += encoded ? value.text.queryEncoded : value.text
            end = match.range.upperBound
        }
        result += input[end...]
        guard result.utf8.count <= 65_536 else { throw MediaError.tooLarge }
        return result
    }

    func json(_ raw: JSONValue) throws -> JSONValue {
        switch raw {
        case .string(let value):
            if value.first == "@", let exact = variables[String(value.dropFirst())] { return exact }
            return .string(try string(value))
        case .array(let list): return .array(try list.map(json))
        case .object(let obj):
            var result: [String: JSONValue] = [:]
            for (key, value) in obj { result[try string(key)] = try json(value) }
            return .object(result)
        default: return raw
        }
    }

    func query(_ input: JSONValue) throws -> [String: String] { try json(input).object.mapValues(\.text) }
}

extension SourceRule {
    public func searchRequest(for keyword: String) throws -> URLRequest {
        guard let query = keyword.nonEmpty, query.count < 500 else { throw MediaError.message("请输入有效的搜索词。") }
        if apiSearch { return try apiRequest(searchConfig["request"], variables: ["keyword": .string(query)]) }
        let template = raw["searchURL"].text.replacingOccurrences(of: "@keyword", with: query.queryEncoded)
        let url = try WebAddress.checked(template)
        var request = makeRequest(url)
        if raw["usePost"].flag {
            guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
                throw MediaError.badAddress
            }
            request.httpMethod = "POST"
            request.httpBody = Data((components.percentEncodedQuery ?? "").utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            components.query = nil
            request.url = components.url
        }
        return request
    }

    public func chapterRequest(for source: String) throws -> URLRequest {
        if apiChapter { return try apiRequest(chapterConfig["request"], variables: ["source": .string(source)]) }
        return makeRequest(try resolve(source))
    }

    private func makeRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(userAgent ?? HTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        if let referrer { request.setValue(referrer, forHTTPHeaderField: "Referer") }
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        return request
    }

    private func apiRequest(_ config: JSONValue, variables: [String: JSONValue]) throws -> URLRequest {
        let render = RuleTemplate(variables: variables)
        let templateURL = try render.string(config["url"].text, encoded: true)
        let url = try WebAddress.adding(render.query(config["query"]), to: WebAddress.checked(templateURL))
        var request = makeRequest(url)
        request.httpMethod = config["method"].text.nonEmpty?.uppercased() ?? "GET"
        for (key, value) in try render.query(config["headers"]) {
            try Self.validateHeader(value, name: key)
            request.setValue(value, forHTTPHeaderField: key)
        }
        if request.httpMethod == "POST" {
            switch config["bodyType"].text.lowercased() {
            case "json":
                request.httpBody = try render.json(config["body"]).encoded()
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            case "form":
                let params = try render.query(config["body"])
                let body = params.map { "\($0.key.queryEncoded)=\($0.value.queryEncoded)" }.sorted().joined(
                    separator: "&")
                request.httpBody = Data(body.utf8)
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            default: break
            }
        }
        return request
    }

    public func search(
        _ keyword: String, using transport: any RuleTransport = RuleConnections.shared
    ) async throws -> [RuleHit] {
        try Task.checkCancellation()
        let data = try await transport.load(searchRequest(for: keyword), for: self)
        try Task.checkCancellation()
        return try parseSearch(data)
    }
    public func roads(
        source: String, using transport: any RuleTransport = RuleConnections.shared
    ) async throws -> [SourceRoad] {
        try Task.checkCancellation()
        let data = try await transport.load(chapterRequest(for: source), for: self)
        try Task.checkCancellation()
        let result = try parseRoads(data, source: source)
        guard !result.isEmpty else { throw MediaError.message("该来源没有解析出可用分集。请更换条目或更新规则。") }
        return result
    }
}

/// Each provider gets a short-lived private cookie jar, never shared with accounts or artwork.
public actor RuleConnections: RuleTransport {
    public static let shared = RuleConnections()
    private var clients: [String: (HTTPClient, Date)] = [:]
    public func load(_ request: URLRequest, for rule: SourceRule) async throws -> Data {
        try await client(rule).data(for: request, limit: 6 << 20, bounded: true)
    }
    func client(_ rule: SourceRule) -> HTTPClient {
        let key = rule.id + "|" + rule.version + "|" + rule.base.absoluteString
        let now = Date()
        clients = clients.filter { now.timeIntervalSince($0.value.1) < 900 }
        if let client = clients[key]?.0 {
            clients[key] = (client, now)
            return client
        }
        if clients.count >= 12, let oldest = clients.min(by: { $0.value.1 < $1.value.1 })?.key {
            clients[oldest] = nil
        }
        let new = HTTPClient(temporaryCookies: true)
        clients[key] = (new, now)
        return new
    }
    public func clear() { clients.removeAll() }
}
