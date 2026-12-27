import Foundation
import KazumiCore
import UniformTypeIdentifiers

/// One permission grant for one explicit folder selection. The picker, preview,
/// and import job retain this value only as long as they need access.
final class MovieFolder: Sendable, Identifiable, Hashable {
    let id = UUID()
    let directory: URL
    let entries: [Entry]
    private let ownsAccess: Bool

    struct Entry: Identifiable, Sendable {
        let movie: URL
        let subtitles: [URL]
        let hint: EpisodeFilename?
        var id: URL { movie }
        var suggestion: URL? { subtitles.count == 1 ? subtitles.first : nil }
    }

    static func == (lhs: MovieFolder, rhs: MovieFolder) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    private init(directory: URL) throws {
        guard directory.isFileURL else { throw MediaError.badAddress }
        let access = directory.startAccessingSecurityScopedResource()
        do {
            let files = try Self.children(of: directory)
            let entries = Self.match(files: files)
            guard !entries.isEmpty else {
                throw MediaError.message("此文件夹没有可导入的视频。请选择直接存放视频的文件夹。")
            }
            self.directory = directory
            self.entries = entries
            ownsAccess = access
        } catch {
            if access { directory.stopAccessingSecurityScopedResource() }
            throw error
        }
    }

    deinit {
        if ownsAccess { directory.stopAccessingSecurityScopedResource() }
    }

    static func open(_ url: URL) async throws -> MovieFolder {
        let scan = Task.detached(priority: .userInitiated) { try MovieFolder(directory: url) }
        return try await withTaskCancellationHandler {
            let folder = try await scan.value
            try Task.checkCancellation()
            return folder
        } onCancel: {
            scan.cancel()
        }
    }

    private static func children(of directory: URL) throws -> [URL] {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var error: NSError?
        var result: Result<[URL], Error>?
        coordinator.coordinate(readingItemAt: directory, options: .withoutChanges, error: &error) { location in
            result = Result {
                try Task.checkCancellation()
                let attributes = try location.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard attributes.isDirectory == true, attributes.isSymbolicLink != true else {
                    throw MediaError.message("请选择存放视频的文件夹。")
                }
                let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey]
                let fm = FileManager.default
                var failure: Error?
                guard
                    let children = fm.enumerator(
                        at: location, includingPropertiesForKeys: Array(keys),
                        options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles, .skipsPackageDescendants],
                        errorHandler: { _, issue in
                            failure = issue; return false
                        })
                else {
                    throw MediaError.message("无法读取文件夹，请检查访问权限。")
                }
                var files: [URL] = []
                for case let child as URL in children {
                    try Task.checkCancellation()
                    let values = try child.resourceValues(forKeys: keys)
                    guard values.isRegularFile == true, values.isSymbolicLink != true, values.isAliasFile != true
                    else { continue }
                    guard files.count < 20_000 else {
                        throw MediaError.message("文件过多，请单独选择某一季的文件夹。")
                    }
                    files.append(child)
                }
                if let failure { throw failure }
                return files
            }
        }
        if let error { throw error }
        guard let result else { throw MediaError.unexpectedData }
        return try result.get()
    }

    /// Never match a numeric episode prefix on its own. "E1" must not
    /// silently take "E10.srt" or "E1.5.srt".
    static func match(files: [URL]) -> [Entry] {
        func stem(_ url: URL) -> String {
            url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
        }
        var movies: [URL] = []
        var tracks: [URL] = []
        for file in files {
            let ext = file.pathExtension.lowercased()
            if ["srt", "vtt", "webvtt", "ass", "ssa"].contains(ext) {
                tracks.append(file)
            } else if !["m3u", "m3u8", "movpkg"].contains(ext), IncomingMovie.accepts(file) {
                movies.append(file)
            }
        }
        let names = Set(movies.map(stem))
        var captions: [String: [URL]] = [:]
        let suffixes: Set<String> = [
            "zh", "zh-cn", "zh-tw", "zh-hans", "zh-hant", "zh-hk", "chs", "cht",
            "sc", "tc", "chi", "zho", "简中", "繁中", "简体", "繁体", "en", "eng", "ja", "jp", "jpn", "ko", "kr", "kor",
            "fr", "fra", "de", "deu", "es", "spa", "pt", "pt-br", "ru", "rus", "forced", "sdh", "cc", "default",
        ]
        for track in tracks {
            var name = stem(track)
            while !names.contains(name), let dot = name.lastIndex(of: "."),
                suffixes.contains(String(name[name.index(after: dot)...]))
            {
                name = String(name[..<dot])
            }
            if names.contains(name) { captions[name, default: []].append(track) }
        }
        return movies.sorted(by: before).map {
            Entry(
                movie: $0, subtitles: (captions[stem($0)] ?? []).sorted(by: before),
                hint: EpisodeFilename($0.lastPathComponent))
        }
    }

    static func before(_ a: URL, _ b: URL) -> Bool {
        let order = a.lastPathComponent.localizedStandardCompare(b.lastPathComponent)
        return order == .orderedSame ? a.lastPathComponent < b.lastPathComponent : order == .orderedAscending
    }
}

