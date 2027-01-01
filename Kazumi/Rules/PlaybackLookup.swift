import Foundation
import KazumiCore
import Observation

// Cancelling a phase stops its waiter immediately. The bounded task can
// move to the next phase of this same episode without a second request.
extension Task where Failure == Never {
    func valueUntilCancelled() async -> Success? {
        let (stream, completion) = AsyncStream<Success>.makeStream()
        let observer = Task<Void, Never> {
            completion.yield(await self.value)
            completion.finish()
        }
        defer { observer.cancel() }
        var iterator = stream.makeAsyncIterator()
        return await iterator.next()
    }
}

@MainActor @Observable
final class PlaybackLookup {
    struct Suggestion: Identifiable {
        let id = UUID()
        let rule: SourceRule
        let hit: RuleHit
        /// Only the title or original name matches. The episode may still be missing.
        let exactTitle: Bool
    }

    private var request: PlayRequest
    private let saved: RuleBinding?
    private let store: RuleStore
    private let transport: any RuleTransport
    private var remaining: ArraySlice<SourceRule>
    private let positions: [String: Int]
    let preferredRuleID: String?
    private var suggestions: [Suggestion] = []
    // Reuse verified chapter lists if a preview cannot be decoded and the
    // regular player needs to try that provider. Never cache resolved URLs.
    private var matched: [String: Playlist] = [:]
    private struct Pending {
        let rule: SourceRule
        let id = UUID()
        let task: Task<Playlist?, Never>
    }
    @ObservationIgnored private var pendingMatches: [String: Pending] = [:]
    private var epoch = CatalogRouting.shared.snapshot.transportEpoch
    private func synchronizeEpoch() {
        let current = CatalogRouting.shared.snapshot.transportEpoch
        guard current != epoch else { return }
        epoch = current
        cancelPending()
        matched.removeAll()
        suggestions.removeAll()
        failure = nil
        lastFailure = nil
    }

    private var failure: String?
    private(set) var lastFailure: PlaybackFailure?
    let startupBudget: RequestBudget?
    private(set) var currentRule: SourceRule?
    var status: String {
        guard let currentRule else { return "" }
        guard positions.count > 1, let index = positions[currentRule.id] else { return currentRule.name }
        return currentRule.name + " · \(index)/\(positions.count)"
    }
    var hasNext: Bool { !remaining.isEmpty }
    var comparisonRules: [SourceRule] {
        guard store.automaticMatching else { return [] }
        let enabled = store.enabled
        return remaining.filter { enabled.contains($0) }
    }

    /// Only carry verified catalogue rows within this exact playback request.
    /// Do not retain the originating lookup, cookies or resolved stream links.
    func reuseMatches(from other: PlaybackLookup) {
        synchronizeEpoch()
        guard other.epoch == epoch, other !== self, request.show.id == other.request.show.id,
            request.number == other.request.number
        else { return }
        for (id, work) in other.pendingMatches {
            if permits(work.rule) {
                pendingMatches[id] = work
            } else {
                work.task.cancel()
            }
        }
        other.pendingMatches.removeAll()
        for (id, queue) in other.matched {
            guard let rule = queue.tracks[queue.initial].rule, permits(rule) else { continue }
            matched[id] = queue
        }
    }

    // A SwiftUI State initializer may construct and immediately discard a second
    // session for this playlist. Only a started session may claim pending work.
    @ObservationIgnored private var playbackOwner: UUID?

    func claimPending(_ owner: UUID) { playbackOwner = owner }

    func releasePending(_ owner: UUID, cancel: Bool = true) {
        guard playbackOwner == owner else { return }
        playbackOwner = nil
        if cancel { cancelPending() }
    }

    func cancelPending() {
        for job in pendingMatches.values { job.task.cancel() }
        pendingMatches.removeAll()
    }

    func hasPending(_ rule: SourceRule) -> Bool { pendingMatches[rule.id]?.rule == rule }

    func cancelPending(for rule: SourceRule) {
        guard hasPending(rule) else { return }
        pendingMatches.removeValue(forKey: rule.id)?.task.cancel()
    }

    func permits(_ rule: SourceRule) -> Bool {
        store.automaticMatching && store.enabled.contains(rule)
    }

    func selected(_ rule: SourceRule) {
        remaining.removeAll { $0.id == rule.id }
        currentRule = rule
        lastFailure = nil
        failure = nil
    }

    var manualRequest: PlayRequest {
        var result = request
        result.suggestions = suggestions.filter { store.enabled.contains($0.rule) }
        result.explanation = failure
        return result
    }

