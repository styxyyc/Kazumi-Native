import Foundation
import KazumiCore
import Observation

/// One search lives for the life of its navigation page. Returning from a matched
/// show must not resend the search term or clear already received results.
@Observable @MainActor
final class SourceSearch {
    struct Result: Identifiable, Sendable {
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
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var operation: Task<Void, Never>?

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
        cancel()
        query = keyword
        var seen = Set<String>()
        results = providers.filter { seen.insert($0.id).inserted }.map { Result(provider: $0, keyword: keyword) }
        run(pending, transport: transport)
    }

    /// Keep the alternate title on this page and send it only to the selected source.
    func search(_ text: String, only id: String, transport: any RuleTransport) {
        guard !running, results.count > 1, let keyword = text.nonEmpty,
            let index = results.firstIndex(where: { $0.id == id })
        else { return }
        let current = results[index]
        guard current.completed, current.issue == nil, current.hits.isEmpty, keyword != current.keyword else { return }
        let next = Result(provider: current.provider, keyword: keyword)
        results[index] = next
        run([next], transport: transport)
    }

    func resume(transport: any RuleTransport) {
        guard !running else { return }
        run(pending, transport: transport)
    }

    func retry(only id: String? = nil, transport: any RuleTransport) {
        guard !running else { return }
        var selected: [Result] = []
        for index in results.indices {
            let item = results[index]
            guard item.issue != nil, id == nil || id == item.id else { continue }
            let next = Result(provider: item.provider, keyword: item.keyword)
            results[index] = next
            selected.append(next)
        }
        run(selected, transport: transport)
    }

    func cancel() {
        generation = UUID()
        operation?.cancel()
        operation = nil
        running = false
    }

    private func run(_ selected: [Result], transport: any RuleTransport) {
        guard !selected.isEmpty else { return }
        let key = UUID()
        generation = key
        running = true
        operation = Task { [weak self] in
            await withTaskGroup(of: Result.self) { group in
                var iterator = selected.makeIterator()
                func add(_ item: Result) {
                    group.addTask {
                        var result = item
                        do {
                            result.hits = try await item.provider.search(item.keyword, using: transport)
                        } catch {
                            let failure = NetworkFailure.classify(error)
                            result.failure = failure
                            result.issue = failure.status == 407 ? failure.localizedDescription : readableError(error)
                        }
                        result.completed = true
                        return result
                    }
                }
                for _ in 0..<3 {
                    if let item = iterator.next() { add(item) }
                }
                for await next in group {
                    guard !Task.isCancelled, let self, self.generation == key else {
                        group.cancelAll()
                        return
                    }
                    if let index = self.results.firstIndex(where: { $0.id == next.id }) {
                        self.results[index] = next
                    }
                    if let item = iterator.next() { add(item) }
                }
            }
            guard let self, self.generation == key else { return }
            self.operation = nil
            self.running = false
        }
    }

    deinit { operation?.cancel() }
}
