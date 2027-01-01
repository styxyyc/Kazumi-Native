import KazumiCore
import SwiftUI

@MainActor @Observable
final class PlaybackRouter {
    var sheet: AppSheet?
    var playback: Playlist?
    private(set) var sourceLookup: PlaybackLookup?
    @ObservationIgnored private var lookup: Task<Void, Never>?
    private enum Pending {
        case ready(Playlist)
        case match(PlayRequest)
    }
    @ObservationIgnored private var pending: Pending?
    var hasPending: Bool { pending != nil }

    isolated deinit { lookup?.cancel() }

    func play(
        item: LibraryEntry, show: Show, episode: Int?, episodes: [Episode], restart: Bool,
        action: PlayRequest.Action, route: CatalogRoute, ruleStore: RuleStore, ruleTransport: any RuleTransport,
        lastRule: String?, preferredSource: (LibraryEntry, Int) -> SourceChoice?,
        report: (String) -> Void, record: @escaping (ContinuousClock.Instant, UUID?, PlaybackFailure?) -> Void,
        start: @escaping (Playlist) -> Void
    ) {
        cancelLookup()
        var request = PlayRequest(show, number: episode ?? item.nextEpisode, episodes: episodes, action: action)
        if action != .play && route != .system {
            report(PlaybackNetwork.downloadBoundary)
            return
        }
        if action == .download && item.files[request.number] != nil {
            report("本集已有本地副本，请在媒体库中查看。")
            return
        }
        request.restart = restart
        if action != .chooseDownloads, preferredSource(item, request.number) != .provider,
            let queue = Playlist.local(item, request: request)
        {
            start(queue)
            return
        }
        let search = PlaybackLookup(
            request: request, binding: item.binding, store: ruleStore, transport: ruleTransport,
            lastSuccessful: ruleStore.lastSuccessfulID ?? lastRule)
        guard search.hasNext else {
            if action == .chooseDownloads, !item.links.isEmpty {
                let number =
                    item.links[request.number] != nil ? request.number : (item.links.keys.min() ?? request.number)
                let saved = PlayRequest(show, number: number, episodes: episodes, action: action)
                if let queue = Playlist.local(item, request: saved, selected: .link) {
                    start(queue)
                    return
                }
            }
            sheet = .sources(request)
            return
        }
        let started = ContinuousClock.now
        resolve(search) { [weak self] list in
            guard let self else { return }
            if action == .play {
                record(started, list?.id, search.lastFailure)
            }
            if let list {
                start(list)
            } else {
                self.sheet = .sources(search.manualRequest)
            }
        }
    }

    private func resolve(_ search: PlaybackLookup, completion: @escaping @MainActor (Playlist?) -> Void) {
        cancelLookup()
        sourceLookup = search
        lookup = Task { [weak self] in
            // Lookup retains its failure for diagnostics and the manual picker.
            let list = try? await search.next()
            guard let self, !Task.isCancelled, self.sourceLookup === search else { return }
            self.sourceLookup = nil
            self.lookup = nil
            completion(list)
        }
    }

    func updatePlayingQueue(_ queue: Playlist, replacing id: UUID) {
        #if os(macOS)
        // A late result cannot reclaim a closed or replaced desktop window.
        if queue.id != id, playback?.id == id { playback = queue }
        #endif
    }

    func cancelLookup() {
        lookup?.cancel()
        lookup = nil
        sourceLookup = nil
    }

    func chooseSourceInstead() {
        guard let search = sourceLookup else { return }
        cancelLookup()
        sheet = .sources(search.manualRequest)
    }

    func deferMatch(_ request: PlayRequest) {
        pending = .match(request)
        sheet = nil
    }

    enum Result { case enqueue, handled }

    func route(_ queue: Playlist) -> Result {
        switch queue.request.action {
        case .chooseDownloads: sheet = .downloads(queue)
        case .download:
            sheet = nil
            return .enqueue
        case .play:
            if sheet != nil {
                pending = .ready(queue)
                sheet = nil
            } else {
                playback = queue
            }
        }
        return .handled
    }

    enum Dismissal { case presented, match(PlayRequest), idle }

    func sheetClosed() -> Dismissal {
        let action = pending
        pending = nil
        switch action {
        case .ready(let queue):
            playback = queue
            return .presented
        case .match(let request): return .match(request)
        case nil: return .idle
        }
    }
}
