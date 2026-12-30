import Foundation

/// The selection includes the file the user saw. A replacement at the same
/// episode number requires a fresh confirmation before it can be removed.
public struct MediaCopy: Hashable, Identifiable, Sendable {
    public let showID: Int
    public let episode: Int
    public let file: SavedFile
    public var id: Self { self }

    public init(showID: Int, episode: Int, file: SavedFile) {
        self.showID = showID
        self.episode = episode
        self.file = file
    }
}

extension SavedFile {
    /// An app-managed filename or an AVFoundation package, relative to the sandbox.
    public var storageKey: String { assetPath.map { "package/" + $0 } ?? "media/" + name }
}

public struct LocalMedia: Sendable {
    public struct Group: Identifiable, Sendable {
        public let show: Show
        public let copies: [MediaCopy]
        public let bytes: Int64
        public let sizeIncomplete: Bool
        public var id: Int { show.id }
    }

    public let groups: [Group]
    public let copies: Set<MediaCopy>
    public let watched: Set<MediaCopy>
    public let totalBytes: Int64
    public var sizeIncomplete: Bool { !incompleteKeys.isEmpty }
    private let counts: [String: Int]
    private let incompleteKeys: Set<String>

    public init(_ library: MediaLibrary) {
        var groups: [Group] = []
        var copies: Set<MediaCopy> = []
        var watched: Set<MediaCopy> = []
        var counts: [String: Int] = [:]
        var incompleteKeys = Set<String>()
        var total: Int64 = 0
        for entry in library.entries.values where !entry.files.isEmpty {
            var size: Int64 = 0
            var incomplete = false
            var items: [MediaCopy] = []
            var seen = Set<String>()
            for (episode, file) in entry.files.sorted(by: { $0.key < $1.key }) {
                let copy = MediaCopy(showID: entry.id, episode: episode, file: file)
                items.append(copy)
                copies.insert(copy)
                if entry.progress[episode]?.completed == true { watched.insert(copy) }
                let key = file.storageKey
                if file.sizeIncomplete {
                    incomplete = true
                    incompleteKeys.insert(key)
                }
                if seen.insert(key).inserted { size = Self.add(bytes: file.bytes, to: size) }
                if counts[key] == nil { total = Self.add(bytes: file.bytes, to: total) }
                counts[key, default: 0] += 1
            }
            groups.append(Group(show: entry.show, copies: items, bytes: size, sizeIncomplete: incomplete))
        }
        self.groups = groups.sorted { $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes }
        self.copies = copies
        self.watched = watched
        self.totalBytes = total
        self.counts = counts
        self.incompleteKeys = incompleteKeys
    }

    private static func add(bytes: Int64, to total: Int64) -> Int64 {
        guard bytes > 0 else { return total }
        return bytes > Int64.max - total ? Int64.max : total + bytes
    }

    /// Counts each physical file only after its last reference has been selected.
    public func estimatedSize(for selection: Set<MediaCopy>) -> (bytes: Int64, incomplete: Bool) {
        var included: [String: Int] = [:]
        var result: Int64 = 0
        var incomplete = false
        for copy in selection where copies.contains(copy) {
            let key = copy.file.storageKey
            included[key, default: 0] += 1
            if included[key] == counts[key] {
                result = Self.add(bytes: copy.file.bytes, to: result)
                if incompleteKeys.contains(key) { incomplete = true }
            }
        }
        return (result, incomplete)
    }

    public func estimatedBytes(for selection: Set<MediaCopy>) -> Int64 {
        estimatedSize(for: selection).bytes
    }
}

extension MediaLibrary {
    /// A media file can back several entries, including two distinct episode
    /// numbers or titles. Retire its bytes only when the last reference is gone.
    public func unreferencedFiles(_ previous: [SavedFile]) -> [SavedFile] {
        guard !previous.isEmpty else { return [] }
        var candidates: [String: SavedFile] = [:]
        for file in previous { candidates[file.storageKey] = file }
        for entry in entries.values {
            for file in entry.files.values { candidates[file.storageKey] = nil }
            if candidates.isEmpty { break }
        }
        return Array(candidates.values)
    }
}

public struct MediaRemoval: Sendable {
    public let library: MediaLibrary
    public let files: [SavedFile]

    public init(current: MediaLibrary, selection: Set<MediaCopy>) throws {
        guard !selection.isEmpty else { throw MediaError.message("请先选择要移除的视频。") }
        var next = current
        for (id, copies) in Dictionary(grouping: selection, by: \.showID) {
            guard var entry = next.entries[id], copies.allSatisfy({ entry.files[$0.episode] == $0.file }) else {
                throw MediaError.message("所选视频有变化，请重新核对后再移除。")
            }
            for copy in copies {
                entry.files[copy.episode] = nil
                if entry.sourceChoices?[copy.episode] == .file { entry.sourceChoices?[copy.episode] = nil }
            }
            next.entries[id] = entry.isEmpty ? nil : entry
        }
        library = next
        files = next.unreferencedFiles(selection.map(\.file))
    }
}
