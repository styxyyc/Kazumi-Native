import Foundation
import KazumiCore

struct PlaybackPlan {
    let seed: Playlist
    let lookup: PlaybackLookup
    let target: MediaPreview.Target
    let race: SourceSelection
    let token: PlaybackToken
    let epoch: NetworkEpoch
}

/// Snapshot of the visible episode. Rebuild after suspension, especially after a seek or switch.
@MainActor struct PlaybackSourceTransition {
    let queue: Playlist
    let index: Int
    let rules: RuleStore?
    let automatic: Bool
    let route: CatalogRoute
    let relay: Bool
    let url: URL?

    private var track: PlayTrack { queue.tracks[index] }

    private var eligible: Bool {
        guard relay || route == .system, automatic, !queue.isTest,
            queue.show.id > 0, !queue.request.download, let rules, rules.automaticMatching,
            let rule = track.rule, !track.url.isFileURL, rules.enabled.contains(rule)
        else { return false }
        return true
    }

    var canSelect: Bool {
        !relay && eligible && (queue.roads.count > 1 || (rules?.enabled.count ?? 0) > 1)
    }

    var canRefresh: Bool {
        eligible && track.rule?.useWebView == true && !PageResolver.direct(track.url)
            && url != nil && url != track.url
    }

    func allows(recovering: Bool) -> Bool {
        PlaybackEligibility.allows(rules, recovering: recovering) && (canSelect || (recovering && canRefresh))
    }

    func seed(recovering: Bool, transport: any RuleTransport) -> (playlist: Playlist, lookup: PlaybackLookup)? {
        guard !relay, allows(recovering: recovering), let rules else { return nil }
        // The original lookup must never leak across an episode change.
        let original = track.number == queue.request.number
        let request = original ? queue.request
            : PlayRequest(queue.show, number: track.number, episodes: queue.request.episodes)
        let seed = Playlist(
            request: request, tracks: queue.tracks, initial: index, binding: queue.binding, roads: queue.roads)
        let lookup = (original ? queue.lookup : nil) ?? PlaybackLookup(
            request: request, binding: nil, store: rules, transport: transport, lastSuccessful: rules.lastSuccessfulID)
        return (seed, lookup)
    }

    /// The caller checks epoch and token immediately before this synchronous transfer.
    func transfer(
        _ candidate: SourceSelection.Candidate, plan: PlaybackPlan, recovering: Bool,
        canRecover: () -> Bool, engine: AppleEngine, checkpoint: (Double) -> Void
    ) -> Playlist? {
        var fresh = candidate.queue
        let next = fresh.tracks[fresh.initial]
        guard allows(recovering: recovering), fresh.show.id == queue.show.id, next.number == track.number,
            let rule = next.rule, plan.lookup.permits(rule)
        else { return nil }
        let preview = candidate.preview
        if recovering {
            guard canRecover(), engine.output.stalled, abs(engine.output.mediaPosition - preview.point) < 0.2,
                preview.canTakeOver(plan.target)
            else { return nil }
            checkpoint(preview.point)
        }
        guard engine.adopt(preview, referer: rule.referrer) else { return nil }
        fresh.lookup = plan.lookup
        return fresh
    }
}
