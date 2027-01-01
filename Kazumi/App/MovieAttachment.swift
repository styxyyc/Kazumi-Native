import Foundation
import KazumiCore

/// Read fresh state after every suspension. No inout access crosses a disk write.
@MainActor enum MovieAttachment {
    static func commit(
        frames: MovieFrames = .shared, _ files: [Int: SavedFile], to show: Show, replacing: [Int: SavedFile],
        persistence: LibraryPersistence, current: () -> MediaLibrary, publish: (MediaLibrary) -> Void,
        check: ([SavedFile]) throws -> Void, persist: () -> Void
    ) async throws {
        var library = current()
        let previous = library.entries[show.id]
        guard !files.isEmpty, files.keys.allSatisfy({ (1...100_000).contains($0) }) else {
            throw MediaError.message("无效的分集编号。")
        }
        guard files.keys.allSatisfy({ previous?.files[$0] == replacing[$0] }) else {
            throw MediaError.message("这集已有关联文件，请先在本地媒体中核对。")
        }
        let replaced = files.compactMap { number, next -> SavedFile? in
            guard let old = previous?.files[number], old.storageKey != next.storageKey else { return nil }
            return old
        }
        try check(replaced)
        library.edit(show) { entry in
            if entry.show.isPersonal {
                entry.show.episodeCount = max(entry.show.episodeCount ?? 0, files.keys.max() ?? 0)
            }
            for (n, file) in files {
                entry.files[n] = file
                entry.remember(.file, episode: n)
            }
        }
        publish(library)
        let write = try persistence.prepare(library)
        do {
            try await write.save()
        } catch {
            library = current()
            if persistence.current(write) {
                library.entries[show.id] = previous
            } else {
                library.edit(show) { item in
                    for (n, file) in files where item.files[n] == file {
                        item.files[n] = previous?.files[n]
                        item.sourceChoices?[n] = previous?.sourceChoices?[n]
                    }
                }
            }
            publish(library)
            if !persistence.current(write) { persist() }
            throw error
        }
        for old in current().unreferencedFiles(replaced) {
            if let location = LocalFiles.location(old) {
                // Association is committed. Cleanup failure cannot roll it back.
                try? FileManager.default.removeItem(at: location)
                await frames.remove(old)
            }
        }
    }

    static func remove(
        frames: MovieFrames = .shared, _ selection: Set<MediaCopy>, erase: @escaping @Sendable (URL) throws -> Void,
        current: () -> MediaLibrary, publish: (MediaLibrary) -> Void, check: ([SavedFile]) throws -> Void,
        replace: (MediaLibrary) async throws -> Void, persist: () -> Void
    ) async throws {
        let previous = current()
        let plan = try MediaRemoval(current: previous, selection: selection)
        try check(plan.files)
        try await replace(plan.library)

        // Failed removals are associated again so they remain discoverable.
        // Never overwrite an episode that was replaced in the meantime.
        let failed = await Self.removeLocalFiles(plan.files, frames: frames, erase: erase)
        guard !failed.isEmpty else { return }
        var library = current()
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
        publish(library)
        persist()
        throw MediaError.message("有 \(failed.count) 个视频无法移除，请稍后再试。")
    }

    @concurrent private static func removeLocalFiles(
        _ files: [SavedFile], frames: MovieFrames,
        erase: @Sendable (URL) throws -> Void
    ) async -> Set<String> {
        var failed = Set<String>()
        for file in files {
            do {
                if let url = LocalFiles.location(file) { try erase(url) }
                await frames.remove(file)
            } catch {
                if LocalFiles.location(file) != nil { failed.insert(file.storageKey) }
            }
        }
        return failed
    }
}
