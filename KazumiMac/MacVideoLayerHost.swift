import AVFoundation
import QuartzCore

/// The prepared player and its decoded layer move together. The host belongs
/// to the window; the video belongs to the engine, even across a view rebuild.
@MainActor
final class MacVideoLayerHost {
    private(set) var video: AVPlayerLayer?
    private weak var container: CALayer?

    @discardableResult
    func display(_ next: AVPlayerLayer, player: AVPlayer, in container: CALayer, fill: Bool) -> Bool {
        let replaced = video !== next
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if replaced { detach() }
        self.container = container
        video = next
        if next.player !== player { next.player = player }
        if next.superlayer !== container { container.addSublayer(next) }
        next.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        next.frame = container.bounds
        return replaced
    }

    func layout() {
        guard let video, let container, video.superlayer === container else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.frame = container.bounds
        CATransaction.commit()
    }

    func detach() {
        if let container, video?.superlayer === container { video?.removeFromSuperlayer() }
        video = nil
        container = nil
    }
}
