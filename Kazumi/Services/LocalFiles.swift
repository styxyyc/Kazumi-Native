import SwiftUI
import AVFoundation
import Foundation
import KazumiCore

extension UserDefaults {
    /// Keep simulator tests from reading or changing a developer's playback
    /// preferences. Relaunches within one UI scenario use the same suite.
    @MainActor static let kazumi: UserDefaults = {
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if LocalFiles.hostsUnitTests || ProcessInfo.processInfo.arguments.contains("-UITesting") {
            let domain =
                (Bundle.main.bundleIdentifier ?? "app.kazuminative.viewer") + ".tests."
                + LocalFiles.root.lastPathComponent
            if let isolated = UserDefaults(suiteName: domain) { return isolated }
        }
        #endif
        return .standard
    }()
}

enum LocalFiles {
    #if DEBUG && os(macOS)
    // The standalone verifier has no application bundle or XCTest host.
    // Use the same isolated directory and preferences as unit tests.
    static let verifyingPlayback = Bundle.main.bundleURL.pathExtension != "app"
        && ProcessInfo.processInfo.arguments.contains("--verify-mac-playback")
    #endif

    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    static let hostsUnitTests: Bool = {
        #if os(macOS)
        if verifyingPlayback { return true }
        #endif
        let process = ProcessInfo.processInfo
        guard !process.arguments.contains("-UITesting") else { return false }
        return process.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil
    }()
    #endif

    static let root: URL = {
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if hostsUnitTests {
            return URL.temporaryDirectory.appending(
                path: "KazumiUnit-" + UUID().uuidString, directoryHint: .isDirectory)
        }
        if ProcessInfo.processInfo.arguments.contains("-UITesting") {
            if let value = UserDefaults.standard.string(forKey: "TestRunId"), let id = UUID(uuidString: value) {
                return URL.applicationSupportDirectory.appending(
                    path: "Test-" + id.uuidString, directoryHint: .isDirectory)
            }
            return URL.applicationSupportDirectory.appending(path: "KazumiUITests", directoryHint: .isDirectory)
        }
        #endif
        return URL.applicationSupportDirectory.appending(path: "Kazumi", directoryHint: .isDirectory)
    }()
    static let media = root.appending(path: "Media", directoryHint: .isDirectory)
    static let library = root.appending(path: "library-v1.json")
    static let rules = root.appending(path: "sources-v1.json")
    static let transfers = root.appending(path: "downloads-v1.json")
    static let cache: URL = {
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if hostsUnitTests { return root.appending(path: "Caches", directoryHint: .isDirectory) }
        if ProcessInfo.processInfo.arguments.contains("-UITesting") {
            return URL.cachesDirectory.appending(path: "KazumiUITests", directoryHint: .isDirectory)
        }
        #endif
        return URL.cachesDirectory
    }()
    static let discovery = cache.appending(path: "catalog-v1.json")

