import AVFoundation
import AVKit
import MediaPlayer
import KazumiCore
import SwiftUI

#if os(iOS)
/// Serialize iOS 27's asynchronous audio handoff, including immediate reopen after a dismissal.
@MainActor
enum PlaybackAudio {
    private static var pending: Task<Void, Never>?

    static func update(_ active: Bool, failed: (() -> Void)? = nil) {
        let last = pending
        pending = Task {
            _ = await last?.value
            let session = AVAudioSession.sharedInstance()
            do {
                if active {
                    try session.setCategory(.playback, mode: .moviePlayback, options: [])
                    if try await !session.activate(options: []) { failed?() }
                } else {
                    _ = try await session.deactivate(options: .notifyOthersOnDeactivation)
                }
            } catch { failed?() }
        }
    }
}
#endif

@MainActor protocol RemotePlaybackTarget: AnyObject, Sendable {
    var show: Show { get }
    func play(_ enabled: Bool)
    func toggle()
    func selectAdjacent(next: Bool)
    func jump(_ seconds: Double)
    func seek(to time: Double)
    func updateSystem(playing: Bool?)
}

@MainActor
final class RemotePlayback {
    typealias Publish = @MainActor ([String: Any]?) -> Void
    private var tokens: [(MPRemoteCommand, Any)] = []
    private let images: ArtworkCache
    private let defaults: UserDefaults
    private let publish: Publish
    private var showDetails = false
    private var artwork: MPMediaItemArtwork?
    private var artworkRequest: Task<Void, Never>?

    init(
        images: ArtworkCache = .shared, defaults: UserDefaults = .kazumi,
        publish: @escaping Publish = { MPNowPlayingInfoCenter.default().nowPlayingInfo = $0 }
    ) {
        self.images = images
        self.defaults = defaults
        self.publish = publish
    }

    func prepare(_ player: any RemotePlaybackTarget) {
        #if DEBUG && os(macOS)
        guard !LocalFiles.verifyingPlayback else { return }
        #endif
        artworkRequest?.cancel()
        artwork = nil
        showDetails = defaults.playbackEnabled("showPlaybackInfo")
        let show = player.show
        guard showDetails, !show.isPersonal, show.image != nil || show.thumbnail != nil else { return }
        let mode = defaults.string(forKey: "imageMode") ?? "automatic"
        let permitted = defaults.object(forKey: ArtworkNetworkPreferences.permissionKey) as? Bool ?? true
        artworkRequest = Task { [weak self, weak player, images] in
            guard let image = await images.displayedCover(for: show, mode: mode, permitted: permitted),
                !Task.isCancelled, let self, let player
            else { return }
            self.artwork = NowPlayingCover(image)?.artwork()
            player.updateSystem(playing: nil)
        }
    }

