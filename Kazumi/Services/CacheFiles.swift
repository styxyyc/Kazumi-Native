import Foundation

/// Each cache is owned by one actor. Keep the free budget conservative so that
/// normal writes don't enumerate a season's thumbnails every time.
struct CacheFiles: Sendable {
    let folder: URL
    let suffix: String
    let countLimit: Int
    let byteLimit: Int64
    private var freeCount = 0
    private var freeBytes: Int64 = 0

    init(folder: URL, suffix: String, count: Int, bytes: Int64) {
        self.folder = folder
        self.suffix = suffix
        countLimit = count
        byteLimit = bytes
    }

    private struct Entry {
        let url: URL
        let date: Date
        let bytes: Int64
    }

    private static let keys: Set<URLResourceKey> = [
        .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
    ]

    private static func entry(_ url: URL) throws -> Entry? {
        let meta = try url.resourceValues(forKeys: keys)
        guard meta.isRegularFile == true, meta.isSymbolicLink != true, let size = meta.fileSize else { return nil }
        return Entry(url: url, date: meta.contentModificationDate ?? .distantPast, bytes: Int64(size))
    }

    static func bytes(at file: URL) throws -> Int64 {
        guard FileManager.default.fileExists(atPath: file.path) else { return 0 }
        return try entry(file)?.bytes ?? 0
    }

    private func entries() throws -> [Entry] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: folder.path) else { return [] }
        let meta = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard meta.isDirectory == true, meta.isSymbolicLink != true else {
            throw CocoaError(.fileReadUnknown)
        }
        let files = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(Self.keys))
        return try files.filter { $0.pathExtension == suffix }.compactMap(Self.entry)
    }

    func usage() throws -> Int64 { try entries().reduce(0) { $0 + $1.bytes } }

    mutating func didStore(_ file: URL) {
        do {
            guard file.isFileURL, file.pathExtension == suffix,
                file.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL,
                let saved = try Self.entry(file)
            else { return }
            if saved.bytes > byteLimit || countLimit <= 0 {
                try FileManager.default.removeItem(at: file)
                return
            }
            if freeCount > 0 && saved.bytes <= freeBytes {
                freeCount -= 1
                freeBytes -= saved.bytes
                return
            }
            let all = try entries().sorted { a, b in
                if a.url.lastPathComponent == saved.url.lastPathComponent { return false }
                if b.url.lastPathComponent == saved.url.lastPathComponent { return true }
                return a.date < b.date
            }
            var bytes = all.reduce(Int64.zero) { $0 + $1.bytes }
            var count = all.count
            if count > countLimit || bytes > byteLimit {
                // Trim to 90% once full to amortize index scans. A single item
                // within the budget is always eligible, even if it uses 100%.
                let target = max(1, countLimit * 9 / 10)
                let targetBytes = min(byteLimit, max(saved.bytes, byteLimit * 9 / 10))
                for old in all {
                    guard count > target || bytes > targetBytes else { break }
                    try FileManager.default.removeItem(at: old.url)
                    count -= 1
                    bytes -= old.bytes
                }
            }
            freeCount = countLimit - count
            freeBytes = byteLimit - bytes
        } catch {
            // A purged or temporarily inaccessible cache can't prevent playback.
            freeCount = 0
            freeBytes = 0
        }
    }

    @discardableResult mutating func clear(prefix: String = "") -> Bool {
        freeCount = 0
        freeBytes = 0
        guard let all = try? entries() else { return false }
        var success = true
        for item in all where item.url.lastPathComponent.hasPrefix(prefix) {
            do { try FileManager.default.removeItem(at: item.url) } catch { success = false }
        }
        return success
    }
}

extension URLCache {
    /// In-memory entries disappear before pending disk writes finish. During
    /// that interval a read can repopulate memory with the old response.
    @MainActor func clearAndAwaitDiskUsage() async {
        let capacity = diskCapacity
        let previous = currentDiskUsage
        if capacity > 0 { diskCapacity = 0 }
        defer { if capacity > 0 { diskCapacity = capacity } }
        removeAllCachedResponses()
        guard capacity > 0, previous > 0 else { return }

        // A small persistent index can remain. Wait for the reported size to
        // settle, with a bounded wait even if the cache was already empty.
        var last = previous
        let delays = [120, 240, 460, 800, 1_200, 1_600]
        for (index, delay) in delays.enumerated() {
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            let now = currentDiskUsage
            if now < previous && now == last { break }
            // Flush entries that were still being committed at the first pass.
            if index == 2 && now >= previous { removeAllCachedResponses() }
            last = now
        }
    }
}
