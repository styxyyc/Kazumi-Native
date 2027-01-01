import Foundation
import KazumiCore

@MainActor
final class LibraryPersistence {
    private let disk: LibraryDisk
    private var revision = 0
    private(set) var blocked = false
    private var unsaved = false
    private var writer: Task<Void, Never>?

    init(file: URL, library: inout MediaLibrary) {
        disk = LibraryDisk(file: file)
        do { library = try LibraryDisk.load(file) } catch { blocked = true }
    }

    // Reserve before launching a task. Executor scheduling must never assign write order.
    struct Write {
        fileprivate let revision: Int
        fileprivate let disk: LibraryDisk
        fileprivate let value: MediaLibrary

        func save() async throws { try await disk.save(value, revision: revision) }
    }

    func prepare(_ value: MediaLibrary) throws -> Write {
        guard !blocked else { throw MediaError.message("媒体库无法保存，请先恢复数据。") }
        revision += 1
        return Write(revision: revision, disk: disk, value: value)
    }

    func current(_ write: Write) -> Bool { revision == write.revision }

    func enqueue(_ value: MediaLibrary, report: @escaping @MainActor (String) -> Void) {
        guard let write = try? prepare(value) else {
            unsaved = true
            report("媒体库读取异常，已暂停写入以保护原文件。")
            return
        }
        // Keep the last reserved snapshot alive even if the screen closes.
        writer?.cancel()
        writer = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do { try await write.save() } catch {
                guard !Task.isCancelled, self?.current(write) == true else { return }
                report("媒体库保存失败。\(readableError(error))")
            }
        }
    }

    #if os(macOS)
    func flush(_ latest: () -> MediaLibrary) async throws {
        guard !unsaved else { throw MediaError.message("无法读取原媒体库，已保留原文件。本次修改尚未保存。") }
        guard !blocked, revision > 0 else { return }
        while true {
            let write = try prepare(latest())
            try await write.save()
            if current(write) { return }
        }
    }
    #endif
}