    func bind(_ player: any RemotePlaybackTarget) {
        #if DEBUG && os(macOS)
        guard !LocalFiles.verifyingPlayback else { return }
        #endif
        guard tokens.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        handle(center.playCommand) { [weak player] in player?.play(true) }
        handle(center.pauseCommand) { [weak player] in player?.play(false) }
        handle(center.togglePlayPauseCommand) { [weak player] in player?.toggle() }
        handle(center.nextTrackCommand) { [weak player] in
            player?.selectAdjacent(next: true)
        }
        handle(center.previousTrackCommand) { [weak player] in
            player?.selectAdjacent(next: false)
        }
        let chosen = defaults.integer(forKey: "skipSeconds")
        let step = [5, 10, 15, 30].contains(chosen) ? chosen : 10
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: step)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: step)]
        handle(center.skipForwardCommand) { [weak player] in player?.jump(Double(step)) }
        handle(center.skipBackwardCommand) { [weak player] in player?.jump(-Double(step)) }
        let seek = center.changePlaybackPositionCommand
        seek.isEnabled = true
        let token = seek.addTarget { [weak player] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let value = event.positionTime
            Task { @MainActor in
                player?.seek(to: value)
            }
            return .success
        }
        tokens.append((seek, token))
    }

    private func handle(_ command: MPRemoteCommand, action: @escaping @MainActor @Sendable () -> Void) {
        command.isEnabled = true
        let token = command.addTarget { _ in
            Task { @MainActor in action() }
            return .success
        }
        tokens.append((command, token))
    }

    func update(
        title: String, chapter: String, time: Double, duration: Double, rate: Float, hasNext: Bool,
        hasPrevious: Bool
    ) {
        #if DEBUG && os(macOS)
        guard !LocalFiles.verifyingPlayback else { return }
        #endif
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = hasNext
        center.previousTrackCommand.isEnabled = hasPrevious
        let canSeek = duration > 0 && duration.isFinite
        center.changePlaybackPositionCommand.isEnabled = canSeek
        center.skipBackwardCommand.isEnabled = canSeek
        center.skipForwardCommand.isEnabled = canSeek
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: showDetails ? title : "Kazumi",
            MPNowPlayingInfoPropertyPlaybackRate: rate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if canSeek {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = time.isFinite ? max(0, min(time, duration)) : 0
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if showDetails {
            info[MPMediaItemPropertyArtist] = chapter
            if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        }
        publish(info)
    }
    // A retiring owner may outlive the next player. Remove only our own targets.
    isolated deinit {
        artworkRequest?.cancel()
        for (command, token) in tokens { command.removeTarget(token) }
    }

    func unbind() {
        #if DEBUG && os(macOS)
        guard !LocalFiles.verifyingPlayback else { return }
        #endif
        guard !tokens.isEmpty || artworkRequest != nil || artwork != nil || showDetails else { return }
        artworkRequest?.cancel()
        artworkRequest = nil
        artwork = nil
        showDetails = false
        for (command, token) in tokens {
            command.removeTarget(token)
            command.isEnabled = false
        }
        tokens = []
        publish(nil)
    }
}

@MainActor @Observable
final class PictureInPicture: NSObject, AVPictureInPictureControllerDelegate {
    @ObservationIgnored private(set) var controller: AVPictureInPictureController?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    var possible = false
    var active = false
    var error: String?

    func bind(to layer: AVPlayerLayer) {
        guard controller == nil, AVPictureInPictureController.isPictureInPictureSupported(),
            let pip = AVPictureInPictureController(playerLayer: layer)
        else { return }
        controller = pip
        pip.delegate = self
        #if os(iOS)
        pip.canStartPictureInPictureAutomaticallyFromInline = UserDefaults.kazumi.bool(forKey: "autoPiP")
        #endif
        observation = pip.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.possible = self?.controller?.isPictureInPicturePossible ?? false }
        }
    }
    isolated deinit { stop() }

    func toggle() {
        if active { controller?.stopPictureInPicture() } else if possible { controller?.startPictureInPicture() }
    }
    func stop() {
        if let controller {
            if controller.isPictureInPictureActive { controller.stopPictureInPicture() }
            observation?.invalidate()
            observation = nil
            controller.delegate = nil
        }
        controller = nil; active = false; possible = false
    }
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        let id = ObjectIdentifier(pictureInPictureController)
        Task { @MainActor [weak self] in
            guard let self, let controller, ObjectIdentifier(controller) == id else { return }
            active = true
        }
    }
    nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        let id = ObjectIdentifier(pictureInPictureController)
        Task { @MainActor [weak self] in
            guard let self, let controller, ObjectIdentifier(controller) == id else { return }
            active = false
        }
    }
    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        let id = ObjectIdentifier(pictureInPictureController)
        Task { @MainActor [weak self] in
            guard let self, let controller, ObjectIdentifier(controller) == id else { return }
            self.error = "当前媒体无法启动画中画。"
        }
    }
    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }
}

