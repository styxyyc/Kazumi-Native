import Foundation

public enum Shelf: Int, Codable, CaseIterable, Identifiable, Sendable {
    case watching = 3, wish = 1, finished = 2, paused = 4, dropped = 5
    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .watching: "在看"
        case .wish: "想看"
        case .finished: "看完"
        case .paused: "搁置"
        case .dropped: "抛弃"
        }
    }
    public var icon: String {
        switch self {
        case .watching: "play.circle"
        case .wish: "bookmark"
        case .finished: "checkmark.circle"
        case .paused: "pause.circle"
        case .dropped: "minus.circle"
        }
    }
}

public struct PlaybackMark: Hashable, Codable, Sendable {
    public let episode: Int
    public var elapsed: TimeInterval
    public var duration: TimeInterval
    public var completed: Bool
    public var updated: Date
    public var fraction: Double { completed ? 1 : (duration > 0 ? min(elapsed / duration, 1) : 0) }
    public var resume: Double { completed ? 0 : elapsed }
    public init(
        episode: Int, elapsed: Double = 0, duration: Double = 0, completed: Bool = false, updated: Date = Date()
    ) {
        self.episode = episode
        self.duration = duration.isFinite ? max(0, duration) : 0
        let time = elapsed.isFinite ? max(0, elapsed) : 0
        self.elapsed = self.duration > 0 ? min(self.duration, time) : time
        self.completed = completed
        self.updated = updated
    }
}

public struct RuleBinding: Hashable, Codable, Sendable {
    public enum Numbering: Hashable, Codable, Sendable {
        case labels
        case order
        case single(number: Int, index: Int, title: String)
    }
    public let ruleID: String
    public let source: String
    public let title: String
    public var road: Int
    public var offset: Int
    public var roadName: String?
    public var numbering: Numbering?
    /// Automatic matches require actual episode labels on every subsequent lookup.
    /// Older, manually confirmed bindings keep their original numbering policy.
    public var requiresExplicitNumbers: Bool?
    public init(ruleID: String, source: String, title: String, road: Int, offset: Int = 0) {
        self.ruleID = ruleID; self.source = source; self.title = title; self.road = road; self.offset = offset
    }
}

public struct SavedFile: Hashable, Codable, Sendable {
    public let name: String
    public let displayName: String
    public let bytes: Int64
    public let downloaded: Bool
    public let added: Date
    public let assetPath: String?
    // Only partial counts need an extra key in the on-disk library.
    private let partialSize: Bool?
    public var sizeIncomplete: Bool { partialSize == true }

    public init(
        name: String, displayName: String, bytes: Int64, downloaded: Bool, added: Date = Date(),
        assetPath: String? = nil, sizeIncomplete: Bool = false
    ) {
        self.name = name; self.displayName = displayName; self.bytes = bytes; self.downloaded = downloaded
        // File identity is compared before replacing a copy. Match the library's millisecond precision.
        self.added = Date(timeIntervalSince1970: (added.timeIntervalSince1970 * 1000).rounded() / 1000)
        self.assetPath = assetPath
        self.partialSize = sizeIncomplete ? true : nil
    }
}

/// AVFoundation owns the HLS package. Store its path relative to this app's current home.
public enum AssetPath {
    public static func relative(_ location: URL, home: URL) -> String? {
        guard location.isFileURL, home.isFileURL else { return nil }
        let base = home.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        let prefix = base.hasSuffix("/") ? base : base + "/"
        let full = location.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        guard full.hasPrefix(prefix), location.pathExtension.lowercased() == "movpkg" else { return nil }
        let relative = String(full.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard relative.hasPrefix("Library/") || relative.hasPrefix("Documents/") else { return nil }
        return relative
    }

    /// Background services can report a path rooted in another namespace on a simulator.
    /// Only project a system-provided package name into an existing managed folder in this container.
    public static func managed(_ location: URL, home: URL) -> String? {
        if let path = Self.relative(location, home: home) { return path }
        guard location.isFileURL else { return nil }
        let suffix = Array(location.standardizedFileURL.pathComponents.suffix(3))
        guard suffix.count == 3, suffix[0] == "Library", suffix[1].hasPrefix("com.apple.UserManagedAssets."),
            !suffix.contains(where: { $0.contains("/") || $0 == ".." || $0 == "." })
        else { return nil }
        let relative = suffix.joined(separator: "/")
        guard let file = absolute(relative, home: home),
            FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path)
        else { return nil }
        return relative
    }

