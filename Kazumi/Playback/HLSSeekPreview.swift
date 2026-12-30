import AVFoundation
import CoreImage

/// One paused decoder per drag. Only the asset is shared with playback.
@MainActor
final class HLSSeekPreview {
    typealias Frame = (image: CGImage, actualTime: CMTime)

    private let player = AVPlayer()
    private let output: AVPlayerItemVideoOutput
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var pending: Task<Frame?, Never>?

    /// Takes a fresh, unattached item with any offline selections already applied.
    init(item: AVPlayerItem) {
        item.preferredForwardBufferDuration = 0.25
        item.preferredMaximumResolution = CGSize(width: 360, height: 220)
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = false
        let attributes = CVPixelBufferAttributes(rawAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output = AVPlayerItemVideoOutput(pixelBufferAttributes: attributes)
        output.suppressesPlayerRendering = true
        item.add(output)
        player.isMuted = true
        player.volume = 0
        player.allowsExternalPlayback = false
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        player.replaceCurrentItem(with: item)
    }

    func image(at seconds: Double) async -> Frame? {
        guard !Task.isCancelled, let item = player.currentItem else { return nil }
        cancel()
        let point = CMTime(seconds: seconds, preferredTimescale: 600)
        let work = Task<Frame?, Never> { [player, output, context] in
            while item.status == .unknown {
                do { try await Task.sleep(for: .milliseconds(25)) } catch { return nil }
            }
            guard !Task.isCancelled, item.status == .readyToPlay,
                await player.seek(to: point, toleranceBefore: .zero, toleranceAfter: .zero),
                !Task.isCancelled
            else { return nil }
            // A completed seek can precede the first decoded frame. Only
            // inspect this output, never seek again to coax out a picture.
            let until = ContinuousClock.now + .milliseconds(300)
            while !Task.isCancelled, ContinuousClock.now < until {
                if output.hasNewPixelBuffer(forItemTime: point) {
                    let sample = output.pixelBufferAndDisplayTime(forItemTime: point)
                    let actual = sample.itemTimeForDisplay
                    if actual.isNumeric, abs(actual.seconds - seconds) <= 0.051, let buffer = sample.pixelBuffer {
                        guard let image = await Self.thumbnail(buffer, context: context) else { return nil }
                        return (image, actual)
                    }
                }
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return nil }
            }
            return nil
        }
        pending = work
        let deadline = Task {
            try await Task.sleep(for: .seconds(2))
            if pending == work { cancel() }
        }
        defer {
            deadline.cancel()
            if pending == work { pending = nil }
        }
        let frame = await withTaskCancellationHandler {
            await work.value
        } onCancel: { work.cancel() }
        return work.isCancelled || Task.isCancelled ? nil : frame
    }

    func cancel() {
        guard let pending else { return }
        pending.cancel()
        self.pending = nil
        player.currentItem?.cancelPendingSeeks()
    }

    func stop() {
        guard let item = player.currentItem else { return }
        cancel()
        item.remove(output)
        player.replaceCurrentItem(with: nil)
    }

    isolated deinit { stop() }

    @concurrent
    private static func thumbnail(_ buffer: CVReadOnlyPixelBuffer, context: CIContext) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return buffer.withUnsafeBuffer { raw in
            let source = CIImage(cvPixelBuffer: raw)
            let scale = min(1, 360 / source.extent.width, 220 / source.extent.height)
            let image = source.transformed(by: .init(scaleX: scale, y: scale))
            return context.createCGImage(image, from: image.extent)
        }
    }
}
