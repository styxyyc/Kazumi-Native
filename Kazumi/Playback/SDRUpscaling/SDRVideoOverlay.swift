import AVKit
import KazumiCore
import MetalKit

/// An optional surface immediately above the native video layer and below
/// controls and captions. SDRVideoMount supplies an existing local or HLS
/// item. This overlay never creates another player or replaces the item.
@MainActor
final class SDRVideoOverlay: NSObject, MTKViewDelegate {
    enum Algorithm {
        case bicubic
        #if os(macOS)
        case anime4K
        #endif
    }

    let algorithm: Algorithm
    let view: SDRVideoSurface
    var onDisplayChange: ((SDRDisplayState) -> Void)?
    private var displayed: SDRDisplayState?
    var fill = false {
        didSet { if oldValue != fill { refreshSurface() } }
    }

    private func refreshSurface() {
        feed?.setViewport(view.pixels, fill: fill)
    }

    private let queue: any MTLCommandQueue
    private let cache: CVMetalTextureCache
    private let filter: any SDRComputeFilter
    var isAttached: Bool { feed?.active == true }

    private var feed: SDRVideoFeed?
    private var pending: (SDRVideoFrame, SDRScalePlan)?
    private var inputSize: CGSize?
    private var inFlight = false
    private var binding = 0
    private var generation = 0

    static func make(algorithm: Algorithm = .bicubic) async -> SDRVideoOverlay? {
        guard let device = MTLCreateSystemDefaultDevice(), device.hasUnifiedMemory else { return nil }
        let filter: (any SDRComputeFilter)?
        switch algorithm {
        case .bicubic: filter = await SDRBicubicFilter(device: device)
        #if os(macOS)
        case .anime4K: filter = await Anime4KFilter(device: device)
        #endif
        }
        guard let filter, !Task.isCancelled else { return nil }
        return SDRVideoOverlay(device: device, filter: filter)
    }

    init?(device: any MTLDevice, filter: any SDRComputeFilter) {
        var result: CVMetalTextureCache?
        guard let queue = device.makeCommandQueue(),
            CVMetalTextureCacheCreate(nil, nil, device, nil, &result) == kCVReturnSuccess, let result
        else { return nil }
        self.queue = queue
        self.cache = result
        self.filter = filter
        #if os(macOS)
        algorithm = filter is Anime4KFilter ? .anime4K : .bicubic
        #else
        algorithm = .bicubic
        #endif
        view = SDRVideoSurface(frame: .zero, device: device)
        super.init()
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.autoResizeDrawable = false
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.delegate = self
        view.onChange = { [weak self] in self?.refreshSurface() }
        #if os(iOS)
        view.isUserInteractionEnabled = false
        #endif
        show(.original)
    }

    /// A successful binding is not a presented frame. Native video remains
    /// visible while waiting for the first successful GPU command.
    @discardableResult
    func attach(
        player: AVPlayer, source: SDRVideoSource, picture: AVPictureInPictureController?
    ) async -> Bool {
        detach()
        let key = binding
        guard let next = await SDRVideoFeed(player: player, source: source, picture: picture),
            key == binding, !Task.isCancelled
        else { return false }
        feed = next
        refreshSurface()
        let attached = next.start { [weak self] frame in
            guard let self, self.binding == key else { return }
            if let frame {
                self.render(frame)
            } else if self.feed?.active == true {
                self.revealOriginal()
                if self.feed?.hasOutput == false, self.inputSize != nil {
                    self.inputSize = nil
                    CVMetalTextureCacheFlush(self.cache, 0)
                }
            } else {
                self.detach()
            }
        }
        if !attached { detach() }
        return attached
    }

    private func render(_ buffer: CVReadOnlyPixelBuffer) {
        guard !inFlight else { return }
        let viewport = view.pixels
        guard viewport != .zero else { refreshSurface(); return }
        guard let frame = SDRVideoFrame(buffer: buffer, cache: cache) else { detach(); return }
        if let inputSize, frame.size != inputSize {
            revealOriginal()
            CVMetalTextureCacheFlush(cache, 0)
        }
        inputSize = frame.size
        guard let plan = SDRScalePlan(source: frame.size, viewport: viewport, fill: fill) else {
            revealOriginal(.noScale)
            return
        }
        if view.drawableSize != plan.drawable { view.drawableSize = plan.drawable }
        #if os(macOS)
        if view.colorspace != frame.colorSpace { view.colorspace = frame.colorSpace }
        #else
        if let layer = view.layer as? CAMetalLayer, layer.colorspace != frame.colorSpace {
            layer.colorspace = frame.colorSpace
        }
        #endif
        pending = (frame, plan)
        view.draw()
        pending = nil
    }

    func draw(in view: MTKView) {
        guard let (frame, plan) = pending, !inFlight else { return }
        pending = nil
        guard let drawable = view.currentDrawable, let command = queue.makeCommandBuffer(),
            filter.encode(frame: frame, plan: plan, into: drawable.texture, on: command)
        else {
            detach()
            return
        }
        let key = generation
        let source = frame.size
        let surface = CGSize(width: drawable.texture.width, height: drawable.texture.height)
        inFlight = true
        command.addCompletedHandler { [weak self, frame] command in
            let success = command.status == .completed
            withExtendedLifetime(frame) {}
            Task { @MainActor in
                guard let self else { return }
                self.inFlight = false
                guard self.generation == key else { return }
                guard success else { self.detach(); return }
                switch self.algorithm {
                case .bicubic: self.show(.enhanced(source: source, surface: surface))
                #if os(macOS)
                case .anime4K: self.show(.anime4K(source: source, surface: surface))
                #endif
                }
            }
        }
        command.present(drawable)
        command.commit()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        revealOriginal()
    }

    private func show(_ state: SDRDisplayState) {
        guard displayed != state else { return }
        displayed = state
        let opacity: CGFloat =
            switch state {
            case .enhanced: 1
            #if os(macOS)
            case .anime4K: 1
            #endif
            default: 0
            }
        #if os(macOS)
        view.alphaValue = opacity
        #else
        view.alpha = opacity
        #endif
        onDisplayChange?(state)
    }

    private func revealOriginal(_ reason: SDRDisplayState? = nil) {
        generation += 1
        pending = nil
        show(reason ?? feed?.fallback ?? .original)
    }

    func detach() {
        binding += 1
        feed?.stop()
        feed = nil
        inputSize = nil
        revealOriginal()
        CVMetalTextureCacheFlush(cache, 0)
    }

    isolated deinit { detach() }
}