#if os(iOS)
struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer
    let video: AVPlayerLayer
    let fill: Bool
    let picture: PictureInPicture
    let resolution: ResolutionControl
    let enhanceOnline: Bool
    let rotation: PlaybackRotation
    let handleKey: (@MainActor (UIKeyCommand) -> Void)?
    var hasPrevious = false
    var hasNext = false

    final class LayerView: UIView {
        private(set) var video: AVPlayerLayer?
        let enhancement = SDRVideoMount()

        func install(_ next: AVPlayerLayer) {
            guard video !== next else { return }
            video?.removeFromSuperlayer()
            video = next
            layer.addSublayer(next)
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video?.frame = bounds
            CATransaction.commit()
        }

        weak var rotation: PlaybackRotation?
        private var responderUpdatePending = false
        var hasPrevious = false
        var hasNext = false
        var handleKey: (@MainActor (UIKeyCommand) -> Void)? {
            didSet {
                if (oldValue == nil) != (handleKey == nil) { scheduleResponderUpdate() }
            }
        }
        override var canBecomeFirstResponder: Bool { handleKey != nil }
        override var keyCommands: [UIKeyCommand]? {
            guard isFirstResponder, handleKey != nil else { return nil }
            var commands: [(String, UIKeyModifierFlags, String)] = [
                (" ", [], "播放或暂停"), (UIKeyCommand.inputLeftArrow, [], "快退"),
                (UIKeyCommand.inputRightArrow, [], "快进"), (UIKeyCommand.inputEscape, [], "退出播放"),
            ]
            if hasPrevious { commands.append((UIKeyCommand.inputLeftArrow, .command, "上一集")) }
            if hasNext { commands.append((UIKeyCommand.inputRightArrow, .command, "下一集")) }
            return commands.map { input, flags, title in
                let item = UIKeyCommand(input: input, modifierFlags: flags, action: #selector(playbackKey(_:)))
                // After editing a search field the system can keep routing arrows
                // to focus navigation. Allow precedence only on the video surface.
                item.wantsPriorityOverSystemBehavior = !UIAccessibility.isVoiceOverRunning
                item.discoverabilityTitle = title
                return item
            }
        }
        @objc private func playbackKey(_ sender: UIKeyCommand) {
            guard isFirstResponder else { return }
            handleKey?(sender)
        }
        // Changing focus inside updateUIView can synchronously ask SwiftUI to
        // rebuild the responder graph that it is already updating (e.g. retry).
        // Coalesce transitions and use the current view state after that update.
        private func scheduleResponderUpdate() {
            guard !responderUpdatePending else { return }
            responderUpdatePending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                responderUpdatePending = false
                if window != nil && handleKey != nil {
                    if !isFirstResponder { becomeFirstResponder() }
                } else if isFirstResponder {
                    resignFirstResponder()
                }
            }
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene { rotation?.scene = scene }
            scheduleResponderUpdate()
        }
    }
    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.rotation = rotation
        view.backgroundColor = .black
        updateUIView(view, context: context)
        return view
    }
    func updateUIView(_ view: LayerView, context: Context) {
        if video.player !== player { video.player = player }
        if view.video !== video {
            view.install(video)
            picture.bind(to: video)
        }
        video.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        if enhanceOnline { resolution.observeDisplay(of: view.enhancement) }
        view.enhancement.display(
            in: view, video: video, source: enhanceOnline ? .hls : nil, picture: picture.controller)
        view.hasPrevious = hasPrevious
        view.hasNext = hasNext
        view.handleKey = handleKey
    }
    static func dismantleUIView(_ uiView: LayerView, coordinator: ()) {
        uiView.enhancement.remove()
        uiView.handleKey = nil
        if uiView.video?.superlayer === uiView.layer { uiView.video?.removeFromSuperlayer() }
    }
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.tintColor = .white
        view.activeTintColor = .systemTeal
        view.accessibilityLabel = "隔空播放"
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif
