import Foundation
import KazumiCore
import Observation

/// One search lives for the life of its navigation page. Returning from a matched
/// show must not resend the search term or clear already received results.
@Observable @MainActor
final class SourceSearch {
    struct Result: Identifiable, Sendable {
        let provider: SourceRule
        var hits: [RuleHit] = []
        var issue: String?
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
    var pending: [SourceRule] { results.compactMap { $0.completed ? nil : $0.provider } }

    func open(_ text: String, providers: [SourceRule], transport: any RuleTransport) {
        guard results.isEmpty else { return }
        search(text, providers: providers, transport: transport)
    }

    func search(_ text: String, providers: [SourceRule], transport: any RuleTransport) {
        guard let keyword = text.nonEmpty, !providers.isEmpty else { return }
        cancel()
        query = keyword
        var seen = Set<String>()
        results = providers.filter { seen.insert($0.id).inserted }.map { Result(provider: $0) }
        run(pending, transport: transport)
    }

    func resume(transport: any RuleTransport) {
        guard !running else { return }
        run(pending, transport: transport)
    }

    func retry(only id: String? = nil, transport: any RuleTransport) {
        guard !running else { return }
        let selected = failed.filter { id == nil || $0.id == id }.map(\.provider)
        guard !selected.isEmpty else { return }
        let reset = Set(selected.map(\.id))
        for index in results.indices where reset.contains(results[index].id) {
            results[index] = Result(provider: results[index].provider)
        }
        run(selected, transport: transport)
    }

    func cancel() {
        generation = UUID()
        operation?.cancel()
        operation = nil
        running = false
    }

    private func run(_ selected: [SourceRule], transport: any RuleTransport) {
        guard !selected.isEmpty else { return }
        let key = UUID()
        generation = key
        let keyword = query
        running = true
        operation = Task { [weak self] in
            await withTaskGroup(of: Result.self) { group in
                var iterator = selected.makeIterator()
                func add(_ provider: SourceRule) {
                    group.addTask {
                        var result = Result(provider: provider)
                        do {
                            result.hits = try await provider.search(keyword, using: transport)
                        } catch { result.issue = readableError(error) }
                        result.completed = true
                        return result
                    }
                }
                for _ in 0..<3 {
                    if let provider = iterator.next() { add(provider) }
                }
                for await next in group {
                    guard !Task.isCancelled, let self, self.generation == key else {
                        group.cancelAll()
                        return
                    }
                    if let index = self.results.firstIndex(where: { $0.id == next.id }) {
                        self.results[index] = next
                    }
                    if let provider = iterator.next() { add(provider) }
                }
            }
            guard let self, self.generation == key else { return }
            self.operation = nil
            self.running = false
        }
    }

    deinit { operation?.cancel() }
}
