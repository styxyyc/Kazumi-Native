import CoreGraphics
import Foundation
import ImageIO
import KazumiCore
import UniformTypeIdentifiers
import Vision

enum ScreenshotReader {
    static let limit = 25 << 20

    /// Build a fresh JPEG from a rendered thumbnail. Do not copy EXIF, GPS, file names, or original data.
    @concurrent static func prepare(_ data: Data) async throws -> Data {
        guard data.count <= limit else { throw MediaError.tooLarge }
        guard
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int,
            let height = info[kCGImagePropertyPixelHeight] as? Int,
            (16...32000).contains(width), (16...32000).contains(height), width * height <= 100_000_000
        else {
            throw MediaError.message("无法读取这张图片，请选择一张普通截图。")
        }
        let options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: 1280,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        try Task.checkCancellation()
        let result = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
            let target = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil)
        else {
            throw MediaError.message("图片格式不受支持。")
        }
        CGImageDestinationAddImage(
            target, image, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw MediaError.unexpectedData }
        guard result.length <= 2 << 20 else { throw MediaError.tooLarge }
        return result as Data
    }

    @concurrent static func fromFile(_ url: URL) async throws -> Data {
        try await prepare(LocalFiles.read(url, limit: limit))
    }

    @concurrent static func suggestions(_ jpeg: Data) async throws -> [String] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.minimumTextHeightFraction = 0.018
        request.automaticallyDetectsLanguage = true
        let languages = ["zh-Hans", "zh-Hant", "ja-JP", "en-US"].map { Locale.Language(identifier: $0) }
        let supported = request.supportedRecognitionLanguages
        let preferred = languages.filter(supported.contains)
        if !preferred.isEmpty { request.recognitionLanguages = preferred }
        let text = try await request.perform(on: jpeg)
        try Task.checkCancellation()
        var unique = Set<String>()
        let candidates = text.sorted { $0.boundingBox.height > $1.boundingBox.height }.compactMap {
            row -> String? in
            guard let match = row.topCandidates(1).first, match.confidence > 0.2,
                let title = match.string.nonEmpty, (2...150).contains(title.count),
                title.contains(where: { $0.isLetter }), unique.insert(title.lowercased()).inserted
            else { return nil }
            return title
        }
        return Array(candidates.prefix(15))
    }
}