    public static func absolute(_ relative: String, home: URL) -> URL? {
        let url = home.appendingPathComponent(relative, isDirectory: true)
        guard Self.relative(url, home: home) == relative else { return nil }
        return url
    }
}

public enum SourceChoice: String, Codable, Sendable {
    case file, link, provider
}

public struct LibraryEntry: Codable, Sendable, Identifiable {
    public var show: Show
    public var shelf: Shelf?
    public var favorite = false
    public var groups: [String] = []
    public var progress: [Int: PlaybackMark] = [:]
    public var links: [Int: URL] = [:]
    public var files: [Int: SavedFile] = [:]
    public var binding: RuleBinding?
    public var match: PersonalMatch?
    public var sourceChoices: [Int: SourceChoice]?
    public var updated: Date
    public var intro: Int = 0
    public var outro: Int = 0

    public init(show: Show, updated: Date = Date()) { self.show = show; self.updated = updated }
    public var id: Int { show.id }
    public var latest: PlaybackMark? { progress.values.max { $0.updated < $1.updated } }
    public var isCollected: Bool { shelf != nil || favorite || !groups.isEmpty }
    public var isEmpty: Bool {
        !isCollected && links.isEmpty && files.isEmpty && binding == nil && progress.isEmpty && intro == 0
            && outro == 0
    }
    public var nextEpisode: Int {
        if show.isPersonal, binding == nil, !files.isEmpty || !links.isEmpty {
            let available = Set(files.keys).union(links.keys).sorted()
            if let last = latest, !last.completed, available.contains(last.episode) { return last.episode }
            let remaining = available.filter { progress[$0]?.completed != true }
            let tail = latest?.episode ?? 0
            return remaining.first(where: { $0 > tail }) ?? remaining.first
                ?? (available.contains(tail) ? tail : available.first ?? 1)
        }
        guard let last = latest else { return 1 }
        if !last.completed { return last.episode }
        let total = show.episodeCount ?? max(last.episode + 1, links.keys.max() ?? 0, files.keys.max() ?? 0)
        if last.episode < total {
            for n in (last.episode + 1)...min(total, last.episode + 5000) where progress[n]?.completed != true {
                return n
            }
        }
        if let known = show.episodeCount, known > 0 {
            for n in 1...min(known, 5000) where progress[n]?.completed != true { return n }
        }
        return last.episode
    }
    public var playbackActionTitle: String {
        let number = nextEpisode
        let mark = progress[number]
        if mark?.completed == true { return "重看第 \(number) 集" }
        if (mark?.resume ?? 0) > 0 { return "续看第 \(number) 集" }
        return "播放第 \(number) 集"
    }
    public var hasContinuation: Bool {
        guard let latest else { return false }
        if show.isPersonal, binding == nil, !files.isEmpty || !links.isEmpty {
            let next = nextEpisode
            return (shelf != .finished || !latest.completed) && progress[next]?.completed != true
        }
        return !latest.completed
            || (shelf != .finished && nextEpisode != latest.episode
                && (show.episodeCount != nil || binding != nil || files[nextEpisode] != nil
                    || links[nextEpisode] != nil))
    }

    public func preferredSource(_ n: Int, fileAvailable: Bool, providerEnabled: Bool) -> SourceChoice? {
        let hasFile = files[n] != nil && fileAvailable
        let hasLink = links[n] != nil
        let hasRule = binding != nil && providerEnabled
        switch sourceChoices?[n] {
        case .file where hasFile: return .file
        case .link where hasLink: return .link
        case .provider where hasRule: return .provider
        default: return hasFile ? .file : hasLink ? .link : hasRule ? .provider : nil
        }
    }

