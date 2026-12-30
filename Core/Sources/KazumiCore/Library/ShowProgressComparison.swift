import Foundation

/// Only the requested show's episode marks participate in this WebDAV exchange.
public struct ShowProgressComparison: Sendable {
    public enum Direction: Equatable, Sendable { case receive, send, conflict }

    public struct Change: Identifiable, Sendable {
        public var id: Int { episode }
        public let episode: Int
        public let local: PlaybackMark?
        public let remote: PlaybackMark?
        public let direction: Direction
    }

    public let changes: [Change]
    public let receiveCount: Int
    public let sendCount: Int
    private let show: Show
    private let before: [Int: PlaybackMark]
    private let server: MediaLibrary

    public init(show: Show, local: MediaLibrary, remote: MediaLibrary) throws {
        guard show.id > 0 else { throw MediaError.message("只能对照公开番剧的观看进度。") }
        let here = local.entries[show.id], there = remote.entries[show.id]
        let ours = here?.progress ?? [:], theirs = there?.progress ?? [:]
        let total = show.episodeCount ?? here?.show.episodeCount ?? there?.show.episodeCount
        self.show = Show(id: show.id, title: show.title, episodeCount: total)
        before = ours
        server = remote

        var rows: [Change] = []
        var receiving = 0, sending = 0
        for episode in Set(ours.keys).union(theirs.keys) {
            let a = ours[episode], b = theirs[episode]
            guard a != b else { continue }
            let direction: Direction
            if let a, let b {
                if a.updated == b.updated {
                    direction = .conflict
                } else {
                    direction = a.updated > b.updated ? .send : .receive
                }
            } else {
                direction = a == nil ? .receive : .send
            }
            if direction == .receive { receiving += 1 }
            if direction == .send { sending += 1 }
            rows.append(Change(episode: episode, local: a, remote: b, direction: direction))
        }
        changes = rows.sorted { $0.episode < $1.episode }
        receiveCount = receiving
        sendCount = sending
    }

    public func localResult(current: MediaLibrary) throws -> MediaLibrary {
        try applying(.receive, current: current)
    }

    /// The caller supplies the current local library, never the upload body.
    public func remoteResult(current: MediaLibrary) throws -> MediaLibrary {
        try applying(.send, current: current)
    }

    private func applying(_ direction: Direction, current: MediaLibrary) throws -> MediaLibrary {
        guard (current.entries[show.id]?.progress ?? [:]) == before else {
            throw MediaError.message("本机这部番剧的观看进度已变化，请重新读取再对照。")
        }
        var result = direction == .receive ? current : server
        // record() promotes a wish to watching. A new entry has no preference edit to win a later library merge.
        for row in changes where row.direction == direction {
            guard let mark = direction == .receive ? row.remote : row.local else { continue }
            result.entries[show.id, default: LibraryEntry(show: show, updated: .distantPast)]
                .progress[row.episode] = mark
        }
        return result
    }
}
