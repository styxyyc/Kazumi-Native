import Foundation
import KazumiCore

extension AppModel {
    func ensureNotPlaying(_ files: [SavedFile]) throws {
        guard let playback, !files.isEmpty else { return }
        let active = Set(playback.tracks.filter { $0.url.isFileURL }.map { $0.url.standardizedFileURL })
        guard
            !files.contains(where: { file in
                LocalFiles.location(file).map { active.contains($0.standardizedFileURL) } ?? false
            })
        else { throw MediaError.message("请先关闭正在使用这些视频的播放器。") }
    }

    /// Save one complete library change before touching any file. A stale preview,
    /// a concurrent change or a disk error leaves the corresponding copies intact.
    func removeCopies(
        _ selection: Set<MediaCopy>,
        erase: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) async throws {
        try await MovieAttachment.remove(
            selection, erase: erase, current: { library }, publish: { library = $0 },
            check: ensureNotPlaying, replace: replaceLibrary, persist: persist)
    }
}
