import AVFoundation
import Foundation
import Synchronization
import VideoToolbox

/// Only offered for a compatible local SDR movie. HLS variants, clean-aperture crops, rotated,
/// high-frame-rate and protected content stay on the original AVPlayer rendering path.
struct ResolutionPlan: Sendable, Equatable {
    let width: Int
    let height: Int
    let factor: Float
    let track: CMPersistentTrackID
    let duration: CMTime
    let frameDuration: CMTime

    var outputSize: CGSize {
        CGSize(width: CGFloat(width) * CGFloat(factor), height: CGFloat(height) * CGFloat(factor))
    }

    static func inspect(_ asset: AVAsset) async -> ResolutionPlan? {
        #if targetEnvironment(simulator)
        return nil
        #else
        typealias Configuration = VTLowLatencySuperResolutionScalerConfiguration
        guard let local = asset as? AVURLAsset, local.url.isFileURL,
            ["mp4", "m4v", "mov"].contains(local.url.pathExtension.lowercased()),
            Configuration.isSupported
        else { return nil }
        do {
            guard try await !asset.load(.hasProtectedContent), try await asset.load(.isComposable) else {
                return nil
            }
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard tracks.count == 1, let video = tracks.first else { return nil }
            let (natural, transform, rate, step, formats) = try await video.load(
                .naturalSize, .preferredTransform, .nominalFrameRate, .minFrameDuration, .formatDescriptions
            )
            let duration = try await asset.load(.duration)
            let characteristics = try await video.load(.mediaCharacteristics)
            guard natural.width >= 32, natural.height >= 32, natural.width <= 4096, natural.height <= 4096,
                transform.isIdentity, rate > 0, rate <= 30.01, step.isNumeric, step.seconds > 0,
                duration.isNumeric, duration.seconds > 0, video.trackID > 0,
                formats.count == 1, let format = formats.first
            else { return nil }
            let dimensions = CMVideoFormatDescriptionGetDimensions(format)
            let width = Int(dimensions.width), height = Int(dimensions.height)
            let codec = CMFormatDescriptionGetMediaSubType(format)
            guard (codec == kCMVideoCodecType_H264 || codec == kCMVideoCodecType_HEVC),
                width == Int(natural.width), height == Int(natural.height),
                width % 2 == 0, height % 2 == 0,
                !characteristics.contains(.containsHDRVideo),
                !characteristics.contains(.containsAlphaChannel)
            else { return nil }
            let extensions = CMFormatDescriptionGetExtensions(format) as NSDictionary? ?? [:]
            let transfer = extensions[kCMFormatDescriptionExtension_TransferFunction] as? String
            let primaries = extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String
            if let transfer, !["ITU_R_709_2", "sRGB", "SMPTE_240M_1995"].contains(transfer) { return nil }
            if let primaries, !["ITU_R_709_2", "SMPTE_C", "EBU_3213"].contains(primaries) { return nil }
            let options = Configuration.supportedScaleFactors(frameWidth: width, frameHeight: height)
            guard let factor = options.filter({ $0 > 1 && $0 <= 2 }).max() else { return nil }
            let config = Configuration(frameWidth: width, frameHeight: height, scaleFactor: factor)
            guard config.supportedPixelFormats.contains(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) else {
                return nil
            }
            let plan = ResolutionPlan(
                width: width, height: height, factor: factor, track: video.trackID, duration: duration,
                frameDuration: step)
            guard let outWidth = config.destinationPixelBufferAttributes[kCVPixelBufferWidthKey as String] as? Int,
                let outHeight = config.destinationPixelBufferAttributes[kCVPixelBufferHeightKey as String] as? Int,
                plan.outputSize == CGSize(width: outWidth, height: outHeight)
            else { return nil }
            return plan
        } catch { return nil }
        #endif
    }

    #if !targetEnvironment(simulator)
    @MainActor
    func composition(report: @escaping @Sendable (ResolutionEvent) -> Void) async throws -> AVVideoComposition {
        let worker = ResolutionProcessor()
        try await worker.prepare(plan: self)
        try Task.checkCancellation()
        let instruction = ResolutionInstruction(plan: self, worker: worker, report: report)
        let configuration = AVVideoComposition.Configuration(
            customVideoCompositorClass: ResolutionCompositor.self, frameDuration: frameDuration,
            instructions: [instruction], renderSize: outputSize, sourceTrackIDForFrameTiming: track
        )
        return AVVideoComposition(configuration: configuration)
    }
    #endif
}

