import CoreGraphics
import MediaPlayer
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The system can request different sizes on a background queue. Keep only an
/// immutable poster crop in the callback and never access a player or network.
struct NowPlayingCover: Sendable {
    private let source: CGImage

    init?(_ image: CGImage) {
        let side = min(image.width, image.height)
        guard side > 0,
            let crop = image.cropping(
                to: CGRect(
                    x: (image.width - side) / 2, y: (image.height - side) / 3, width: side, height: side))
        else { return nil }
        source = crop
    }

    var size: CGSize { CGSize(width: source.width, height: source.height) }

    #if os(iOS)
    func image(at target: CGSize) -> UIImage { UIImage(cgImage: rendered(at: target)) }
    #else
    func image(at target: CGSize) -> NSImage { NSImage(cgImage: rendered(at: target), size: .zero) }
    #endif

    private func rendered(at target: CGSize) -> CGImage {
        guard target.width.isFinite, target.height.isFinite, target.width >= 1, target.height >= 1,
            target.width <= size.width, target.height <= size.height, target != size
        else {
            return source
        }
        let width = Int(target.width.rounded())
        let height = Int(target.height.rounded())
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return source
        }
        let side = max(width, height)
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: (width - side) / 2, y: (height - side) / 2, width: side, height: side))
        return context.makeImage() ?? source
    }

    @MainActor func artwork() -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: size) { @Sendable target in self.image(at: target) }
    }
}
