import AVFoundation
import CryptoKit
import ImageIO
import KazumiCore
import UniformTypeIdentifiers

/// Restrict extraction to local copies. Decoding a long series all at once can exhaust the hardware decoder.
actor MovieFrames {
    static let shared = MovieFrames()
    private var files: CacheFiles
    private var folder: URL { files.folder }
    private var inFlight: [String: Task<CGImage?, Never>] = [:]
    private var previous: Task<Void, Never>?
    private let memory = NSCache<NSString, Frame>()
    private final class Frame {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    init(folder: URL = LocalFiles.cache.appending(path: "EpisodeFrames", directoryHint: .isDirectory)) {
        files = CacheFiles(folder: folder, suffix: "jpg", count: 1_200, bytes: 64 << 20)
        memory.totalCostLimit = 18 << 20
    }

    private func key(_ file: SavedFile) -> String {
        let unique = file.name + "-" + file.added.timeIntervalSince1970.description
        return SHA256.hash(data: Data(unique.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func cacheURL(_ key: String) -> URL { folder.appendingPathComponent(key + ".jpg") }

    func frame(for file: SavedFile) async -> CGImage? {
        guard let source = LocalFiles.location(file) else { return nil }
        let id = key(file)
        if let image = memory.object(forKey: id as NSString) { return image.image }
        if let existing = inFlight[id] { return await existing.value }
        let prior = previous
        let task = Task<CGImage?, Never>(priority: .utility) {
            let cacheFile = cacheURL(id)
            if FileManager.default.fileExists(atPath: cacheFile.path),
                let decoder = CGImageSourceCreateWithURL(cacheFile as CFURL, nil),
                let image = CGImageSourceCreateImageAtIndex(
                    decoder, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            {
                return image
            }
            _ = await prior?.value
            guard !Task.isCancelled else { return nil }
            let asset = AVURLAsset(url: source)
            guard let time = try? await asset.load(.duration), time.seconds.isFinite, time.seconds > 0 else {
                return nil
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 320)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
            let position = CMTime(seconds: min(200, time.seconds * 0.18), preferredTimescale: 600)
            guard let frame = try? await generator.image(at: position).image, !Task.isCancelled else { return nil }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let output = CGImageDestinationCreateWithURL(
                cacheFile as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
            {
                CGImageDestinationAddImage(
                    output, frame, [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary)
                if CGImageDestinationFinalize(output) { files.didStore(cacheFile) }
            }
            return frame
        }
        inFlight[id] = task
        previous = Task { _ = await task.value }
        let value = await task.value
        guard !task.isCancelled else { return nil }
        inFlight[id] = nil
        if let value {
            memory.setObject(Frame(value), forKey: id as NSString, cost: value.bytesPerRow * value.height)
        }
        return value
    }

    func remove(_ file: SavedFile) {
        let id = key(file)
        inFlight.removeValue(forKey: id)?.cancel()
        memory.removeObject(forKey: id as NSString)
        try? FileManager.default.removeItem(at: cacheURL(id))
    }

    func diskUsage() throws -> Int64 { try files.usage() }

    @discardableResult func clear() -> Bool {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        memory.removeAllObjects()
        return files.clear()
    }
}
