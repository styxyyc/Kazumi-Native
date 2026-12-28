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

    private enum Stage: Int { case matching, resolving, loading, seeking }
    private var stages: [Int: Stage] = [:]

    private func measure(_ queue: Playlist, slot: Int) async -> Candidate? {
        let track = queue.tracks[queue.initial]
        guard !Task.isCancelled, let rule = track.rule, search.permits(rule),
            let route = Route(queue.binding), !blocked.contains(route)
        else { return nil }
        let began = ContinuousClock.now
        guard let url = try? await resolve(track), !Task.isCancelled, search.permits(rule),
            seen.insert(url).inserted
        else { return nil }
        stages[slot] = .loading
        guard
            let preview = try? await MediaPreview.prepare(
                url: url, userAgent: rule.userAgent, target: target, began: began,
                onReady: { self.stages[slot] = .seeking }),
            !Task.isCancelled, search.permits(rule)
        else { return nil }
        if target.recovering, !preview.canTakeOver(target) { return nil }
        return Candidate(queue: queue, preview: preview)
    }

    /// At most three providers in flight and six media previews. When a
    /// cold start takes more than four seconds, keep the furthest-progressed
    /// attempt alive and release only the slots needed by untried sources.
    func best(seed: Playlist) async throws -> Candidate? {
        let available = search.comparisonRules.filter { $0.id != seed.binding?.ruleID }
        var rules = available.prefix(target.recovering ? 3 : 2)
        var reserve = available.dropFirst(rules.count)
        var spare = alternatives(seed)
        guard !rules.isEmpty || !spare.isEmpty else { return nil }
        var primary: [Playlist] = []
        if !spare.isEmpty { primary.append(spare.removeFirst()) }
        if !target.recovering { primary.append(seed) }

        let end = ContinuousClock.now + target.budget
        return try await withThrowingTaskGroup(of: (Int, Event).self) { group in
            group.addTask {
                try await Task.sleep(until: end, clock: .continuous)
                return (0, .deadline)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(4))
                return (0, .rotate)
            }
            var pending: [Int: Task<Event, Never>] = [:]
            defer {
                group.cancelAll()
                for task in pending.values { task.cancel() }
            }
            var serial = 0
            var attempts = 0
            var expand = false
            var comparing = false
            var best: Candidate?
            while true {
                try Task.checkCancellation()
                let capacity = best == nil ? 3 : 2
                while pending.count < capacity, attempts < 6 {
                    let slot = serial + 1
                    let task: Task<Event, Never>
                    if let queue = primary.popLast() {
                        attempts += 1
                        stages[slot] = .resolving
                        task = Task { .measured(await self.measure(queue, slot: slot)) }
                    } else if let rule = rules.popFirst() {
                        stages[slot] = .matching
                        task = Task { .match(try? await self.search.attempt(rule)) }
                    } else if !spare.isEmpty {
                        primary.append(spare.removeFirst())
                        continue
                    } else {
                        // Do not send a title to another provider if the
                        // current batch can already sustain playback.
                        let margin = best?.preview.performance.headroom(speed: target.speed)
                        guard !reserve.isEmpty,
                            expand || (pending.isEmpty && best == nil) || (margin ?? 2) < 1.25
                        else { break }
                        rules = reserve.prefix(3)
                        reserve = reserve.dropFirst(rules.count)
                        expand = false
                        continue
                    }
                    serial = slot
                    pending[slot] = task
                    // One cancellable handle per provider. The group still
                    // joins every worker before the player's generation ends.
                    group.addTask {
                        await withTaskCancellationHandler {
                            (slot, await task.value)
                        } onCancel: {
                            task.cancel()
                        }
                    }
                }
                guard !pending.isEmpty, let (slot, event) = try await group.next() else { break }
                try Task.checkCancellation()
                pending[slot] = nil
                stages[slot] = nil
                switch event {
                case .match(let result):
                    if let result {
                        primary.append(result)
                        spare.append(contentsOf: alternatives(result))
                    }
                case .measured(let result):
                    guard let result else { continue }
                    let performance = result.preview.performance
                    if let prior = best,
                        !performance.preferred(over: prior.preview.performance, speed: target.speed)
                    {
                        continue
                    }
                    best = result
                    // A quick first frame on a stream slower than playback
                    // must not cut off a viable candidate still decoding.
                    let ratio = performance.headroom(speed: target.speed) ?? 1
                    if !comparing, ratio >= 1 {
                        comparing = true
                        let grace: Duration =
                            ratio >= 1.25
                            ? .milliseconds(target.recovering ? 450 : 750) : .milliseconds(1800)
                        group.addTask {
                            try await Task.sleep(for: grace)
                            return (0, .deadline)
                        }
                    }
                case .rotate:
                    let waiting = primary.count + rules.count + spare.count + reserve.count
                    guard !comparing, attempts < 6, waiting > 0 else { continue }
                    expand = true
                    let needed = min(6 - attempts, waiting) - max(0, capacity - pending.count)
                    let count = min(pending.count - 1, max(0, needed))
                    // Prefer a decoded asset over a page still resolving.
                    // Ties keep the earlier attempt with the most time invested.
                    let slowest = pending.keys.sorted {
                        (stages[$0]?.rawValue ?? 0, -$0) < (stages[$1]?.rawValue ?? 0, -$1)
                    }
                    for key in slowest.prefix(count) { pending[key]?.cancel() }
                case .deadline:
                    return best
                }
            }
            return best
        }
    }
}
