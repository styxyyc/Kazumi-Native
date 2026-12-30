import AVFoundation
import Foundation
import Observation

/// A session preference. Inspect each item independently and fall back without replacing the
/// player item, so a local enhancement can never reset the saved position, rate, or audio tracks.
@MainActor @Observable
final class ResolutionControl {
    enum State { case off, preparing, active }
    private(set) var plan: ResolutionPlan?
    private(set) var state: State = .off
    private(set) var unavailable: String?
    var notice: String?
    var enabled: Bool { state != .off }
    // Per playback session. HLS never uses the local video composition.
    var enhanceOnline = false {
        didSet { if !enhanceOnline { resetOnlineDisplay() } }
    }
    #if os(macOS)
    var useAnime4K = false
    #endif
    private(set) var onlineDisplay: SDRDisplayState = .original
    @ObservationIgnored private weak var displayMount: SDRVideoMount?
    @ObservationIgnored private var displayUpdate: Task<Void, Never>?

    @ObservationIgnored private weak var item: AVPlayerItem?
    @ObservationIgnored private weak var player: AVPlayer?
    @ObservationIgnored private var wanted = false
    @ObservationIgnored private var pictureActive = false
    @ObservationIgnored private var assetID = UUID()
    @ObservationIgnored private var attempt = UUID()
    @ObservationIgnored private var inspection: Task<Void, Never>?
    @ObservationIgnored private var preparation: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var temperature: NSObjectProtocol?
    @ObservationIgnored private var route: NSKeyValueObservation?

    func observeDisplay(of mount: SDRVideoMount) {
        guard displayMount !== mount else { return }
        displayMount?.onDisplayChange = nil
        displayMount = mount
        updateDisplay(.original)
        mount.onDisplayChange = { [weak self] state in self?.updateDisplay(state) }
    }

    // The mount can fall back synchronously during a SwiftUI view update.
    // Publish only the last change once that update has finished.
    private func updateDisplay(_ state: SDRDisplayState) {
        displayUpdate?.cancel()
        guard onlineDisplay != state else { return }
        displayUpdate = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            self?.onlineDisplay = state
        }
    }

    private func resetOnlineDisplay() {
        displayMount?.onDisplayChange = nil
        displayMount = nil
        displayUpdate?.cancel()
        displayUpdate = nil
        if onlineDisplay != .original { onlineDisplay = .original }
    }

    func inspect(player: AVPlayer) {
        detach()
        guard let item = player.currentItem, let asset = item.asset as? AVURLAsset, asset.url.isFileURL,
            item.videoComposition == nil
        else { return }
        self.player = player
        self.item = item
        let key = assetID
        inspection = Task { [weak self] in
            let result = await ResolutionPlan.inspect(asset)
            guard !Task.isCancelled, let self, self.assetID == key, self.player?.currentItem === self.item,
                let result
            else { return }
            self.plan = result
            self.monitor()
            self.updateAvailability()
            if self.wanted, self.unavailable == nil { self.setEnabled(true) }
        }
    }

    private func monitor() {
        temperature = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.updateAvailability() }
        }
        route = player?.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateAvailability() }
        }
    }

    func setPictureActive(_ active: Bool) {
        pictureActive = active
        updateAvailability()
    }

    private func updateAvailability() {
        guard plan != nil else { return }
        if pictureActive || player?.isExternalPlaybackActive == true {
            unavailable = "画中画或外接播放期间使用原画。"
        } else if [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) {
            unavailable = "设备温度较高，已恢复原画。"
        } else {
            unavailable = nil
        }
        if let unavailable, enabled {
            setEnabled(false)
            notice = unavailable
        }
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled else {
            wanted = false
            removeComposition()
            return
        }
        #if !targetEnvironment(simulator)
        guard let item, let plan, item === player?.currentItem, item.videoComposition == nil,
            unavailable == nil, state == .off
        else { return }
        wanted = true
        state = .preparing
        let key = UUID()
        attempt = key
        preparation = Task { [weak self, weak item] in
            do {
                let composition = try await plan.composition { [weak self] event in
                    Task { @MainActor in self?.receive(event, key: key) }
                }
                guard !Task.isCancelled, let self, let item, self.attempt == key,
                    self.player?.currentItem === item, item.videoComposition == nil
                else { return }
                item.videoComposition = composition
            } catch {
                if !Task.isCancelled { self?.receive(.failed, key: key) }
            }
        }
        watchdog = Task { [weak self] in
            var secondsPlaying = 0
            while secondsPlaying < 6 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.attempt == key, self.state == .preparing else { return }
                if self.player?.rate != 0 || self.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                    secondsPlaying += 1
                }
            }
            self?.receive(.failed, key: key)
        }
        #endif
    }

    private func receive(_ event: ResolutionEvent, key: UUID) {
        guard key == attempt, item != nil, player?.currentItem === item else { return }
        watchdog?.cancel()
        watchdog = nil
        switch event {
        case .firstFrame: state = .active
        case .failed:
            setEnabled(false)
            notice = "超分辨率处理未完成，已恢复原画。"
        }
    }

    private func removeComposition() {
        attempt = UUID()
        preparation?.cancel()
        preparation = nil
        watchdog?.cancel()
        watchdog = nil
        if state != .off { item?.videoComposition = nil }
        state = .off
    }

    func detach() {
        resetOnlineDisplay()
        assetID = UUID()
        inspection?.cancel()
        inspection = nil
        if let temperature { NotificationCenter.default.removeObserver(temperature) }
        temperature = nil
        route = nil
        removeComposition()
        item = nil
        player = nil
        plan = nil
        unavailable = nil
        notice = nil
    }

    isolated deinit { detach() }
}
