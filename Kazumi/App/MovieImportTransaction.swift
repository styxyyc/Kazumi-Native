import Foundation
import KazumiCore
import SwiftUI

@MainActor enum MovieImportTransaction {
    static func run(
        _ urls: [URL], to show: Show, from start: Int, occupied: Set<Int>,
        folder: FolderSelection? = nil, storage: OverlayFiles = .shared,
        confirmTracks: LocalFiles.ConfirmTracks? = nil,
        progress: ((Int) -> Void)? = nil, copying: ((_ copy: Progress, _ matroska: Bool) -> Void)? = nil,
        preparing: (@MainActor @Sendable (Double) -> Void)? = nil,
        commit: ([Int: SavedFile]) async throws -> Void
    ) async throws {
        guard !urls.isEmpty else { throw MediaError.message("请选择要导入的视频。") }
        let order: FolderSelection.Order?
        if let folder {
            guard Set(urls) == folder.selected, urls.count == folder.selected.count else {
                throw MediaError.message("所选的视频有变化，请重新确认。")
            }
            let taken = occupied
            let result = folder.order(from: start, occupied: taken)
            if let issue = result.issue { throw MediaError.message(issue) }
            guard result.numbers.count == urls.count else { throw MediaError.unexpectedData }
            order = result
        } else if (1...100_000).contains(start), urls.count <= 100_001 - start {
            order = nil
        } else {
            throw MediaError.message("无法导入这些集数。")
        }
        var added: [Int: SavedFile] = [:]
        var tracks: [OverlayKey: UUID] = [:]
        // Child file URLs depend on the folder picker's access for the entire operation.
        defer { withExtendedLifetime(folder) {} }
        do {
            for (index, url) in urls.sorted(by: MovieFolder.before).enumerated() {
                try Task.checkCancellation()
                let number = order?.numbers[url] ?? (start + index)
                var subtitle: OverlayFiles.PreparedSubtitle?
                if let caption = folder?.subtitles[url] {
                    let key = OverlayKey(show: show.id, episode: number, kind: .subtitle)
                    subtitle = try await storage.prepareSubtitle(caption, at: key)
                    try Task.checkCancellation()
                }
                let copy = Progress(totalUnitCount: -1)
                copying?(copy, url.pathExtension.lowercased() == "mkv")
                added[number] = try await LocalFiles.importMovie(
                    url, confirmTracks: confirmTracks, copyProgress: copy,
                    progress: { value in await preparing?(value) })
                if let subtitle {
                    tracks[subtitle.key] = try await storage.importSubtitle(subtitle)
                }
                progress?(index + 1)
            }
            try Task.checkCancellation()
            try await commit(added)
        } catch {
            // Rollback is best effort. Preserve the original import failure.
            for (key, id) in tracks { try? await storage.remove(key, id: id) }
            for file in added.values {
                if let url = LocalFiles.location(file) { try? FileManager.default.removeItem(at: url) }
            }
            throw error
        }
    }
}
