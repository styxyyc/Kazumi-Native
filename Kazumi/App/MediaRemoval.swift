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
        let previous = library
        let plan = try MediaRemoval(current: previous, selection: selection)
        try ensureNotPlaying(plan.files)
        try await replaceLibrary(plan.library)

        // Failed removals are associated again so they remain discoverable.
        // Never overwrite an episode that was replaced in the meantime.
        let failed = await Self.removeLocalFiles(plan.files, erase: erase)
        guard !failed.isEmpty else { return }
        for (id, items) in Dictionary(grouping: selection, by: \.showID) {
            guard let original = previous.entries[id] else { continue }
            guard items.contains(where: { failed.contains($0.file.storageKey) }) else { continue }
            if plan.library.entries[id] != nil && library.entries[id] == nil { continue }
            var entry = library.entries[id] ?? original
            if library.entries[id] == nil {
                entry.files.removeAll()
                entry.sourceChoices = nil
            }
            for item in items where failed.contains(item.file.storageKey) && entry.files[item.episode] == nil {
                entry.files[item.episode] = item.file
                if let choice = original.sourceChoices?[item.episode] {
                    entry.remember(choice, episode: item.episode)
                }
            }
            library.entries[id] = entry.isEmpty ? nil : entry
        }
        persist()
        throw MediaError.message("有 \(failed.count) 个视频无法移除，请稍后再试。")
    }

    @concurrent private static func removeLocalFiles(
        _ files: [SavedFile],
        erase: @Sendable (URL) throws -> Void
    ) async -> Set<String> {
        var failed = Set<String>()
        for file in files {
            do {
                if let url = LocalFiles.location(file) { try erase(url) }
                await MovieFrames.shared.remove(file)
            } catch {
                if LocalFiles.location(file) != nil { failed.insert(file.storageKey) }
            }
        }
        return failed
    }
}
