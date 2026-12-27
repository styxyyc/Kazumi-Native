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

    public let id = UUID()
    public let localOnly: Int
    public let incomingOnly: Int
    public let remoteProgress: Int
    public let localProgress: Int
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
        var countA = 0, countB = 0
        for id in ours.union(theirs) {
            let local = clean.entries[id]
            let other = self.incoming.entries[id]
            if let local, let other {
                let a = Preferences(local), b = Preferences(other)
                if a != b { conflicts.append(Conflict(id: id, title: local.show.title, local: a, remote: b)) }
            }
            for (n, mark) in local?.progress ?? [:]
            where mark.updated > (other?.progress[n]?.updated ?? .distantPast) { countA += 1 }
            for (n, mark) in other?.progress ?? [:]
            where mark.updated > (local?.progress[n]?.updated ?? .distantPast) { countB += 1 }
        }
        self.conflicts = conflicts.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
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