    private func suggest(_ hits: [RuleHit], exact: [RuleHit], from rule: SourceRule) {
        guard !hits.isEmpty, !suggestions.contains(where: { $0.rule == rule }) else { return }
        let candidates = exact.isEmpty ? hits : exact
        let incoming = candidates.prefix(3).map { Suggestion(rule: rule, hit: $0, exactTitle: !exact.isEmpty) }
        let enabled = store.enabled
        // Rank before truncating. Stable sorting preserves the order within each source.
        let ranked = (suggestions.filter { enabled.contains($0.rule) } + incoming).sorted {
            if $0.exactTitle != $1.exactTitle { return $0.exactTitle }
            return positions[$0.rule.id, default: .max] < positions[$1.rule.id, default: .max]
        }
        suggestions = Array(ranked.prefix(8))
    }

    init(
        request: PlayRequest, binding: RuleBinding?, store: RuleStore, transport: any RuleTransport,
        lastSuccessful: @autoclosure () -> String?, timeout: Duration = .seconds(6)
    ) {
        self.request = request
        startupBudget =
            request.action == .play && request.show.id > 0 && store.automaticMatching
            ? RequestBudget(.seconds(25)) : nil
        self.store = store
        let enabled = store.enabled
        let bound = enabled.first { $0.id == binding?.ruleID }
        saved = bound == nil ? nil : binding
        var priority = bound?.id
        var ordered = [bound].compactMap { $0 }
        if enabled.count > ordered.count, request.action == .play, request.show.id > 0, store.automaticMatching,
            request.show.title.nonEmpty != nil, (1...100_000).contains(request.number)
        {
            let recent = lastSuccessful()
            priority = priority ?? recent
            ordered += AutomaticSourceMatch.ordered(enabled, lastSuccessful: recent)
                .filter { $0.id != bound?.id }
        }
        preferredRuleID = priority
        remaining = ordered[...]
        positions = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element.id, $0.offset + 1) })
        let single = bound != nil && ordered.count == 1
        self.transport =
            single && startupBudget == nil
            ? transport
            : TimedRuleTransport(
                base: transport, timeout: single ? .seconds(25) : timeout, budget: startupBudget)
    }

    /// Start presenting the player as soon as one episode is identified.
    /// This seed isn't a speed measurement. The player compares media at
    /// its actual resume point before committing an automatic selection.
    func next() async throws -> Playlist? {
        defer { if Task.isCancelled { cancelPending() } }
        // Resume shortcuts can lack the detail page's catalog. Look it up locally
        // once before searching, keeping the original request for manual confirmation.
        if hasNext, currentRule == nil, request.action == .play, request.show.id > 0, request.episodes.isEmpty {
            try Task.checkCancellation()
            let cached = await CatalogCache.shared.detail(request.show.id)
            try Task.checkCancellation()
            request.episodes = cached?.episodes ?? []
        }
        let canTransfer = startupBudget != nil && store.automaticMatching && positions.count > 1
        while hasNext {
            synchronizeEpoch()
            let started = epoch
            var pending: [SourceRule] = []
            let match: (SourceRule, Playlist)? = try await withThrowingTaskGroup(
                of: (SourceRule, Playlist?)?.self
            ) { group in
                defer { group.cancelAll() }
                // A single wake-up (nil event) shares the three slots with
                // active lookups. Only consume the next rule when it can start.
                var nextStart: ContinuousClock.Instant? = .now
                while started == CatalogRouting.shared.snapshot.transportEpoch, startupBudget?.remaining != .zero {
                    try Task.checkCancellation()
                    if lastFailure?.blocksAutomaticRetry == true {
                        if pending.isEmpty { break }
                    } else if pending.count < 3, hasNext, let start = nextStart {
                        let delay = ContinuousClock.now.duration(to: start)
                        if delay <= .zero {
                            let rule = remaining.removeFirst()
                            pending.append(rule)
                            currentRule = rule
                            group.addTask { (rule, try await self.attempt(rule, transferring: canTransfer)) }
                            nextStart = .now + .milliseconds(300)
                            continue
                        }
                        let wait = min(delay, startupBudget?.remaining ?? delay)
                        nextStart = nil
                        group.addTask { try await Task.sleep(for: wait); return nil }
                    }
                    guard let event = try await group.next() else { break }
                    guard let (rule, result) = event else {
                        nextStart = .now
                        continue
                    }
                    guard started == CatalogRouting.shared.snapshot.transportEpoch, startupBudget?.remaining != .zero
                    else { break }
                    if let result { return (rule, result) }
                    pending.removeAll { $0.id == rule.id }
                }
                return nil
            }
            try Task.checkCancellation()
            remaining = (pending + remaining)[...]
            if started != CatalogRouting.shared.snapshot.transportEpoch {
                synchronizeEpoch()
                guard startupBudget != nil else { return nil }
                continue
            }
            guard let (rule, result) = match else {
                cancelPending()
                if lastFailure?.blocksAutomaticRetry == true {
                    failure = lastFailure?.localizedDescription
                } else if startupBudget?.remaining == .zero {
                    lastFailure = PlaybackFailure(.matching, NetworkFailure(.connect))
                    failure = lastFailure?.localizedDescription
                }
                return nil
            }
            selected(rule)
            var winner = result
            if winner.binding?.requiresExplicitNumbers != true { cancelPending() }
            if hasNext || !suggestions.isEmpty || winner.binding?.requiresExplicitNumbers == true {
                winner.lookup = self
            }
            return winner
        }
        return nil
    }

    /// The first catalogue result opens the player. Its other two searches
    /// may already be downloading chapters. Stop waiting for them without
    /// restarting those requests in the next phase of the same episode.
    func attempt(_ rule: SourceRule, transferring: Bool = false) async throws -> Playlist? {
        try Task.checkCancellation()
        synchronizeEpoch()
        let started = epoch
        if !transferring && !hasPending(rule) { return try await fetch(rule) }
        if let cached = matched[rule.id], cached.tracks[cached.initial].rule == rule, permits(rule) {
            pendingMatches[rule.id] = nil
            return cached
        }
        let work: Pending
        if let prior = pendingMatches[rule.id], prior.rule == rule {
            work = prior
        } else {
            pendingMatches[rule.id]?.task.cancel()
            work = Pending(rule: rule, task: Task { [weak self] in try? await self?.fetch(rule) })
            pendingMatches[rule.id] = work
        }
        let result: Playlist?
        if transferring {
            result = await work.task.valueUntilCancelled() ?? nil
            try Task.checkCancellation()
        } else {
            result = await withTaskCancellationHandler {
                await work.task.value
            } onCancel: {
                work.task.cancel()
            }
        }
        if pendingMatches[rule.id]?.id == work.id { pendingMatches[rule.id] = nil }
        try Task.checkCancellation()
        guard started == CatalogRouting.shared.snapshot.transportEpoch, let result, store.enabled.contains(rule),
            store.automaticMatching || saved?.ruleID == rule.id
        else {
            return nil
        }
        matched[rule.id] = result
        return result
    }

    private func fetch(_ rule: SourceRule) async throws -> Playlist? {
        let started = epoch
        let binding = saved?.ruleID == rule.id ? saved : nil
        func allowed() -> Bool {
            started == CatalogRouting.shared.snapshot.transportEpoch && (binding != nil || store.automaticMatching)
                && store.enabled.contains(rule)
        }
        guard allowed(), !Task.isCancelled else { return nil }
        if let cached = matched[rule.id], cached.tracks[cached.initial].rule == rule { return cached }
        do {
            let match: RuleBinding
            let roads: [SourceRoad]
            if let binding {
                roads = try await rule.roads(source: binding.source, using: transport)
                match = binding
            } else {
                let hits = try await rule.search(request.show.title, using: transport)
                try Task.checkCancellation()
                guard allowed() else { return nil }
                let titles = AutomaticSourceMatch.titleMatches(for: request.show, in: hits)
                suggest(hits, exact: titles.exact, from: rule)
                guard let hit = titles.unique else {
                    failure = hits.isEmpty ? "没有找到同名作品，可以换个片名再试。" : "片名无法唯一确认，请核对作品和季度。"
                    return nil
                }
                guard let host = try rule.chapterRequest(for: hit.source).url?.host(),
                    rule.targets.contains(host)
                else {
                    failure = "匹配条目的站点与规则不一致，请手动核对。"
                    return nil
                }
                roads = try await rule.roads(source: hit.source, using: transport)
                try Task.checkCancellation()
                guard allowed() else { return nil }
                guard
                    let confirmed = AutomaticSourceMatch.binding(
                        ruleID: rule.id, hit: hit, roads: roads, episode: request.number, catalog: request.episodes)
                else {
                    failure = "无法确认第 \(request.number) 集，请核对分集和线路。"
                    return nil
                }
                match = confirmed
            }
            try Task.checkCancellation()
            guard allowed() else { return nil }
            let queue = try Playlist.provider(request, rule: rule, match: match, roads: roads)
            failure = nil
            matched[rule.id] = queue
            return queue
        } catch {
            try Task.checkCancellation()
            guard allowed() else { return nil }
            let cause = PlaybackFailure(.matching, error: error)
            if lastFailure?.blocksAutomaticRetry != true { lastFailure = cause }
            failure = cause.localizedDescription
        }
        return nil
    }
}

private struct TimedRuleTransport: RuleTransport {
    let base: any RuleTransport
    let timeout: Duration
    let budget: RequestBudget?

    func load(_ request: URLRequest, for rule: SourceRule) async throws -> Data {
        try budget?.check()
        let delay = min(timeout, budget?.remaining ?? timeout)
        let fetch = Task<Result<Data, Error>, Never> {
            do { return .success(try await base.load(request, for: rule)) } catch { return .failure(error) }
        }
        defer { fetch.cancel() }
        return try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                guard let result = await fetch.valueUntilCancelled() else { throw CancellationError() }
                try budget?.check()
                return try result.get()
            }
            group.addTask {
                try await Task.sleep(for: delay)
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let data = try await group.next() else { throw CancellationError() }
            return data
        }
    }
}
