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

    /// Do not repeat an 18 second web resolution if that same page already
    /// timed out during the race. A decoded runner-up can remain paused.
    private(set) var resolvedSeed = false
    private(set) var relaySeedURL: URL?
    private(set) var runnerUp: Candidate?
    private(set) var interruptedSeek: Playlist?
    private(set) var attempted: Set<Route> = []
    private let search: PlaybackLookup
    private let resolve: @MainActor (PlayTrack) async throws -> URL
    private let target: MediaPreview.Target
    private let work: PlaybackSourceWork
    private let excluded: Set<URL>
    private var seen = Set<URL>()
    private var deferredWarm: Playlist?
    private let blocked: Set<Route>
    private let clock: PlaybackClock

    init(
        search: PlaybackLookup, resolve: @escaping @MainActor (PlayTrack) async throws -> URL,
        target: MediaPreview.Target, excluding: Set<URL>, blocked: Set<Route>,
        clock: PlaybackClock = .init(), work: PlaybackSourceWork = .init()
    ) {
        self.search = search
        self.resolve = resolve
        self.target = target
        self.excluded = excluding
        self.work = work
        self.blocked = blocked
        self.clock = clock
    }

    private(set) var failure: PlaybackFailure?

    private func record(_ error: Error, at stage: PlaybackStage) {
        let issue = PlaybackFailure(stage, error: error)
        guard !Task.isCancelled, issue.reason.kind != .cancelled, failure?.blocksAutomaticRetry != true else {
            return
        }
        failure = issue
    }

    /// A temporary address can expire while its episode page is still valid.
    /// Only re-open that exact page, spending at most five seconds of the fault.
    func refresh(_ seed: Playlist) async -> Candidate? {
        guard target.recovering else { return nil }
        let until = clock.now + .seconds(5)
        return await withTaskGroup(of: Candidate?.self) { group in
            defer { group.cancelAll() }
            group.addTask { await self.measure(seed, slot: -1, seed: seed.id, transferable: false) }
            group.addTask { [clock] in
                try? await clock.sleep(until: until)
                return nil
            }
            return await group.next() ?? nil
        }
    }

    var currentStage: PlaybackStage {
        switch stages.values.max(by: { $0.rawValue < $1.rawValue }) {
        case .matching: .matching
        case .loading: .preparing
        case .seeking: .firstFrame
        default: .page
        }
    }

    /// Use exactly the same numbering checks for alternate roads as for a
    /// first match. Never infer an episode by its position in another list.
    static func alternative(_ seed: Playlist, on index: Int) -> Playlist? {
        guard var binding = seed.binding, binding.requiresExplicitNumbers == true, binding.road != index,
            let rule = seed.tracks[seed.initial].rule
        else { return nil }
        binding.road = index
        binding.roadName = nil
        return try? Playlist.provider(seed.request, rule: rule, match: binding, roads: seed.roads)
    }

    static func alternatives(_ seed: Playlist, blocked: Set<Route> = []) -> [Playlist] {
        guard seed.binding?.requiresExplicitNumbers == true else { return [] }
        var urls: Set<URL> = [seed.tracks[seed.initial].url]
        var results: [Playlist] = []
        for index in seed.roads.indices {
            guard let next = alternative(seed, on: index),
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
    private var decoders: [Int: PlaybackStandby.Work] = [:]
    private var reserved: Int?
    private var finishing: PlaybackStandby.Work?

    isolated deinit { finishing?.cancel() }

    func takeFinishing() -> PlaybackStandby.Work? {
        defer { finishing = nil }
        return finishing
    }

    private func measure(_ queue: Playlist, slot: Int, seed: UUID, transferable: Bool) async -> Candidate? {
        let track = queue.tracks[queue.initial]
        guard !Task.isCancelled, let rule = track.rule, search.permits(rule),
            let route = Route(queue.binding), !blocked.contains(route)
        else { return nil }
        if work.isDecoding(track) { deferredWarm = queue; return nil }
        attempted.insert(route)
        let began = ContinuousClock.now
        let url: URL
        do { url = try await work.resolve(track, using: resolve) } catch {
            if work.valid { record(error, at: .page) }
            return nil
        }
        guard work.valid, !Task.isCancelled, search.permits(rule), !excluded.contains(url), !seen.contains(url)
        else { return nil }
        // A relay may only be opened for the selected item. Do not send a
        // speculative direct request when the site requires scoped headers.
        if rule.referrer != nil && HLSGrant.hasPlaylistExtension(url) {
            if queue.id == seed && !target.recovering {
                relaySeedURL = url
                resolvedSeed = true
            }
            return nil
        }
        guard work.claim(track) else { deferredWarm = queue; return nil }
        seen.insert(url)
        if queue.id == seed { resolvedSeed = true }
        stages[slot] = .loading
        let decode: @MainActor () async -> Candidate? = { [weak self, target, search, work] in
            defer { work.release(track) }
            let preview: MediaPreview
            do {
                preview = try await work.decoders.perform({ @MainActor [weak self] in
                    try await MediaPreview.prepare(
                        url: url, userAgent: rule.userAgent, target: target, began: began,
                        onReady: { [weak self] in
                            self?.stages[slot] = .seeking
                            if target.recovering { self?.interruptedSeek = queue }
                        })
                })
            } catch {
                if work.valid { self?.record(error, at: .firstFrame) }
                return nil
            }
            guard work.valid, !Task.isCancelled, search.permits(rule) else { return nil }
            if self?.interruptedSeek?.id == queue.id { self?.interruptedSeek = nil }
            if target.recovering, !preview.canTakeOver(target) { return nil }
            return Candidate(queue: queue, preview: preview)
        }
        guard transferable else { return await decode() }
        let decoder = Task { await decode() }
        decoders[slot] = decoder
        defer {
            decoders[slot] = nil
            if reserved != slot { decoder.cancel() }
        }
        return await decoder.valueUntilCancelled() ?? nil
    }

    /// Start with the measured spare, including an in-flight prefetch. If
    /// it cannot seek promptly, race it against a fresh lookup without
    /// spending a whole second timeout on a stale URL.
    func recover(
        seed: Playlist, warm: PlaybackStandby.Work?, busy: Bool, avoiding: Set<Route>, retry: Playlist?
    ) async -> Candidate? {
        guard let warm else { return try? await best(seed: seed, avoiding: avoiding, retry: retry) }
        let clock = self.clock
        let cutoff = clock.now + target.budget
        let winner = await withTaskGroup(of: Candidate?.self, returning: Candidate?.self) { group in
            defer { group.cancelAll() }
            group.addTask { await self.align(warm, seed: seed, pending: busy) }
            group.addTask {
                do {
                    try await clock.sleep(for: .milliseconds(700))
                    // An unfinished warm-up can still own two slots.
                    return try await self.best(
                        seed: seed, avoiding: avoiding, slots: busy ? 1 : 2, retry: retry)
                } catch { return nil }
            }
            for await result in group {
                if let result { return result }
            }
            return nil
        }
        guard winner == nil, !Task.isCancelled, failure?.blocksAutomaticRetry != true, clock.now < cutoff,
            let queue = eligibleRetry(deferredWarm, for: seed)
        else { return winner }
        // The busy decoder finally failed. Only this deferred page can reopen,
        // with the remaining time of the original recovery attempt.
        return await withTaskGroup(of: Candidate?.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                await self.measure(queue, slot: 0, seed: seed.id, transferable: false)
            }
            group.addTask {
                try? await clock.sleep(until: cutoff)
                return nil
            }
            return await group.next() ?? nil
        }
    }

    private func align(_ warm: PlaybackStandby.Work, seed: Playlist, pending: Bool) async -> Candidate? {
        let candidate = await withTaskCancellationHandler {
            await warm.value
        } onCancel: {
            warm.cancel()
        }
        guard !Task.isCancelled, work.valid, let candidate,
            candidate.queue.show.id == seed.show.id,
            candidate.queue.tracks[candidate.queue.initial].number == seed.tracks[seed.initial].number,
            let route = Route(candidate.queue.binding), !blocked.contains(route),
            !excluded.contains(candidate.preview.url)
        else { return nil }
        let track = candidate.queue.tracks[candidate.queue.initial]
        guard let rule = track.rule, search.permits(rule) else { return nil }
        let claimed = pending && work.claim(track)
        defer { if claimed { work.release(track) } }
        let preview: MediaPreview
        do { preview = try await candidate.preview.aligned(to: target) } catch {
            if work.valid { record(error, at: .firstFrame) }
            return nil
        }
        guard work.valid, !Task.isCancelled, search.permits(rule) else { return nil }
        return Candidate(queue: candidate.queue, preview: preview)
    }

    /// Reopening a verified standby must not fall back to the first road
    /// of that provider. It may be a different cut or a non-video page.
    private func eligibleRetry(_ queue: Playlist?, for seed: Playlist) -> Playlist? {
        guard target.recovering, let queue, queue.show.id == seed.show.id,
            queue.binding?.requiresExplicitNumbers == true,
            queue.request.number == seed.request.number,
            queue.tracks[queue.initial].number == seed.tracks[seed.initial].number,
            let rule = queue.tracks[queue.initial].rule, search.permits(rule),
            let route = Route(queue.binding), route.rule == rule.id,
            route != Route(seed.binding), !blocked.contains(route)
        else { return nil }
        return queue
    }

    /// At most three providers in flight and six media previews. When a
    /// cold start takes more than four seconds, keep the furthest-progressed
    /// attempt alive and release only the slots needed by untried sources.
    func best(
        seed: Playlist, keepRunnerUp: Bool = false, prefetch: Bool = false,
        avoiding: Set<Route> = [], slots: Int = 3, retry: Playlist? = nil
    ) async throws -> Candidate? {
        defer {
            // Only the next standby pass may inherit unfinished catalogue work.
            if Task.isCancelled || !keepRunnerUp || runnerUp != nil || finishing != nil { search.cancelPending() }
        }
        let capacity = min(prefetch ? 2 : 3, max(1, slots))
        let limit = prefetch ? 3 : 6
        let proven = eligibleRetry(retry, for: seed)
        let others = search.comparisonRules.filter {
            $0.id != seed.binding?.ruleID && $0.id != proven?.binding?.ruleID
        }
        // One provider with six roads must not occupy the entire first wave.
        // For standby, try unused sites before retrying a page that just failed.
        let tried = Set(avoiding.map(\.rule))
        let unused = others.filter { !tried.contains($0.id) }
        let ordered =
            unused.filter { search.hasPending($0) } + unused.filter { !search.hasPending($0) }
            + others.filter { tried.contains($0.id) }
        let available = ordered.prefix(prefetch ? 3 : ordered.count)
        var primary = target.recovering ? [proven].compactMap { $0 } : [seed]
        var rules = available.prefix(capacity - primary.count)
        var reserve = available.dropFirst(rules.count)
        var spare = Self.alternatives(seed, blocked: blocked).filter { Route($0.binding) != Route(proven?.binding) }
        guard proven != nil || !rules.isEmpty || !spare.isEmpty else { return nil }
        #if os(macOS)
        // Desktop tries another road before opening more providers.
        if !spare.isEmpty { primary.insert(spare.removeFirst(), at: 0) }
        #endif

        let clock = self.clock
        let start = clock.now
        let end = start + (prefetch ? min(target.budget, .seconds(8)) : target.budget)
        let cutoff = start + target.budget
        return try await withThrowingTaskGroup(of: (Int, Event).self) { group in
            group.addTask {
                try await clock.sleep(until: end)
                return (0, .deadline)
            }
            group.addTask {
                try await clock.sleep(for: .seconds(4))
                return (0, .rotate)
            }
            var pending: [Int: Task<Event, Never>] = [:]
            var providers: [Int: SourceRule] = [:]
            defer {
                group.cancelAll()
                for task in pending.values { task.cancel() }
            }
            var serial = 0
            var attempts = 0
            var matching = 0
            var expand = false
            var comparing = false
            var finishingMedia = false
            var best: Candidate?
            while true {
                try Task.checkCancellation()
                if failure?.blocksAutomaticRetry == true { return best }
                let free = best == nil ? capacity : max(1, capacity - 1)
                // Reserve the right to measure a pending chapter lookup.
                // A long list of failing roads can otherwise spend its entire
                // budget before the first other provider has replied.
                while pending.count < free, attempts + matching < limit, !(prefetch && comparing), !finishingMedia {
                    let slot = serial + 1
                    let task: Task<Event, Never>
                    if let queue = primary.popLast() {
                        attempts += 1
                        providers[slot] = queue.tracks[queue.initial].rule
                        stages[slot] = .resolving
                        task = Task {
                            .measured(
                                await self.measure(queue, slot: slot, seed: seed.id, transferable: keepRunnerUp))
                        }
                    } else if let rule = rules.popFirst() {
                        matching += 1
                        stages[slot] = .matching
                        providers[slot] = rule
                        task = Task {
                            .match(try? await self.search.attempt(rule, transferring: keepRunnerUp))
                        }
                    } else if !spare.isEmpty && !comparing && (!expand || reserve.isEmpty) {
                        primary.append(spare.removeFirst())
                        continue
                    } else {
                        // Do not send a title to another provider if the
                        // current batch can already sustain playback.
                        let margin = best?.preview.performance.headroom(speed: target.speed)
                        guard !reserve.isEmpty,
                            expand || (pending.isEmpty && best == nil) || (margin ?? 2) < 1.25
                        else { break }
                        rules = reserve.prefix(capacity)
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
                providers[slot] = nil
                switch event {
                case .match(let result):
                    matching -= 1
                    if result == nil, let reason = search.lastFailure { record(reason, at: .matching) }
                    if let result {
                        primary.append(result)
                        spare.append(contentsOf: Self.alternatives(result, blocked: blocked))
                    }
                case .measured(let result):
                    guard let result else { continue }
                    let performance = result.preview.performance
                    if let prior = best {
                        let wins = performance.preferred(over: prior.preview.performance, speed: target.speed)
                        let alternate = wins ? prior : result
                        if keepRunnerUp, !target.recovering,
                            (alternate.preview.performance.headroom(speed: target.speed) ?? 1.05) >= 1.05,
                            runnerUp.map({
                                alternate.preview.performance.preferred(
                                    over: $0.preview.performance, speed: target.speed)
                            }) ?? true
                        {
                            runnerUp = alternate
                        }
                        if !wins { continue }
                    }
                    best = result
                    if prefetch {
                        // Compare another already-running decoder without
                        // opening a new page just to find a marginal gain.
                        if pending.isEmpty { return result }
                        if !comparing {
                            comparing = true
                            group.addTask {
                                try await clock.sleep(for: .milliseconds(240))
                                return (0, .deadline)
                            }
                        }
                        continue
                    }
                    // A quick first frame on a stream slower than playback
                    // must not cut off a viable candidate still decoding.
                    let ratio = performance.headroom(speed: target.speed) ?? 1
                    if !comparing, ratio >= 1 {
                        comparing = true
                        #if os(macOS)
                        let grace: Duration =
                            ratio >= 1.25
                            ? .milliseconds(target.recovering ? 450 : 750) : .milliseconds(1800)
                        #else
                        let grace: Duration =
                            ratio >= 1.25
                            ? .milliseconds(target.recovering ? 120 : 550)
                            : .milliseconds(target.recovering ? 350 : 1400)
                        #endif
                        group.addTask {
                            try await clock.sleep(for: grace)
                            return (0, .deadline)
                        }
                    }
                case .rotate:
                    let waiting = primary.count + rules.count + spare.count + reserve.count
                    guard !comparing, attempts < limit, waiting > 0 else { continue }
                    expand = true
                    let needed = min(limit - attempts, waiting) - max(0, free - pending.count)
                    let count = min(max(0, pending.count - 1), max(0, needed))
                    // Prefer a decoded asset over a page still resolving.
                    // Ties keep the earlier attempt with the most time invested.
                    let slowest = pending.keys.sorted {
                        (stages[$0]?.rawValue ?? 0, -$0) < (stages[$1]?.rawValue ?? 0, -$1)
                    }
                    // A late catalogue response can move a known working
                    // site behind the first match. Give one of its roads the
                    // original budget, never a score bonus or extra time.
                    let preferred =
                        target.recovering
                        ? nil
                        : search.preferredRuleID.flatMap { id in
                            slowest.last { providers[$0]?.id == id }
                        }
                    for key in slowest.dropLast().filter({ $0 != preferred }).prefix(count) {
                        if stages[key] == .matching, let rule = providers[key] { search.cancelPending(for: rule) }
                        pending[key]?.cancel()
                    }
                case .deadline:
                    // A late chapter can leave only a fraction of the
                    // preparation window for the actual media. Let one
                    // active decoder finish within the normal seek budget.
                    // No more pages, matches or extra decoders may start.
                    if prefetch, !finishingMedia, best == nil, clock.now < cutoff,
                        let key = pending.keys.filter({
                            pending[$0]?.isCancelled == false && (stages[$0] == .loading || stages[$0] == .seeking)
                        }).max(by: {
                            (stages[$0]?.rawValue ?? 0, -$0) < (stages[$1]?.rawValue ?? 0, -$1)
                        })
                    {
                        finishingMedia = true
                        for (id, work) in pending where id != key { work.cancel() }
                        group.addTask {
                            try await clock.sleep(until: cutoff)
                            return (0, .deadline)
                        }
                        continue
                    }
                    if best == nil && failure == nil {
                        record(URLError(.timedOut), at: currentStage)
                    }
                    // Keep at most one decoder that has already obtained the
                    // video. Do not extend the winner's wait or restart a
                    // web view in the background for this same address.
                    if keepRunnerUp, best != nil, runnerUp == nil,
                        let key = decoders.keys.filter({ pending[$0]?.isCancelled == false }).max(by: {
                            (stages[$0]?.rawValue ?? 0, -$0) < (stages[$1]?.rawValue ?? 0, -$1)
                        })
                    {
                        reserved = key
                        finishing = decoders[key]
                    }
                    return best
                }
            }
            return best
        }
    }
}
