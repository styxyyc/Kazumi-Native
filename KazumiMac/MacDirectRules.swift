import Foundation
import KazumiCore
import Observation

typealias MacRulePick = BundledRulePick

extension MacRuleSetup {
    @discardableResult
    func installPicks(_ chosen: [MacRulePick], store: RuleStore) throws -> Int {
        guard !busy, !catalog.busy else { throw MediaError.message("请等待当前安装结束。") }
        let added = try store.installPicks(chosen)
        if added > 0 { dismiss() }
        return added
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
    nonisolated static let keyword = MacRulePick.sampleKeyword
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
