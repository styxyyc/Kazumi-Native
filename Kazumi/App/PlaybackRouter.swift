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

    func resolve(_ search: PlaybackLookup, completion: @escaping @MainActor (Playlist?) -> Void) {
        cancelLookup()
        sourceLookup = search
        lookup = Task { [weak self] in
            let list = try? await search.next()
            guard let self, !Task.isCancelled, self.sourceLookup === search else { return }
            self.sourceLookup = nil
            self.lookup = nil
            completion(list)
        }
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
