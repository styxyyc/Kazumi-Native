import AVKit
import MetalKit

enum SDRDisplayState: Equatable {
    case original, captions, external, limited, noScale
    case enhanced(source: CGSize, surface: CGSize)
    #if os(macOS)
    case anime4K(source: CGSize, surface: CGSize)
    #endif
}

/// Own one mount per native video host. The host remains responsible for its
/// AVPlayerLayer and the decision to enable this optional display path.
@MainActor
final class SDRVideoMount {
    #if os(macOS)
    typealias Host = NSView
    #else
    typealias Host = UIView
    #endif

    var onDisplayChange: ((SDRDisplayState) -> Void)?
    private var overlay: SDRVideoOverlay?
    private weak var host: Host?
    private weak var player: AVPlayer?
    private weak var video: AVPlayerLayer?
    private weak var item: AVPlayerItem?
    private weak var picture: AVPictureInPictureController?
    private var source: SDRVideoSource?
    private var requestedAlgorithm: SDRVideoOverlay.Algorithm = .bicubic
    private var pending: Task<Void, Never>?
    private var revision = 0

    init(overlay: SDRVideoOverlay? = nil) {
        self.overlay = overlay
    }

    /// Call after installing the native layer. Repeated layout passes update
    /// cropping without restarting the feed. A nil source selects native video.
    func display(
        in host: Host, video: AVPlayerLayer, source: SDRVideoSource?, picture: AVPictureInPictureController?,
        algorithm: SDRVideoOverlay.Algorithm = .bicubic
    ) {
        guard let source, let player = video.player, let item = player.currentItem,
            item.status == .readyToPlay, item.videoComposition == nil,
            video.videoGravity == .resizeAspect || video.videoGravity == .resizeAspectFill,
            let parent = video.superlayer, parent === host.layer
        else { remove(); return }

        if self.host === host, self.player === player, self.video === video,
            self.item === item, self.source == source, self.picture === picture, requestedAlgorithm == algorithm
        {
            overlay?.fill = video.videoGravity == .resizeAspectFill
            return
        }

        // A filter change invalidates pending compilation and in-flight frames
        // even if the player, item and drawable size did not change.
        let reusable = overlay?.algorithm == algorithm ? overlay : nil
        remove()
        self.host = host
        self.player = player
        self.video = video
        self.item = item
        self.source = source
        self.picture = picture
        requestedAlgorithm = algorithm
        if let reusable {
            install(reusable)
        } else {
            // No GPU objects until the host requests an eligible item. A
            // switch or teardown invalidates a late pipeline compilation.
            let key = revision
            pending = Task { [weak self] in
                guard !Task.isCancelled else { return }
                let result = await SDRVideoOverlay.make(algorithm: algorithm)
                guard let self, revision == key, !Task.isCancelled else { return }
                pending = nil
                if let result { install(result) }
            }
        }
    }

    private func install(_ overlay: SDRVideoOverlay) {
        guard let host, let video, let player, let item, let source,
            video.player === player, player.currentItem === item, item.status == .readyToPlay,
            item.videoComposition == nil, let parent = video.superlayer, parent === host.layer
        else { remove(); return }
        self.overlay = overlay
        overlay.onDisplayChange = { [weak self] state in
            guard let self, state == .original || self.player?.currentItem === self.item else { return }
            self.onDisplayChange?(state)
        }
        overlay.fill = video.videoGravity == .resizeAspectFill
        let picture = self.picture
        let key = revision
        let view = overlay.view
        view.frame = host.bounds
        #if os(macOS)
        view.autoresizingMask = [.width, .height]
        #else
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #endif
        host.addSubview(view)
        pending = Task { [weak self, weak player, weak item, weak video, weak host, weak picture, overlay] in
            guard !Task.isCancelled else { return }
            var attached = false
            if let player, let item, player.currentItem === item {
                attached = await overlay.attach(player: player, source: source, picture: picture)
            }
            guard let self, revision == key else { return }
            pending = nil
            guard attached, let host, let video, let player, let item,
                video.player === player, player.currentItem === item,
                let parent = video.superlayer, parent === host.layer, overlay.view.superview === host
            else {
                // Keep the failed identity until the host changes its selection.
                // Ordinary SwiftUI updates must not repeatedly probe unsupported media.
                overlay.detach()
                overlay.view.removeFromSuperview()
                return
            }
        }
    }

    func remove() {
        guard source != nil else { return }
        revision += 1
        pending?.cancel()
        pending = nil
        overlay?.detach()
        overlay?.onDisplayChange = nil
        overlay?.view.removeFromSuperview()
        overlay = nil
        host = nil
        player = nil
        video = nil
        item = nil
        source = nil
        picture = nil
    }

    isolated deinit { remove() }
}
