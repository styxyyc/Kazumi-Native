import Foundation
import KazumiCore

enum OverlayKind: String, Sendable, Codable, Identifiable, CaseIterable {
    case subtitle, comments
    var id: String { rawValue }
    var label: String { self == .subtitle ? "字幕" : "弹幕" }
    var limit: Int { (self == .subtitle ? 6 : 12) << 20 }
    var offsetLimit: Double { self == .subtitle ? 60 : 120 }
}

struct OverlayKey: Hashable, Sendable {
    let show: Int
    let episode: Int
    let kind: OverlayKind
}

struct OverlayInfo: Sendable, Codable, Equatable {
    let id: UUID
    let encoding: SubtitleEncoding
    var offset: Double
    var enabled: Bool
}

enum ImportedText: Sendable {
    case subtitle(SubtitleTrack)
    case comments(BulletTrack)

    init(_ data: Data, kind: OverlayKind, encoding: SubtitleEncoding) throws {
        switch kind {
        case .subtitle: self = .subtitle(try SubtitleTrack(data: data, encoding: encoding))
        case .comments: self = .comments(try BulletTrack(data: data))
        }
    }
}

/// A small per-episode manifest identifies an immutable file. Swapping attachments is atomic,
/// and changing a delay never rewrites a multi-megabyte subtitle or comments file.
actor OverlayFiles {
    static let shared = OverlayFiles(root: LocalFiles.root.appending(path: "Overlays", directoryHint: .isDirectory))
    private let root: URL
    init(root: URL) { self.root = root }

    private func pointer(_ key: OverlayKey) throws -> URL {
        guard key.show != 0, (1...100_000).contains(key.episode) else { throw MediaError.unexpectedData }
        let file = "\(key.show)_\(key.episode)_\(key.kind.rawValue).json"
        return root.appendingPathComponent(file)
    }

    private func content(_ info: OverlayInfo) -> URL {
        root.appendingPathComponent(info.id.uuidString).appendingPathExtension("data")
    }

    private func metadata(_ key: OverlayKey) throws -> OverlayInfo? {
        let file = try pointer(key)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let data = try LocalFiles.read(file, limit: 4096)
        let value = try JSONDecoder().decode(OverlayInfo.self, from: data)
        guard value.offset.isFinite, abs(value.offset) <= key.kind.offsetLimit else {
            throw MediaError.unexpectedData
        }
        return value
    }

    private func write(_ info: OverlayInfo, at key: OverlayKey) throws {
        try JSONEncoder().encode(info).write(
            to: pointer(key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func load(_ key: OverlayKey) throws -> (OverlayInfo, ImportedText)? {
        guard let info = try metadata(key) else { return nil }
        let data = try LocalFiles.read(content(info), limit: key.kind.limit)
        let result = try ImportedText(data, kind: key.kind, encoding: info.encoding)
        return (info, result)
    }

    /// Keep only this episode's validated bytes while its video is copied.
    struct PreparedSubtitle: Sendable {
        let key: OverlayKey
        fileprivate let data: Data
        fileprivate let info: OverlayInfo
    }

    private func requireEmptySubtitle(_ key: OverlayKey) throws {
        guard try metadata(key) == nil else {
            throw MediaError.message("第 \(key.episode) 集已有字幕。请在导入列表中取消该集的字幕选择。")
        }
    }

    func prepareSubtitle(_ url: URL, at key: OverlayKey) throws -> PreparedSubtitle {
        guard key.kind == .subtitle, url.isFileURL else { throw MediaError.badAddress }
        try requireEmptySubtitle(key)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var error: NSError?
        var result: Result<Data, Error>?
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { location in
            result = Result {
                try Task.checkCancellation()
                let info = try location.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey,
                ])
                guard info.isRegularFile == true, info.isSymbolicLink != true, info.isAliasFile != true else {
                    throw MediaError.badAddress
                }
                return try LocalFiles.read(location, limit: key.kind.limit)
            }
        }
        do {
            try Task.checkCancellation()
            if let error { throw error }
            guard let result else { throw MediaError.unexpectedData }
            let data = try result.get()
            let info = try install(data, at: key, encoding: .automatic, remember: false).0
            return PreparedSubtitle(key: key, data: data, info: info)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MediaError.message("无法导入“\(url.lastPathComponent)”。\(readableError(error)) 可取消这份字幕后重试。")
        }
    }

    func importSubtitle(_ subtitle: PreparedSubtitle) throws -> UUID {
        try Task.checkCancellation()
        // Another import may have attached a track while the video was being copied.
        try requireEmptySubtitle(subtitle.key)
        try persist(subtitle.data, at: subtitle.key, info: subtitle.info, replacing: nil)
        return subtitle.info.id
    }

    func install(
        _ data: Data, at key: OverlayKey, encoding: SubtitleEncoding, remember: Bool
    ) throws -> (OverlayInfo, ImportedText) {
        let track = try ImportedText(data, kind: key.kind, encoding: encoding)
        let next = OverlayInfo(id: UUID(), encoding: encoding, offset: 0, enabled: true)
        if remember {
            try Task.checkCancellation()
            try persist(data, at: key, info: next, replacing: try? metadata(key))
        }
        return (next, track)
    }

    private func persist(
        _ data: Data, at key: OverlayKey, info next: OverlayInfo, replacing old: OverlayInfo?
    ) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var directory = root
        var settings = URLResourceValues()
        settings.isExcludedFromBackup = true
        try directory.setResourceValues(settings)
        let file = content(next)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        do { try write(next, at: key) } catch { try? FileManager.default.removeItem(at: file); throw error }
        if let old { try? FileManager.default.removeItem(at: content(old)) }
    }

    func update(_ info: OverlayInfo, at key: OverlayKey) throws {
        guard info.offset.isFinite, abs(info.offset) <= key.kind.offsetLimit else {
            throw MediaError.unexpectedData
        }
        guard let old = try metadata(key), old.id == info.id, old.encoding == info.encoding, info != old else {
            return
        }
        try write(info, at: key)
    }

    func remove(_ key: OverlayKey, id: UUID) throws {
        guard let info = try metadata(key), info.id == id else { return }
        try FileManager.default.removeItem(at: pointer(key))
        try? FileManager.default.removeItem(at: content(info))
    }

    func usage() throws -> Int64 {
        guard FileManager.default.fileExists(atPath: root.path) else { return 0 }
        let files = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.fileSizeKey])
        return try files.reduce(0) { $0 + Int64(try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
    }

    func removeAll() throws {
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        try FileManager.default.removeItem(at: root)
    }
}