enum ResolutionEvent: Sendable {
    case firstFrame
    case failed
}

#if !targetEnvironment(simulator)
private final class ResolutionInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let plan: ResolutionPlan
    let worker: ResolutionProcessor
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = false
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    var requiredSourceTrackIDs: [NSValue]? { [NSNumber(value: plan.track)] }
    private let report: @Sendable (ResolutionEvent) -> Void
    private let status = Mutex((started: false, failed: false))

    init(plan: ResolutionPlan, worker: ResolutionProcessor, report: @escaping @Sendable (ResolutionEvent) -> Void) {
        self.plan = plan
        self.worker = worker
        self.report = report
        timeRange = CMTimeRange(start: .zero, duration: plan.duration)
    }

    func notify(_ event: ResolutionEvent) {
        let changed = status.withLock { status in
            guard !status.failed else { return false }
            if case .failed = event { status.failed = true; return true }
            guard !status.started else { return false }
            status.started = true
            return true
        }
        if changed { report(event) }
    }
}

private enum ResolutionError: Error {
    case invalidFrame, missingOutput
}

/// The decoder usually supplies all required borders. Some dimensions and decoders need a
/// differently padded IOSurface. Copy only those frames, without cropping the visible picture.
private final class SourceBufferAdapter {
    private let left: Int
    private let right: Int
    private let top: Int
    private let bottom: Int
    private let pool: CVPixelBufferPool
    private var transfer: VTPixelTransferSession?

    init(_ configuration: VTLowLatencySuperResolutionScalerConfiguration) throws {
        let attributes = configuration.sourcePixelBufferAttributes
        left = attributes[kCVPixelBufferExtendedPixelsLeftKey as String] as? Int ?? 0
        right = attributes[kCVPixelBufferExtendedPixelsRightKey as String] as? Int ?? 0
        top = attributes[kCVPixelBufferExtendedPixelsTopKey as String] as? Int ?? 0
        bottom = attributes[kCVPixelBufferExtendedPixelsBottomKey as String] as? Int ?? 0
        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess,
            let pool
        else { throw ResolutionError.invalidFrame }
        self.pool = pool
    }

    deinit {
        if let transfer { VTPixelTransferSessionInvalidate(transfer) }
    }

    func makeSource(_ buffer: CVPixelBuffer, plan: ResolutionPlan, time: CMTime) throws -> VTFrameProcessorFrame {
        guard CVPixelBufferGetWidth(buffer) == plan.width, CVPixelBufferGetHeight(buffer) == plan.height,
            CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        else {
            throw ResolutionError.invalidFrame
        }
        var l = 0, r = 0, t = 0, b = 0
        CVPixelBufferGetExtendedPixels(buffer, &l, &r, &t, &b)
        var needsCopy = l < left || r < right || t < top || b < bottom || CVPixelBufferGetIOSurface(buffer) == nil
        #if VERIFY_RESOLUTION
        needsCopy = needsCopy || CommandLine.arguments.contains("--exercise-copy")
        #endif
        var source = buffer
        if needsCopy {
            if transfer == nil {
                guard VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer) == noErr
                else {
                    throw ResolutionError.invalidFrame
                }
            }
            var scratch: CVPixelBuffer?
            guard let transfer, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &scratch) == kCVReturnSuccess,
                let padded = scratch,
                VTPixelTransferSessionTransferImage(transfer, from: buffer, to: padded) == noErr,
                CVPixelBufferFillExtendedPixels(padded) == kCVReturnSuccess
            else { throw ResolutionError.invalidFrame }
            CVBufferPropagateAttachments(buffer, padded)
            source = padded
        }
        guard let frame = VTFrameProcessorFrame(buffer: source, presentationTimeStamp: time) else {
            throw ResolutionError.invalidFrame
        }
        return frame
    }
}