    static func location(_ file: SavedFile) -> URL? {
        if let relative = file.assetPath {
            guard file.downloaded, let url = AssetPath.absolute(relative, home: URL(filePath: NSHomeDirectory())),
                url.lastPathComponent == file.name, FileManager.default.fileExists(atPath: url.path)
            else { return nil }
            return url
        }
        guard !file.name.isEmpty, file.name != ".", !file.name.contains("/"), !file.name.contains(".."),
            !file.name.utf8.contains(0)
        else { return nil }
        let url = media.appendingPathComponent(file.name)
        // Only system-managed HLS packages above may be directories. Never
        // accept a folder as an individual movie for playback or removal.
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), !directory.boolValue else {
            return nil
        }
        return url
    }

    static func mediaDirectory() throws -> URL {
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        var folder = media
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return folder
    }

    static func read(_ url: URL, limit: Int = 2 << 20) throws -> Data {
        let allowed = url.startAccessingSecurityScopedResource()
        defer { if allowed { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= limit else { throw MediaError.tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw MediaError.tooLarge }
        return data
    }

    static func copyMovie(_ source: URL, to target: URL) throws {
        guard source.isFileURL, target.isFileURL else { throw MediaError.badAddress }
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordination: NSError?
        var copyError: Error?
        coordinator.coordinate(readingItemAt: source, options: .withoutChanges, error: &coordination) { location in
            do {
                try Task.checkCancellation()
                let values = try location.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else {
                    throw MediaError.message("请选择单个视频文件或多集视频。")
                }
                try FileManager.default.copyItem(at: location, to: target)
                try Task.checkCancellation()
            } catch { copyError = error }
        }
        if let coordination { throw coordination }
        if let copyError { throw copyError }
    }

    static func importMovie(
        _ source: URL, progress: (@Sendable (Double) async -> Void)? = nil
    ) async throws -> SavedFile {
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let hasAccess = source.startAccessingSecurityScopedResource()
            defer { if hasAccess { source.stopAccessingSecurityScopedResource() } }
            let ext = source.pathExtension.lowercased()
            let suffix =
                !ext.isEmpty && ext.count < 10 && ext.allSatisfy({ $0.isLetter || $0.isNumber }) ? ext : "mp4"
            guard source.isFileURL, !["m3u8", "m3u"].contains(suffix) else {
                throw MediaError.message("请选择视频文件。HLS 请使用播放网址。")
            }
            let matroska = suffix == "mkv"
            let target = try mediaDirectory().appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(matroska ? "mp4" : suffix)
            do {
                if matroska {
                    let staging = FileManager.default.temporaryDirectory
                        .appendingPathComponent(UUID().uuidString).appendingPathExtension("mkv")
                    defer { try? FileManager.default.removeItem(at: staging) }
                    try copyMovie(source, to: staging)
                    try await MatroskaRemux.convert(staging, to: target, progress: progress)
                } else {
                    try copyMovie(source, to: target)
                }
                try Task.checkCancellation()
                guard try await AVURLAsset(url: target).load(.isPlayable) else {
                    throw MediaError.message("系统不支持播放此文件，请使用兼容的 MP4 或 MOV。")
                }
                let bytes = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                return SavedFile(
                    name: target.lastPathComponent, displayName: source.lastPathComponent, bytes: Int64(bytes),
                    downloaded: false)
            } catch {
                try? FileManager.default.removeItem(at: target)
                if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
                    throw MediaError.message("本机空间不足。请在“媒体库 → 本地媒体 → 管理空间”移除不需要的副本，再重新导入。")
                }
                throw error
            }
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}

struct InstalledRule: Codable, Identifiable, Sendable {
    var rule: SourceRule
    var enabled: Bool
    var previous: SourceRule?
    var id: String { rule.id }
}

@MainActor @Observable
final class RuleStore {
    private(set) var rules: [InstalledRule] = []
    private(set) var loadError: String?
    var enabled: [SourceRule] { rules.filter(\.enabled).map(\.rule).filter(\.canExecute) }
    var automaticMatching: Bool {
        didSet { defaults.set(automaticMatching, forKey: "automaticSourceMatching") }
    }
    #if os(macOS)
    // A race before every first frame remains opt-in. Recovery only starts
    // when buffered playback has actually stopped advancing.
    var macCompareSources: Bool {
        didSet { defaults.set(macCompareSources, forKey: "macCompareSources") }
    }
    var macPreviewsAllowed: Bool { automaticMatching && macCompareSources }
    var macAutoRecovery: Bool {
        didSet { defaults.set(macAutoRecovery, forKey: "macAutoRecovery") }
    }
    var macRecoveryAllowed: Bool { automaticMatching && macAutoRecovery }
    #endif
    private(set) var lastSuccessfulID: String?

    private let file: URL
    private let defaults: UserDefaults
    init(file: URL = LocalFiles.rules, defaults: UserDefaults = .kazumi) {
        self.file = file
        self.defaults = defaults
        automaticMatching = defaults.playbackEnabled("automaticSourceMatching")
        #if os(macOS)
        macCompareSources = defaults.bool(forKey: "macCompareSources")
        // Respect an explicit opt-out made with the old combined toggle.
        macAutoRecovery = defaults.playbackEnabled(
            defaults.object(forKey: "macAutoRecovery") == nil ? "macCompareSources" : "macAutoRecovery")
        if defaults.object(forKey: "macAutoRecovery") == nil {
            defaults.set(macAutoRecovery, forKey: "macAutoRecovery")
        }
        #endif
        lastSuccessfulID = defaults.string(forKey: "lastSuccessfulSource")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let loaded = try JSONDecoder().decode([InstalledRule].self, from: Data(contentsOf: file))
            guard loaded.unique().count == loaded.count,
                loaded.allSatisfy({ $0.previous == nil || $0.previous?.id == $0.id })
            else {
                throw MediaError.unexpectedData
            }
            rules = loaded.map { item in
                var copy = item
                copy.enabled = item.enabled && item.rule.canExecute
                return copy
            }
        } catch { loadError = "规则文件读取失败，已保留原文件。" }
    }

    func rememberSuccess(_ rule: SourceRule) {
        guard rule.id != lastSuccessfulID, enabled.contains(rule) else { return }
        lastSuccessfulID = rule.id
        defaults.set(rule.id, forKey: "lastSuccessfulSource")
    }

    func install(_ incoming: [SourceRule], replacing oldID: String? = nil) throws {
        var next = rules
        guard !incoming.isEmpty, incoming.unique().count == incoming.count else {
            throw MediaError.message("请选择没有同名冲突的规则。")
        }
        if let oldID {
            guard incoming.count == 1, let changed = incoming.first else {
                throw MediaError.message("编辑时只能保存一条规则。")
            }
            if changed.id != oldID && next.contains(where: { $0.id == changed.id }) {
                throw MediaError.message("已有同名规则。请另取一个名称，或从原规则进入编辑。")
            }
        }
        for item in incoming {
            let active = item.canExecute && !item.deprecated
            if let index = next.firstIndex(where: { $0.id == item.id }) {
                let old = next[index]
                guard old.rule != item else { continue }
                let sameHosts = Set(old.rule.targets) == Set(item.targets)
                next[index] = InstalledRule(
                    rule: item, enabled: old.enabled && active && sameHosts, previous: old.rule)
            } else {
                next.append(InstalledRule(rule: item, enabled: active))
            }
        }
        try save(next)
    }
    func restore(_ id: String) throws {
        var next = rules
        guard let index = next.firstIndex(where: { $0.id == id }), let previous = next[index].previous else {
            throw MediaError.message("没有可恢复的旧版本。")
        }
        let old = next[index]
        let enabled =
            old.enabled && !previous.deprecated && previous.canExecute
            && Set(old.rule.targets) == Set(previous.targets)
        next[index] = InstalledRule(rule: previous, enabled: enabled, previous: old.rule)
        try save(next)
    }
    func enable(_ id: String, _ enabled: Bool) throws {
        var next = rules
        guard let i = next.firstIndex(where: { $0.id == id }) else { return }
        if enabled && !next[i].rule.canExecute { throw MediaError.badAddress }
        next[i].enabled = enabled
        try save(next)
    }
    func remove(_ id: String) throws { try save(rules.filter { $0.id != id }) }
    func recover() throws {
        guard loadError != nil else { return }
        let preserved = file.deletingLastPathComponent().appendingPathComponent(
            "sources-" + UUID().uuidString + ".bak")
        try FileManager.default.moveItem(at: file, to: preserved)
        loadError = nil
        rules = []
    }
    func move(_ from: IndexSet, _ to: Int) throws {
        var next = rules
        next.move(fromOffsets: from, toOffset: to)
        try save(next)
    }
    private func save(_ next: [InstalledRule]) throws {
        guard loadError == nil else { throw MediaError.message("请先恢复损坏的规则文件。") }
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(
            to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        rules = next
        Task { await RuleConnections.shared.clear() }
    }
}
