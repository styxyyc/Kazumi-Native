import Foundation
import KazumiCore
import Observation

/// Reviewed, opt-in definitions. Reading or installing them requires no requests.
/// The revision is used for attribution only. Visiting it is a separate user action.
struct MacRulePick: Decodable, Identifiable, Sendable {
    let upstream: String
    let revision: String
    let rule: SourceRule
    var id: String { rule.id }
    var origin: URL? {
        URL(string: "https://github.com/\(upstream)/blob/\(revision)/\(rule.name).json")
    }

    static func load(bundle: Bundle = .main) throws -> [Self] {
        guard let url = bundle.url(forResource: "MacRulePicks", withExtension: "json") else {
            throw MediaError.message("找不到随附规则，可切换至当前仓库。")
        }
        return try decode(Data(contentsOf: url))
    }

    static func decode(_ data: Data) throws -> [Self] {
        let entries = try JSONDecoder().decode([Self].self, from: data)
        var names = Set<String>()
        guard !entries.isEmpty, entries.count <= 12 else { throw MediaError.unexpectedData }
        for entry in entries {
            let rule = entry.rule
            guard names.insert(entry.id).inserted,
                ["violetACER/kazumirules", "JHeyzo/KazumiRules"].contains(entry.upstream),
                entry.revision.count == 40, entry.revision.allSatisfy(\.isHexDigit),
                rule.name.utf8.allSatisfy({
                    (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                }),
                rule.canExecute, !rule.deprecated, !rule.raw["antiCrawlerConfig"]["enabled"].flag,
                rule.base.scheme == "https", rule.targets == [rule.base.host() ?? ""],
                rule.raw["searchApiConfig"]["request"]["headers"].object.isEmpty,
                rule.raw["chapterApiConfig"]["request"]["headers"].object.isEmpty,
                rule.userAgent == nil, rule.referrer == nil,
                allowed(try rule.searchRequest(for: MacRuleProbe.keyword), rule: rule),
                allowed(try rule.chapterRequest(for: "1"), rule: rule)
            else { throw MediaError.unexpectedData }
        }
        return entries
    }

    /// A result link is untrusted even when the selectors themselves are bundled.
    static func allowed(_ request: URLRequest, rule: SourceRule) -> Bool {
        guard request.httpMethod == "GET", let url = request.url, url.scheme == "https",
            WebAddress.allowed(url), url.host() == rule.base.host(), url.port == rule.base.port,
            !["m3u8", "m4s", "ts", "mp4", "mkv", "mp3", "flv", "webm"].contains(url.pathExtension.lowercased())
        else { return false }
        return true
    }
}

extension MacRuleSetup {
    /// Only append entries explicitly chosen on this screen. The current store
    /// wins over stale selections, including disabled or locally edited rules.
    @discardableResult
    func installPicks(_ chosen: [MacRulePick], store: RuleStore) throws -> Int {
        if let issue = store.loadError { throw MediaError.message(issue) }
        guard !busy, !catalog.busy else { throw MediaError.message("请等待当前安装结束。") }
        var existing = Set(store.rules.map(\.id))
        let missing = chosen.map(\.rule).filter { existing.insert($0.id).inserted }
        guard !missing.isEmpty else { return 0 }
        try store.install(missing)
        dismiss()
        return missing.count
    }
}

/// The optional check uses a fixed test word, an ephemeral cookie-free session,
/// the current public route and no saved credentials. It never loads media.
private final class MacCheckTransport: RuleTransport {
    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }

    private let session: URLSession
    private let snapshot: NetworkSnapshot

    init() throws {
        snapshot = CatalogRouting.shared.snapshot
        let options = URLSessionConfiguration.ephemeral
        options.httpCookieStorage = nil
        options.httpShouldSetCookies = false
        options.urlCredentialStorage = nil
        options.urlCache = nil
        options.timeoutIntervalForRequest = 9
        options.timeoutIntervalForResource = 14
        try snapshot.route.apply(to: options)
        session = URLSession(configuration: options, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    func load(_ request: URLRequest, for rule: SourceRule) async throws -> Data {
        guard snapshot.epoch == CatalogRouting.shared.snapshot.epoch else { throw CancellationError() }
        guard MacRulePick.allowed(request, rule: rule) else { throw MediaError.badAddress }
        let limit = 3 << 20
        let (stream, response) = try await session.bytes(for: request)
        defer { stream.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
            http.expectedContentLength <= Int64(limit),
            http.mimeType?.hasPrefix("video/") != true, http.mimeType?.hasPrefix("audio/") != true
        else { throw MediaError.unexpectedData }
        var data = Data()
        for try await byte in stream {
            guard data.count < limit else { throw MediaError.tooLarge }
            data.append(byte)
        }
        guard snapshot.epoch == CatalogRouting.shared.snapshot.epoch else { throw CancellationError() }
        return data
    }
}

@MainActor @Observable
final class MacRuleProbe {
    nonisolated static let keyword = "斗罗大陆"
    enum Outcome: String, Equatable, Sendable {
        case checking = "检测中"
        case episodes = "可搜索 · 有分集"
        case noMatch = "无匹配结果"
        case searchOnly = "可搜索 · 未取到分集"
        case unavailable = "未连通或解析失败"
    }

    private(set) var results: [String: Outcome] = [:]
    private(set) var busy = false
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var task: Task<Void, Never>?

    @discardableResult
    func start(_ entries: [MacRulePick], using transport: (any RuleTransport)? = nil) -> Task<Void, Never>? {
        guard !busy, !entries.isEmpty else { return nil }
        let client: any RuleTransport
        do { client = try transport ?? MacCheckTransport() } catch {
            results = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, .unavailable) })
            return nil
        }
        let ticket = UUID()
        generation = ticket
        results = [:]
        busy = true
        let work = Task { [weak self] in
            for offset in stride(from: 0, to: entries.count, by: 2) {
                guard !Task.isCancelled, self?.generation == ticket else { return }
                await withTaskGroup(of: (String, Outcome).self) { checks in
                    for item in entries.dropFirst(offset).prefix(2) {
                        self?.results[item.id] = .checking
                        checks.addTask { (item.id, await Self.check(item.rule, using: client)) }
                    }
                    for await (id, outcome) in checks {
                        guard !Task.isCancelled, self?.generation == ticket else { checks.cancelAll(); return }
                        self?.results[id] = outcome
                    }
                }
            }
            if let self, self.generation == ticket {
                self.busy = false
                self.task = nil
            }
        }
        task = work
        return work
    }

    func stop() {
        generation = UUID()
        task?.cancel()
        task = nil
        busy = false
        results = results.filter { $0.value != .checking }
    }

    nonisolated static func check(_ rule: SourceRule, using transport: any RuleTransport) async -> Outcome {
        do {
            let hits = try await rule.search(keyword, using: transport)
            guard let first = hits.first(where: { $0.title.contains(keyword) }) else { return .noMatch }
            guard let request = try? rule.chapterRequest(for: first.source),
                MacRulePick.allowed(request, rule: rule)
            else { return .searchOnly }
            let roads = try? await rule.roads(source: first.source, using: transport)
            return roads?.contains(where: { $0.episodes.contains { $0.url.scheme == "https" } }) == true
                ? .episodes : .searchOnly
        } catch {
            return .unavailable
        }
    }
}