struct FolderSelection: Sendable {
    let folder: MovieFolder
    var selected: Set<URL>
    var subtitles: [URL: URL]
    var start: Int = 1
    var keepNumbers = false

    struct Order {
        var numbers: [URL: Int] = [:]
        var occupied: Set<URL> = []
        var issue: String?
        var hasHints = false
        var first: Int? { numbers.values.min() }

        /// Number only the files being copied, but include existing sources
        /// when explaining where consecutive playback would stop.
        func gaps(including available: Set<Int> = []) -> [EpisodeGap] {
            guard issue == nil, !numbers.isEmpty else { return [] }
            let ordered = available.union(numbers.values).sorted()
            return zip(ordered, ordered.dropFirst()).compactMap { EpisodeGap(after: $0, before: $1) }
        }
    }

    init(_ folder: MovieFolder) {
        self.folder = folder
        selected = Set(folder.entries.map(\.movie))
        subtitles = Dictionary(
            uniqueKeysWithValues: folder.entries.compactMap { item in
                item.suggestion.map { (item.movie, $0) }
            })
    }

    var movies: [URL] { folder.entries.map(\.movie).filter(selected.contains) }

    /// Use exactly the previewed assignment for the copy, captions and playback.
    /// A selection change must never silently switch back to sequential numbers.
    func order(from first: Int, occupied: Set<Int> = []) -> Order {
        var result = Order()
        var seen: Set<Int> = []
        var seasons: Set<Int> = []
        var unknown = 0
        var duplicate: Int?
        for entry in folder.entries {
            if entry.hint != nil { result.hasHints = true }
            guard selected.contains(entry.movie) else { continue }
            let number: Int
            if keepNumbers {
                guard let hint = entry.hint else { unknown += 1; continue }
                if let season = hint.season { seasons.insert(season) }
                number = hint.number
            } else {
                guard first > 0, first <= 100_000 - result.numbers.count else {
                    result.issue = "连续编号超出范围，请调整起始集数或减少所选文件。"
                    return result
                }
                number = first + result.numbers.count
            }
            if !seen.insert(number).inserted && duplicate == nil { duplicate = number }
            if occupied.contains(number) { result.occupied.insert(entry.movie) }
            result.numbers[entry.movie] = number
        }
        if unknown > 0 {
            result.issue = "有 \(unknown) 个文件未识别集号。请取消勾选这些文件，或改用连续编号。"
        } else if seasons.count > 1 {
            result.issue = "所选文件跨多个季度，请按季分别导入或改用连续编号。"
        } else if let duplicate {
            result.issue = "第 \(duplicate) 集有多个文件，请只选一个或改用连续编号。"
        } else if !result.occupied.isEmpty {
            result.issue = "已有 \(result.occupied.count) 集包含视频副本，请跳过这些集数。"
        }
        return result
    }

    mutating func toggle(_ url: URL) {
        if !selected.insert(url).inserted { selected.remove(url) }
    }
}

#if DEBUG && targetEnvironment(simulator)
extension MovieFolder {
    static func fixture() throws -> URL {
        guard let example = Bundle.main.url(forResource: "Dusk", withExtension: "mp4") else {
            throw MediaError.unexpectedData
        }
        let fm = FileManager.default
        let root = LocalFiles.root.appending(path: "导入样本", directoryHint: .isDirectory)
            .appending(path: "暮色湖畔", directoryHint: .isDirectory)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["暮色湖畔 10.mp4", "暮色湖畔 2.mp4", "暮色湖畔 1.mp4"] {
            let file = root.appendingPathComponent(name)
            if !fm.fileExists(atPath: file.path) { try fm.copyItem(at: example, to: file) }
        }
        for (name, line) in [
            ("暮色湖畔 1.zh-Hans.srt", "暮色渐浓，湖面静了下来。"), ("暮色湖畔 1.en.srt", "Evening settles on the lake."),
            ("暮色湖畔 2.srt", "群山的倒影。"),
        ] {
            let text = "1\n00:00:00,100 --> 00:00:35,000\n\(line)\n\n"
            try text.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        return root
    }
}
#endif
