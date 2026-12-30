import Foundation

/// Keep per-device sources in place and decide independently which episode marks and collection settings to keep.
public struct LibraryComparison: Sendable, Identifiable {
    public struct Preferences: Equatable, Sendable {
        public let shelf: Shelf?
        public let favorite: Bool
        public let intro: Int
        public let outro: Int

        init(_ item: LibraryEntry) {
            shelf = item.shelf
            favorite = item.favorite
            intro = item.intro
            outro = item.outro
        }

        func set(_ item: inout LibraryEntry) {
            item.shelf = shelf
            item.favorite = favorite
            item.intro = intro
            item.outro = outro
        }

        public var label: String {
            var values = [shelf?.title ?? "未追番"]
            if favorite { values.append("喜爱") }
            if intro > 0 { values.append("片头 \(intro) 秒") }
            if outro > 0 { values.append("片尾 \(outro) 秒") }
            return values.joined(separator: " · ")
        }
    }

    public struct Conflict: Identifiable, Sendable {
        public let id: Int
        public let title: String
        public let local: Preferences
        public let remote: Preferences
    }

    public struct ProgressChange: Identifiable, Sendable {
        public var id: String { "\(showID):\(kept.episode)" }
        public let showID: Int
        public let title: String
        public let keepsRemote: Bool
        public let previous: PlaybackMark?
        public let kept: PlaybackMark
    }

    public let id = UUID()
    public let localOnly: Int
    public let incomingOnly: Int
    public let remoteProgress: Int
    public let localProgress: Int
    public let recentProgress: [ProgressChange]
    public let conflicts: [Conflict]
    public let incoming: MediaLibrary
    private let before: Data
    private let catalogOnly: Bool

    public init(local: MediaLibrary, incoming: MediaLibrary, catalogOnly: Bool = false) throws {
        self.catalogOnly = catalogOnly
        before = try local.export(catalogOnly: catalogOnly)
        let clean = try MediaLibrary.importBackup(before)
        self.incoming = try MediaLibrary.importBackup(incoming.export(catalogOnly: catalogOnly))
        let ours = Set(clean.entries.keys)
        let theirs = Set(self.incoming.entries.keys)
        localOnly = ours.subtracting(theirs).count
        incomingOnly = theirs.subtracting(ours).count
        var conflicts: [Conflict] = []
        let previewLimit = 3
        var recent: [ProgressChange] = []
        var countA = 0, countB = 0
        for id in ours.union(theirs) {
            let local = clean.entries[id]
            let other = self.incoming.entries[id]
            if let local, let other {
                let a = Preferences(local), b = Preferences(other)
                if a != b { conflicts.append(Conflict(id: id, title: local.show.title, local: a, remote: b)) }
            }
            func countNewer(_ entry: LibraryEntry?, than opposite: LibraryEntry?, keepsRemote: Bool) -> Int {
                guard let entry else { return 0 }
                var count = 0
                for (n, mark) in entry.progress {
                    let previous = opposite?.progress[n]
                    guard mark.updated > (previous?.updated ?? .distantPast) else { continue }
                    count += 1
                    // Compare only what the preview displays. Keep the full mark for playback.
                    if let previous, previous.completed == mark.completed, Int(previous.resume) == Int(mark.resume) {
                        continue
                    }
                    let index = recent.firstIndex {
                        if $0.kept.updated != mark.updated { return $0.kept.updated < mark.updated }
                        return (id, n) < ($0.showID, $0.kept.episode)
                    } ?? recent.count
                    guard index < previewLimit else { continue }
                    if recent.count == previewLimit { recent.removeLast() }
                    recent.insert(
                        ProgressChange(
                            showID: id, title: local?.show.title ?? entry.show.title, keepsRemote: keepsRemote,
                            previous: previous, kept: mark),
                        at: index)
                }
                return count
            }
            countA += countNewer(local, than: other, keepsRemote: false)
            countB += countNewer(other, than: local, keepsRemote: true)
        }
        self.conflicts = conflicts.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        recentProgress = recent
        remoteProgress = countB
        localProgress = countA
    }

    public func resolving(current: MediaLibrary, preferRemote ids: Set<Int>) throws -> MediaLibrary {
        guard try current.export(catalogOnly: catalogOnly) == before else {
            throw MediaError.message("本机媒体库在对照后有变化，请重新读取再合并。")
        }
        var result = current
        let previous = try MediaLibrary.decode(before)
        result.merge(incoming)
        for (id, item) in incoming.entries where previous.entries[id] == nil {
            guard var copy = result.entries[id] else { continue }
            Preferences(item).set(&copy)
            result.entries[id] = copy
        }
        for conflict in conflicts {
            guard var copy = result.entries[conflict.id] else { continue }
            (ids.contains(conflict.id) ? conflict.remote : conflict.local).set(&copy)
            copy.updated = Date()
            result.entries[conflict.id] = copy
        }
        return result
    }
}
