import Foundation
import KazumiCore

/// A race belongs to one playback generation and one catalogue episode.
/// The first search result just opens the player. Only decoded video can win.
@MainActor
final class SourceSelection {
    /// Media URLs often carry rotating tokens. Also remember the logical
    /// road for this episode so the next stall cannot flip straight back.
    struct Route: Hashable {
        let rule: String
        let road: String

        init?(_ binding: RuleBinding?) {
            guard let binding else { return nil }
            rule = binding.ruleID
            road = binding.roadName ?? String(binding.road)
        }
    }

    struct Candidate: Sendable {
        let queue: Playlist
        let preview: MediaPreview
    }

    private enum Event: Sendable {
        case match(Playlist?)
        case measured(Candidate?)
        case rotate
        case deadline
    }

    private let search: PlaybackLookup
    private let resolve: @MainActor (PlayTrack) async throws -> URL
    private let target: MediaPreview.Target
    private var seen: Set<URL>
    private let blocked: Set<Route>

    init(
        search: PlaybackLookup, resolve: @escaping @MainActor (PlayTrack) async throws -> URL,
        target: MediaPreview.Target, excluding: Set<URL>, blocked: Set<Route>
    ) {
        self.search = search
        self.resolve = resolve
        self.target = target
        self.seen = excluding
        self.blocked = blocked
    }

    /// Use exactly the same numbering checks for alternate roads as for a
    /// first match. Never infer an episode by its position in another list.
    private func alternatives(_ seed: Playlist) -> [Playlist] {
        guard let binding = seed.binding, binding.requiresExplicitNumbers == true,
            let rule = seed.tracks[seed.initial].rule
        else { return [] }
        var urls: Set<URL> = [seed.tracks[seed.initial].url]
        var results: [Playlist] = []
        for index in seed.roads.indices where index != binding.road {
            var copy = binding
            copy.road = index
            copy.roadName = nil
            guard let next = try? Playlist.provider(seed.request, rule: rule, match: copy, roads: seed.roads),
                let route = Route(next.binding), !blocked.contains(route),
                urls.insert(next.tracks[next.initial].url).inserted
            else { continue }
            results.append(next)
            if results.count == 5 { break }
        }
        return results
    }

    private func measure(_ queue: Playlist) async -> Candidate? {
        let track = queue.tracks[queue.initial]
        guard !Task.isCancelled, let rule = track.rule, search.permits(rule),
            let route = Route(queue.binding), !blocked.contains(route)
        else { return nil }
        let began = ContinuousClock.now
        guard let url = try? await resolve(track), !Task.isCancelled, search.permits(rule),
            seen.insert(url).inserted,
            let preview = try? await MediaPreview.prepare(
                url: url, userAgent: rule.userAgent, target: target, began: began),
            !Task.isCancelled, search.permits(rule)
        else { return nil }
        if target.previousDuration > 0, !preview.canTakeOver(target) { return nil }
        return Candidate(queue: queue, preview: preview)
    }

    /// Keep at most three lookups or previews in flight. If all three are
    /// stuck, reserve the second half of the budget for untried providers.
    /// A short comparison window after the first frame bounds startup delay.
    func best(seed: Playlist) async throws -> Candidate? {
        let available = search.comparisonRules.filter { $0.id != seed.binding?.ruleID }
        var rules = available.prefix(target.previousDuration > 0 ? 3 : 2)
        var reserve = available.dropFirst(rules.count)
        var spare = alternatives(seed)
        guard !rules.isEmpty || !spare.isEmpty else { return nil }
        var primary: [Playlist] = []
        // A known road should not wait behind slow catalogue requests.
        if !spare.isEmpty { primary.append(spare.removeFirst()) }
        if target.previousDuration == 0 { primary.append(seed) }

        let end = ContinuousClock.now + .seconds(8)
        var attempts = 0
        for round in 0...1 {
            let winner = try await withThrowingTaskGroup(of: Event.self, returning: Candidate?.self) { group in
                group.addTask {
                    try await Task.sleep(until: end, clock: .continuous)
                    return .deadline
                }
                if round == 0 {
                    group.addTask {
                        try await Task.sleep(for: .seconds(4))
                        return .rotate
                    }
                }
                defer { group.cancelAll() }
                var pending = 0
                var best: Candidate?
                while true {
                    try Task.checkCancellation()
                    while pending < (best == nil ? 3 : 2), attempts < 6 {
                        if let queue = primary.popLast() {
                            attempts += 1
                            group.addTask { .measured(await self.measure(queue)) }
                        } else if let rule = rules.popFirst() {
                            group.addTask { .match(try await self.search.attempt(rule)) }
                        } else if !spare.isEmpty {
                            primary.append(spare.removeFirst())
                            continue
                        } else {
                            // Do not disclose the title to yet another provider
                            // when the current batch can sustain playback.
                            let margin = best?.preview.performance.headroom(speed: target.speed)
                            guard !reserve.isEmpty,
                                (pending == 0 && best == nil) || (margin ?? 2) < 1.25
                            else { break }
                            rules = reserve.prefix(3)
                            reserve = reserve.dropFirst(rules.count)
                            continue
                        }
                        pending += 1
                    }
                    guard pending > 0, let event = try await group.next() else { break }
                    switch event {
                    case .match(let result):
                        pending -= 1
                        if let result {
                            primary.append(result)
                            spare.append(contentsOf: alternatives(result))
                        }
                    case .measured(let result):
                        pending -= 1
                        guard let result else { continue }
                        let performance = result.preview.performance
                        if let prior = best {
                            if !performance.preferred(over: prior.preview.performance, speed: target.speed) {
                                continue
                            }
                        } else {
                            let ratio = performance.headroom(speed: target.speed) ?? 1
                            let grace: Duration = ratio >= 1.25 ? .milliseconds(750) : .milliseconds(1800)
                            group.addTask {
                                try await Task.sleep(for: grace)
                                return .deadline
                            }
                        }
                        best = result
                    case .rotate:
                        if best == nil, attempts < 6, !rules.isEmpty || !spare.isEmpty || !reserve.isEmpty {
                            return nil
                        }
                    case .deadline:
                        return best
                    }
                }
                return best
            }
            if let winner { return winner }
            if attempts >= 6 || ContinuousClock.now >= end || (rules.isEmpty && spare.isEmpty && reserve.isEmpty) {
                break
            }
        }
        return nil
    }
}
