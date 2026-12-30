import Foundation
import KazumiCore
import Observation

/// The optional check uses a fixed test word, an ephemeral cookie-free session,
/// the current public route and no saved credentials. It never loads media.
private final class BundledCheckTransport: RuleTransport {
    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }

    private let session: URLSession
    private let snapshot: NetworkSnapshot

    init(snapshot: NetworkSnapshot) throws {
        self.snapshot = snapshot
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
        guard BundledRulePick.allowed(request, rule: rule) else { throw MediaError.badAddress }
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
final class BundledRuleProbe {
    nonisolated static let keyword = BundledRulePick.sampleKeyword
    enum Outcome: String, Equatable, Sendable {
        case checking = "检测中"
        case episodes = "示例列表含第 1 集"
        case noMatch = "无匹配结果"
        case checkTitle = "需核对示例片名"
        case searchOnly = "未取到示例分集"
        case chooseEpisode = "需手选示例集号"
        case unavailable = "未连通或解析失败"
    }

    private(set) var results: [String: Outcome] = [:]
    private(set) var busy = false
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var task: Task<Void, Never>?

    @discardableResult
    func start(_ entries: [BundledRulePick], using transport: (any RuleTransport)? = nil) -> Task<Void, Never>? {
        guard !busy, !entries.isEmpty else { return nil }
        let snapshot = CatalogRouting.shared.snapshot
        guard transport != nil || (snapshot.path?.status != .unsatisfied && snapshot.route != .invalid) else {
            reset()
            return nil
        }
        let client: any RuleTransport
        do { client = try transport ?? BundledCheckTransport(snapshot: snapshot) } catch {
            results = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, .unavailable) })
            return nil
        }
        let ticket = UUID()
        generation = ticket
        results = [:]
        busy = true
        let work = Task { [weak self] in
            for offset in stride(from: 0, to: entries.count, by: 2) {
                guard !Task.isCancelled, self?.generation == ticket else { break }
                await withTaskGroup(of: (String, Outcome?).self) { checks in
                    for item in entries.dropFirst(offset).prefix(2) {
                        self?.results[item.id] = .checking
                        checks.addTask { (item.id, await Self.check(item.rule, using: client)) }
                    }
                    for await (id, outcome) in checks {
                        guard let self, self.generation == ticket else { checks.cancelAll(); return }
                        guard !Task.isCancelled, snapshot.epoch == CatalogRouting.shared.snapshot.epoch else {
                            self.reset()
                            return
                        }
                        self.results[id] = outcome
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

    func reset() {
        stop()
        results.removeAll()
    }

    nonisolated static func check(_ rule: SourceRule, using transport: any RuleTransport) async -> Outcome? {
        var failure: Outcome = .unavailable
        do {
            let hits = try await rule.search(keyword, using: transport)
            guard !hits.isEmpty else { return .noMatch }
            guard let hit = AutomaticSourceMatch.uniqueHit(matching: [keyword], in: hits) else { return .checkTitle }
            failure = .searchOnly
            guard let request = try? rule.chapterRequest(for: hit.source),
                BundledRulePick.allowed(request, rule: rule)
            else { return .searchOnly }
            let roads = try await rule.roads(source: hit.source, using: transport)
            guard let match = AutomaticSourceMatch.binding(ruleID: rule.id, hit: hit, roads: roads, episode: 1)
            else { return .chooseEpisode }
            let road = roads[match.road]
            guard let index = road.index(for: 1), road.episodes[index].url.scheme == "https" else {
                return .chooseEpisode
            }
            return .episodes
        } catch {
            return NetworkFailure.classify(error).kind == .cancelled ? nil : failure
        }
    }
}
