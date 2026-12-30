import Foundation

/// Per-account synchronization metadata. No credentials, media URLs, files,
/// playback times or library-level modification dates belong in this journal.
public struct TrackingJournal: Codable, Sendable {
    public struct Conflict: Codable, Equatable, Sendable {
        public let local: Shelf?
        public let remote: Shelf?
    }

    public struct EpisodeChange: Codable, Equatable, Sendable {
        public let watched: Bool
        public let episodeID: Int?
    }

    public struct EpisodeHistory: Codable, Sendable {
        public var watched: [Int: Int] = [:]  // local number -> verified Bangumi ID
        public var stamp = ""
        public var count = 0
        public var checked: Date?
        public init() {}
    }

    public enum Action: Equatable, Sendable {
        case skip, accept(Shelf?), send(Shelf), conflict
    }

    public let accountID: Int
    public var enabled = false
    public var episodes = false
    public var lastSync: Date?
    public private(set) var base: [Int: Shelf] = [:]
    public private(set) var suppressed = Set<Int>()
    public private(set) var pending: [Int: Shelf] = [:]
    public private(set) var conflicts: [Int: Conflict] = [:]
    public private(set) var changes: [Int: [Int: EpisodeChange]] = [:]
    public var histories: [Int: EpisodeHistory] = [:]

    public init(accountID: Int) { self.accountID = accountID }

    public var pendingCount: Int {
        pending.count + changes.values.reduce(0) { $0 + $1.count }
    }

    public mutating func edited(_ id: Int, shelf: Shelf?) {
        guard enabled, id > 0 else { return }
        conflicts[id] = nil
        pending[id] = shelf
        if shelf == nil {
            // The v0 API has no subject DELETE. Never send a fabricated "dropped".
            suppressed.insert(id)
            changes[id] = nil
            histories[id] = nil
        } else {
            suppressed.remove(id)
        }
    }

    public mutating func mark(_ id: Int, number: Int, episodeID: Int?, watched: Bool) {
        guard enabled, episodes, id > 0, (1...100_000).contains(number),
            !suppressed.contains(id), base[id] != nil || pending[id] != nil
        else { return }
        let known = episodeID.flatMap { $0 > 0 ? $0 : nil } ?? histories[id]?.watched[number]
        changes[id, default: [:]][number] = EpisodeChange(watched: watched, episodeID: known)
    }

    public mutating func acknowledgeEpisode(_ id: Int, number: Int, change: EpisodeChange) {
        guard changes[id]?[number] == change else { return }
        changes[id]?[number] = nil
        if changes[id]?.isEmpty == true { changes[id] = nil }
    }

    public mutating func stopEpisodes() {
        episodes = false
        changes.removeAll()
        histories.removeAll()
    }

    public mutating func restoreSuppressed() {
        restoreSuppressed(suppressed)
    }

    /// Forget only the selected baselines so the next pull reads the current server state.
    public mutating func restoreSuppressed(_ ids: Set<Int>) {
        for id in ids where suppressed.remove(id) != nil { base[id] = nil }
    }

    /// Compare the last acknowledged server value with an explicit local
    /// edit and the current server. A backup import alone never authorizes a POST.
    public mutating func reconcile(_ id: Int, local: Shelf?, remote: Shelf?) -> Action {
        guard enabled, id > 0 else { return .skip }
        if suppressed.contains(id) {
            base[id] = remote
            if remote == nil { suppressed.remove(id) }
            return .skip
        }
        if local == remote {
            acknowledge(id, shelf: remote)
            return .skip
        }
        if let target = pending[id], local == target, remote == base[id] {
            conflicts[id] = nil
            return .send(target)
        }
        if pending[id] == nil {
            if base[id] == nil && remote == nil { return .skip }
            // A remote removal also discards the server's episode list.
            // If this device has unsent changes, ask before losing either side.
            if local == base[id], remote != nil || changes[id] == nil {
                acknowledge(id, shelf: remote)
                return .accept(remote)
            }
        }
        conflicts[id] = Conflict(local: local, remote: remote)
        return .conflict
    }

    public mutating func acknowledge(_ id: Int, shelf: Shelf?) {
        base[id] = shelf
        pending[id] = nil
        conflicts[id] = nil
        suppressed.remove(id)
        if shelf == nil {
            histories[id] = nil
            changes[id] = nil
        }
    }

    /// A previous request can finish after the next user edit. Advance only
    /// the baseline in that case, preserving their more recent intention.
    public mutating func sent(_ id: Int, shelf: Shelf) {
        base[id] = shelf
        if pending[id] == shelf { pending[id] = nil }
    }

    public mutating func resolve(_ id: Int, conflict: Conflict, useLocal: Bool) {
        guard conflicts[id] == conflict else { return }
        if useLocal {
            base[id] = conflict.remote
            edited(id, shelf: conflict.local)
        } else {
            acknowledge(id, shelf: conflict.remote)
        }
    }
}