    public mutating func remember(_ choice: SourceChoice, episode: Int) {
        if sourceChoices == nil { sourceChoices = [:] }
        sourceChoices?[episode] = choice
    }

    public mutating func record(_ mark: PlaybackMark) {
        guard mark.episode > 0, mark.episode <= 100_000,
            (progress[mark.episode]?.updated ?? .distantPast) <= mark.updated
        else { return }
        progress[mark.episode] = mark
        if shelf == .wish && (mark.elapsed > 0 || mark.completed) { shelf = .watching }
        updated = max(updated, mark.updated)
    }

    mutating func mergeMetadata(_ incoming: Show) {
        guard incoming.id == id, !show.isPersonal else { return }
        let aliases = incoming.catalogAliases ?? show.catalogAliases
        if incoming.summary.isEmpty && !show.summary.isEmpty {
            show.catalogAliases = aliases
            return
        }
        var new = incoming
        new.catalogAliases = aliases
        new.episodeCount = incoming.episodeCount ?? show.episodeCount
        new.image = incoming.image ?? show.image
        new.thumbnail = incoming.thumbnail ?? show.thumbnail
        if new.tags.isEmpty { new.tags = show.tags }
        new.studio = incoming.studio?.nonEmpty ?? show.studio
        show = new
    }
}

public struct MediaLibrary: Codable, Sendable {
    public static let currentVersion = 1
    public private(set) var version = currentVersion
    public var entries: [Int: LibraryEntry] = [:]
    public var searches: [String] = []
    public var groups: [String] = []
    public init() {}
    public var history: [LibraryEntry] {
        entries.values.filter { !$0.progress.isEmpty }.sorted {
            ($0.latest?.updated ?? .distantPast) > ($1.latest?.updated ?? .distantPast)
        }
    }
    /// Seed automatic matching for libraries that predate the last-source preference.
    /// A newer local episode shouldn't hide the provider used on a previous episode.
    public var lastPlayedRuleID: String? {
        var latest: (date: Date, id: String)?
        for entry in entries.values {
            guard let id = entry.binding?.ruleID, let choices = entry.sourceChoices else { continue }
            for mark in entry.progress.values where choices[mark.episode] == .provider {
                if let latest, latest.date >= mark.updated { continue }
                latest = (mark.updated, id)
            }
        }
        return latest?.id
    }
    public var continuing: [LibraryEntry] {
        history.filter { $0.shelf != .paused && $0.shelf != .dropped && $0.hasContinuation }
    }
    public var collected: [LibraryEntry] { entries.values.filter(\.isCollected).sorted { $0.updated > $1.updated } }

    public mutating func edit(_ show: Show, operation: (inout LibraryEntry) -> Void) {
        var entry = entries[show.id] ?? LibraryEntry(show: show)
        entry.mergeMetadata(show)
        operation(&entry)
        entry.updated = Date()
        entries[show.id] = entry.isEmpty ? nil : entry
    }
    public mutating func search(_ text: String) {
        guard let text = text.nonEmpty else { return }
        searches.removeAll { $0.localizedCaseInsensitiveCompare(text) == .orderedSame }
        searches.insert(String(text.prefix(180)), at: 0)
        searches = Array(searches.prefix(30))
    }
    public mutating func removeGroup(_ group: String) {
        groups.removeAll { $0 == group }
        for key in Array(entries.keys) {
            entries[key]?.groups.removeAll { $0 == group }
            if entries[key]?.isEmpty == true { entries[key] = nil }
        }
    }
    public mutating func clearHistory() {
        for key in Array(entries.keys) {
            entries[key]?.progress.removeAll()
            if entries[key]?.isEmpty == true { entries[key] = nil }
        }
    }

    /// A portable backup contains no local paths, streaming URLs, rule tokens, or search history.
    public func export(catalogOnly: Bool = false) throws -> Data {
        var result = self
        result.searches = []
        result.entries = entries.compactMapValues { entry in
            if catalogOnly && entry.show.isPersonal { return nil }
            var item = entry
            item.links = [:]; item.files = [:]; item.binding = nil; item.sourceChoices = nil
            return item.isEmpty ? nil : item
        }
        return try Self.encoder().encode(result)
    }

