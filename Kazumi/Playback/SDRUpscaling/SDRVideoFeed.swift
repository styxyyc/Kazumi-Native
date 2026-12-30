import AVKit
import KazumiCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Observes an existing item. The original AVPlayerLayer stays attached and
/// unsuppressed. A nil frame always tells the surface to reveal that layer.
@MainActor
final class SDRVideoFeed {
    private let player: AVPlayer
    private let item: AVPlayerItem
    private let output = SDRVideoSource.output()
    private let legible: AVMediaSelectionGroup?
    var active: Bool { handler != nil }
    private weak var picture: AVPictureInPictureController?
    private var fps: Double
    private var observing: [NSKeyValueObservation] = []
    private var notifications: [NSObjectProtocol] = []
    private var clock: Any?
    private var interval: Double?
    private var generation = 0
    private var lastFrame = ContinuousClock.now
    private var handler: ((CVReadOnlyPixelBuffer?) -> Void)?
    private var previousPTS: Double?
    private var intervals: [Double] = []
    private var measureRate: Bool
    private let isHLS: Bool
    private var presentation = CGSize.zero
    private var decodedSizeLimit: CGSize?
    private var availability = SDRAvailability()
    private var viewport: CGSize?
    private var fill = false
    private var wake: Task<Void, Never>?
    private var wakeAt: ContinuousClock.Instant?
    private(set) var hasOutput = false
    private(set) var fallback: SDRDisplayState = .original {
        // With no output to suspend, a restriction can still appear or clear.
        didSet { if !hasOutput && fallback != oldValue { handler?(nil) } }
    }

    init?(player: AVPlayer, source: SDRVideoSource, picture: AVPictureInPictureController?) async {
        guard let current = player.currentItem, let rate = await source.frameRate(for: current),
            player.currentItem === current, SDRScalePlan.interval(fps: rate, rate: 1) != nil,
            !Task.isCancelled
        else { return nil }
        do {
            legible = try await current.asset.loadMediaSelectionGroup(for: .legible)
        } catch {
            return nil
        }
        guard player.currentItem === current, !Task.isCancelled else { return nil }
        self.player = player
        item = current
        self.picture = picture
        fps = rate
        isHLS = source == .hls
        measureRate = isHLS
    }

    private var constrained: Bool {
        let process = ProcessInfo.processInfo
        let heat = process.thermalState
        return process.isLowPowerModeEnabled || heat == .serious || heat == .critical
    }

    private var bindingIsValid: Bool {
        player.currentItem === item && item.status == .readyToPlay && item.videoComposition == nil
            && !player.isOutputObscuredDueToInsufficientExternalProtection
    }

    // Read all live conditions together. A foreground notification, for
    // example, cannot restore an opaque surface over native captions or PiP.
    private var restriction: SDRDisplayState? {
        if let legible, item.currentMediaSelection.selectedMediaOption(in: legible) != nil { return .captions }
        if player.isExternalPlaybackActive || picture?.isPictureInPictureActive == true { return .external }
        #if os(iOS)
        if UIApplication.shared.applicationState == .background { return .original }
        if AVAudioSession.sharedInstance().currentRoute.outputs.contains(where: { $0.portType == .airPlay }) {
            return .external
        }
        #else
        if NSRunningApplication.current.isHidden { return .original }
        #endif
        return nil
    }

