import Foundation
import KazumiCore
import Observation

/// One search lives for the life of its navigation page. Returning from a matched
/// show must not resend the search term or clear already received results.
@Observable @MainActor
final class SourceSearch {
    struct Result: Identifiable, Equatable, Sendable {
        let provider: SourceRule
        let keyword: String
        var hits: [RuleHit] = []
        var issue: String?
        var failure: NetworkFailure?
        var completed = false
        var id: String { provider.id }
    }
    private(set) var query = ""
    private(set) var results: [Result] = []
    private(set) var running = false
    @ObservationIgnored private var previousMatches: [String: Result] = [:]
    @ObservationIgnored private var waiting: [(item: Result, transport: any RuleTransport, priority: Bool)] = []
    @ObservationIgnored private var active: [String: Task<Void, Never>] = [:]

    var matches: [Result] { results.filter { !$0.hits.isEmpty } }
    var missing: [Result] { results.filter { $0.completed && $0.hits.isEmpty } }
    var failed: [Result] { results.filter { $0.issue != nil } }
    var pending: [Result] { results.filter { !$0.completed } }

    func offersProxySettings(for route: CatalogRoute) -> Bool {
        results.contains { $0.failure?.offersProxySettings(for: route) == true }
    }

    func open(_ text: String, providers: [SourceRule], transport: any RuleTransport) {
        guard results.isEmpty else { return }
        search(text, providers: providers, transport: transport)
    }

    func search(_ text: String, providers: [SourceRule], transport: any RuleTransport) {
        guard let keyword = text.nonEmpty, !providers.isEmpty else { return }
        var seen = Set<String>()
        let sources = providers.filter { seen.insert($0.id).inserted }
        guard !running || keyword != query || sources != results.map(\.provider) else { return }
        cancel()
        previousMatches.removeAll()
        query = keyword
        results = sources.map { Result(provider: $0, keyword: keyword) }
        run(results, transport: transport)
    }

    func append(_ provider: SourceRule, keyword text: String, transport: any RuleTransport) {
        guard let keyword = text.nonEmpty, results.contains(where: \.completed),
            !results.contains(where: { $0.id == provider.id })
        else { return }
        let item = Result(provider: provider, keyword: keyword)
        results.append(item)
        run([item], transport: transport, priority: true)
    }

    /// The original ID-only action may only fill an empty group in a multi-source search.
    func search(_ text: String, only id: String, transport: any RuleTransport) {
        guard results.count > 1, let index = results.firstIndex(where: { $0.id == id }),
            results[index].hits.isEmpty
        else { return }
        replaceTitle(text, at: index, transport: transport)
    }

    /// Only a confirmed edit of the currently displayed matches may replace them.
    func reviseTitle(_ text: String, for item: Result, transport: any RuleTransport) {
        guard !item.hits.isEmpty, let index = results.firstIndex(of: item) else { return }
        replaceTitle(text, at: index, transport: transport)
    }

    private func replaceTitle(_ text: String, at index: Int, transport: any RuleTransport) {
        let current = results[index]
        guard current.completed, current.issue == nil, let keyword = text.nonEmpty, keyword != current.keyword
        else { return }
        if !current.hits.isEmpty { previousMatches[current.id] = current }
        let next = Result(provider: current.provider, keyword: keyword)
        results[index] = next
        run([next], transport: transport, priority: true)
    }

    func canRestore(_ item: Result) -> Bool {
        item.completed && previousMatches[item.id] != nil && results.contains(item)
    }

    func restore(_ item: Result) {
        guard item.completed, let index = results.firstIndex(of: item),
            let previous = previousMatches.removeValue(forKey: item.id)
        else { return }
        results[index] = previous
    }

    func resume(transport: any RuleTransport) {
        guard !running else { return }
        run(pending, transport: transport)
    }

    func retry(only id: String? = nil, transport: any RuleTransport) {
        guard id != nil || !running else { return }
        var selected: [Result] = []
        for index in results.indices {
            let item = results[index]
            guard item.issue != nil, id == nil || id == item.id else { continue }
            let next = Result(provider: item.provider, keyword: item.keyword)
            results[index] = next
            selected.append(next)
        }
        run(selected, transport: transport, priority: id != nil)
    }

    func cancel() {
        waiting.removeAll()
        for task in active.values { task.cancel() }
        running = false
    }

    private func run(_ selected: [Result], transport: any RuleTransport, priority: Bool = false) {
        guard !selected.isEmpty else { return }
        let firstRegular = priority ? waiting.firstIndex { !$0.priority } : nil
        waiting.insert(contentsOf: selected.map { ($0, transport, priority) }, at: firstRegular ?? waiting.endIndex)
        drain()
    }

    private func drain() {
        // Even a cancelled request owns its slot and source until its transport returns.
        while active.count < 3, let index = waiting.firstIndex(where: { active[$0.item.id] == nil }) {
            let (item, transport, _) = waiting.remove(at: index)
            active[item.id] = Task { [weak self] in
                var result = item
                do {
                    result.hits = try await item.provider.search(item.keyword, using: transport)
                } catch {
                    let failure = NetworkFailure.classify(error)
                    result.failure = failure
                    result.issue = failure.status == 407 ? failure.localizedDescription : readableError(error)
                }
                guard let self else { return }
                self.active[item.id] = nil
                if !Task.isCancelled, let index = self.results.firstIndex(where: { $0.id == item.id }) {
                    result.completed = true
                    self.results[index] = result
                }
                self.drain()
            }
        }
        running = !waiting.isEmpty || active.values.contains { !$0.isCancelled }
    }

    deinit { for task in active.values { task.cancel() } }
}