    public static func importBackup(_ data: Data) throws -> MediaLibrary {
        guard data.count <= 32 << 20 else { throw MediaError.tooLarge }
        var result = try decode(data)
        result.searches = []
        func checkedGroups(_ values: [String]) throws -> [String] {
            guard values.count <= 10_000 else { throw MediaError.tooLarge }
            var used = Set<String>()
            return try values.compactMap { value in
                guard let value = value.nonEmpty, value.count <= 180 else { throw MediaError.unexpectedData }
                return used.insert(value).inserted ? value : nil
            }
        }
        result.groups = try checkedGroups(result.groups)
        var groupNames = Set(result.groups)
        let newest = Date().addingTimeInterval(7 * 24 * 3600)
        for (id, entry) in result.entries {
            guard id != 0, entry.id == id, entry.show.title.nonEmpty != nil, entry.show.title.count <= 1000,
                entry.match == nil || (entry.show.isPersonal && entry.match?.isValid == true),
                entry.updated <= newest, entry.progress.values.allSatisfy({ $0.updated <= newest }),
                (0...100_000).contains(entry.show.episodeCount ?? 0),
                (0...3600).contains(entry.intro), (0...3600).contains(entry.outro),
                entry.progress.allSatisfy({
                    $0.key == $0.value.episode && (1...100_000).contains($0.key) && $0.value.elapsed >= 0
                        && $0.value.duration >= 0 && $0.value.elapsed < 1_000_000_000
                        && $0.value.duration < 1_000_000_000
                })
            else { throw MediaError.unexpectedData }
            var cleaned = entry
            cleaned.groups = try checkedGroups(cleaned.groups)
            for name in cleaned.groups where groupNames.insert(name).inserted { result.groups.append(name) }
            cleaned.binding = nil; cleaned.files = [:]; cleaned.links = [:]; cleaned.sourceChoices = nil
            cleaned.show.image = entry.show.image.flatMap { Show.picture($0.absoluteString) }
            cleaned.show.thumbnail = entry.show.thumbnail.flatMap { Show.picture($0.absoluteString) }
            result.entries[id] = cleaned.isEmpty ? nil : cleaned
        }
        return result
    }

    public mutating func merge(_ other: MediaLibrary) {
        for name in other.groups where !groups.contains(name) { groups.append(name) }
        for (id, incoming) in other.entries {
            guard var local = entries[id] else { entries[id] = incoming; continue }
            if incoming.updated > local.updated {
                local.shelf = incoming.shelf; local.favorite = incoming.favorite
                local.intro = incoming.intro; local.outro = incoming.outro
                local.updated = incoming.updated
            }
            for name in incoming.groups where !local.groups.contains(name) { local.groups.append(name) }
            for (n, mark) in incoming.progress where (local.progress[n]?.updated ?? .distantPast) < mark.updated {
                local.progress[n] = mark
            }
            entries[id] = local
        }
    }

    public static func decode(_ data: Data) throws -> MediaLibrary {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        let result = try d.decode(Self.self, from: data)
        guard result.version == currentVersion else { throw MediaError.message("备份版本不兼容，请先更新应用。") }
        return result
    }
    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }
}

public actor LibraryDisk {
    private let file: URL
    private var revision = 0
    public init(file: URL) { self.file = file }
    public static func load(_ file: URL) throws -> MediaLibrary {
        guard FileManager.default.fileExists(atPath: file.path) else { return MediaLibrary() }
        return try MediaLibrary.decode(Data(contentsOf: file))
    }
    public func save(_ state: MediaLibrary, revision: Int) throws {
        guard revision > self.revision else { return }
        let data = try MediaLibrary.encoder().encode(state)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        self.revision = revision
    }
}

public enum MediaTime {
    public static func string(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < 1_000_000_000 else { return "--:--" }
        let t = Int(seconds)
        if t >= 3600 { return String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60) }
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}