/// Each instance belongs to a single AVVideoComposition. Session startup and frame processing
/// run outside the main actor. Only a completed, model-produced buffer is given to the player.
private actor ResolutionProcessor {
    private var processor: VTFrameProcessor?
    private var adapter: SourceBufferAdapter?
    private var outputPool: CVPixelBufferPool?
    isolated deinit { processor?.endSession() }

    /// Start the model while AVPlayer is still using its original rendering path.
    func prepare(plan: ResolutionPlan) throws {
        try Task.checkCancellation()
        let configuration = VTLowLatencySuperResolutionScalerConfiguration(
            frameWidth: plan.width, frameHeight: plan.height, scaleFactor: plan.factor
        )
        let next = VTFrameProcessor()
        var pool: CVPixelBufferPool?
        guard
            CVPixelBufferPoolCreate(nil, nil, configuration.destinationPixelBufferAttributes as CFDictionary, &pool)
                == kCVReturnSuccess
        else {
            throw ResolutionError.invalidFrame
        }
        adapter = try SourceBufferAdapter(configuration)
        outputPool = pool
        try next.startSession(configuration: configuration)
        processor = next
    }

    func process(
        _ request: AVAsynchronousVideoCompositionRequest, plan: ResolutionPlan
    ) async throws -> CVReadOnlyPixelBuffer {
        guard let processor, let adapter, let input = request.sourceReadOnlyPixelBuffer(byTrackID: plan.track)
        else {
            throw ResolutionError.invalidFrame
        }
        var scratch: CVPixelBuffer?
        guard let outputPool, CVPixelBufferPoolCreatePixelBuffer(nil, outputPool, &scratch) == kCVReturnSuccess,
            let output = scratch
        else { throw ResolutionError.invalidFrame }
        let time = request.compositionTime
        var source: VTFrameProcessorFrame?
        try input.withUnsafeBuffer { buffer in
            source = try adapter.makeSource(buffer, plan: plan, time: time)
        }
        guard let source, let destination = VTFrameProcessorFrame(buffer: output, presentationTimeStamp: time)
        else {
            throw ResolutionError.invalidFrame
        }
        #if VERIFY_RESOLUTION
        if time.seconds < 0.05 {
            for buffer in [source.buffer, destination.buffer] {
                var bottom = 0, right = 0
                CVPixelBufferGetExtendedPixels(buffer, nil, &right, nil, &bottom)
                print(
                    "Pixel buffer", CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer),
                    CVPixelBufferGetPixelFormatType(buffer), right, bottom)
            }
        }
        #endif
        CVBufferPropagateAttachments(source.buffer, destination.buffer)
        let parameters = VTLowLatencySuperResolutionScalerParameters(
            sourceFrame: source, destinationFrame: destination)
        var result: CVReadOnlyPixelBuffer?
        for try await processed in processor.process(parameters: parameters) {
            result = processed.frame
        }
        guard let result else { throw ResolutionError.missingOutput }
        return result
    }
}

private final class ResolutionCompositor: NSObject, AVVideoCompositing {
    private struct Pending {
        var generation = UUID()
        var last: Task<Void, Never>?
        var group = DispatchGroup()
    }

    private let queue = Mutex(Pending())
    var sourcePixelBufferAttributes: [String: any Sendable]? { attributes }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { attributes }
    private var attributes: [String: any Sendable] {
        [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](),
        ]
    }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.withLock { pending in
            let previous = pending.last, generation = pending.generation, group = pending.group
            group.enter()
            pending.last = Task.detached(priority: .userInitiated) { [self] in
                defer { group.leave() }
                await previous?.value
                guard isCurrent(generation),
                    let instruction = request.videoCompositionInstruction as? ResolutionInstruction
                else {
                    request.finishCancelledRequest()
                    return
                }
                do {
                    let buffer = try await instruction.worker.process(request, plan: instruction.plan)
                    guard isCurrent(generation) else { request.finishCancelledRequest(); return }
                    request.finish(withComposedPixelBuffer: buffer)
                    instruction.notify(.firstFrame)
                } catch {
                    #if VERIFY_RESOLUTION
                    print("VideoToolbox scaling failed", error)
                    #endif
                    if isCurrent(generation) { instruction.notify(.failed) }
                    request.finishCancelledRequest()
                }
            }
        }
    }

    private func isCurrent(_ generation: UUID) -> Bool {
        queue.withLock { $0.generation == generation }
    }

    func cancelAllPendingVideoCompositionRequests() {
        // AVFoundation requires this method to return only after every older request finished.
        let prior = queue.withLock { pending -> DispatchGroup in
            let group = pending.group
            pending.generation = UUID()
            pending.group = DispatchGroup()
            return group
        }
        prior.wait()
    }
}
#endif