    func start(_ receive: @escaping (CVReadOnlyPixelBuffer?) -> Void) -> Bool {
        guard handler == nil, bindingIsValid else { return false }
        handler = receive
        let refresh: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.update() }
        }
        observing = [
            player.observe(\.currentItem) { _, _ in refresh() },
            player.observe(\.timeControlStatus) { _, _ in refresh() },
            player.observe(\.rate) { _, _ in refresh() },
            player.observe(\.isExternalPlaybackActive) { _, _ in refresh() },
            item.observe(\.status) { _, _ in refresh() },
            item.observe(\.videoComposition) { _, _ in refresh() },
            item.observe(\.presentationSize) { _, _ in refresh() },
        ]
        if let picture {
            observing.append(picture.observe(\.isPictureInPictureActive) { _, _ in refresh() })
        }
        let center = NotificationCenter.default
        var names = [
            ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange,
        ]
        #if os(iOS)
        names += [
            UIApplication.didEnterBackgroundNotification, UIApplication.didBecomeActiveNotification,
            AVAudioSession.routeChangeNotification,
        ]
        #else
        names += [NSApplication.didHideNotification, NSApplication.didUnhideNotification]
        #endif
        notifications = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in refresh() }
        }
        notifications.append(
            center.addObserver(
                forName: AVPlayerItem.mediaSelectionDidChangeNotification, object: item, queue: .main
            ) {
                _ in refresh()
            })
        notifications.append(
            center.addObserver(forName: AVPlayerItem.timeJumpedNotification, object: item, queue: .main) {
                [weak self] _ in
                Task { @MainActor in
                    self?.suspend()
                    self?.update()
                }
            })
        update()
        return handler != nil
    }

    /// A hidden surface has no reason to ask AVFoundation for frames.
    /// Layout and visibility changes wake it without polling a display link.
    func setViewport(_ pixels: CGSize, fill: Bool) {
        guard viewport != pixels || self.fill != fill else { return }
        viewport = pixels
        self.fill = fill
        handler?(nil)
        update()
    }

    private func update() {
        guard handler != nil else { return }
        guard bindingIsValid else { stop(); return }
        let size = item.presentationSize
        if isHLS && presentation != size {
            if presentation != .zero {
                suspend()
                fps = 60
                measureRate = true
            }
            presentation = size
            decodedSizeLimit = nil
        }
        let limited = constrained
        let input = decodedSizeLimit ?? size
        let decision = availability.update(constrained: limited, presentation: input, now: .now)
        if let restriction {
            cancelWake()
            releaseOutput(restriction)
            return
        }
        if let viewport,
            viewport == .zero || (size != .zero && SDRScalePlan(source: size, viewport: viewport, fill: fill) == nil)
        {
            cancelWake()
            releaseOutput(viewport == .zero ? .original : .noScale)
            return
        }
        switch decision {
        case .original:
            cancelWake()
            let sizeReason: SDRDisplayState = input == .zero ? .original : .noScale
            releaseOutput(limited ? .limited : sizeReason)
            return
        case .wait(let deadline):
            releaseOutput()
            guard wakeAt != deadline, handler != nil else { return }
            cancelWake()
            wakeAt = deadline
            wake = Task { [weak self] in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard let self, !Task.isCancelled, self.wakeAt == deadline else { return }
                self.wake = nil
                self.wakeAt = nil
                self.update()
            }
            return
        case .enhance:
            cancelWake()
        }
        if !hasOutput {
            fallback = .original
            item.add(output)
            hasOutput = true
        }
        guard player.timeControlStatus == .playing,
            let seconds = SDRScalePlan.interval(fps: fps, rate: Double(player.rate))
        else {
            suspend()
            return
        }
        guard interval != seconds else { return }
        removeClock()
        interval = seconds
        lastFrame = .now
        let key = generation
        let step = CMTime(seconds: seconds, preferredTimescale: 60000)
        clock = player.addPeriodicTimeObserver(forInterval: step, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.generation == key else { return }
                self.tick(time)
            }
        }
    }

    private func tick(_ time: CMTime) {
        guard bindingIsValid else { stop(); return }
        if restriction != nil || constrained || (isHLS && item.presentationSize != presentation) {
            update()
            return
        }
        guard player.timeControlStatus == .playing, time.isNumeric else { suspend(); return }
        guard output.hasNewPixelBuffer(forItemTime: time) else {
            let elapsed = lastFrame.duration(to: .now)
            if elapsed > .seconds(3) { stop() } else if elapsed > .milliseconds(350) { handler?(nil) }
            return
        }
        let sample = output.pixelBufferAndDisplayTime(forItemTime: time)
        guard let buffer = sample.pixelBuffer else { handler?(nil); return }
        // A new rendition can reach the decoder before presentationSize KVO.
        // Drop that frame without detaching the entire binding.
        if isHLS {
            var decoded = CGSize.zero
            buffer.withUnsafeBuffer { raw in
                decoded = CGSize(width: CVPixelBufferGetWidth(raw), height: CVPixelBufferGetHeight(raw))
            }
            if !SDRScalePlan.supports(decoded) {
                decodedSizeLimit = decoded
                update()
                return
            }
        }
        lastFrame = .now
        handler?(buffer)
        if measureRate, handler != nil { learnCadence(sample.itemTimeForDisplay.seconds) }
    }

    /// Some HLS media playlists omit FRAME-RATE. Estimate it from the first
    /// few decoded timestamps, ignoring dropped frames and discontinuities.
    private func learnCadence(_ pts: Double) {
        guard pts.isFinite else { return }
        defer { previousPTS = pts }
        guard let last = previousPTS, (1 / 60.01...0.1).contains(pts - last) else { return }
        intervals.append(pts - last)
        guard intervals.count == 6 else { return }
        measureRate = false
        let seconds = intervals.sorted()[1]
        if abs(1 / seconds - fps) > 0.5 {
            fps = 1 / seconds
            update()
        }
    }

    private func removeClock() {
        generation += 1
        if let clock { player.removeTimeObserver(clock) }
        clock = nil
        interval = nil
    }

    private func suspend() {
        removeClock()
        previousPTS = nil
        intervals.removeAll()
        handler?(nil)
    }

    private func cancelWake() {
        wake?.cancel()
        wake = nil
        wakeAt = nil
    }

    private func releaseOutput(_ reason: SDRDisplayState = .original) {
        fallback = reason
        guard hasOutput else { return }
        item.remove(output)
        hasOutput = false
        suspend()
    }

    func stop() {
        guard let callback = handler else { return }
        handler = nil
        cancelWake()
        releaseOutput()
        observing.removeAll()
        for token in notifications { NotificationCenter.default.removeObserver(token) }
        notifications.removeAll()
        callback(nil)
    }

    isolated deinit { stop() }
}
