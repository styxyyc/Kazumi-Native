import AVFoundation
import KazumiCore
import Observation

/// A short-lived view of the current player. Reacquire after a handoff.
@MainActor struct PlayerOutput {
    fileprivate let player: AVPlayer
    private let surface: AVPlayerLayer
    private let position: Double
    private let failed: Bool
    private let buffering: Bool

    init(player: AVPlayer, surface: AVPlayerLayer, position: Double, failed: Bool, buffering: Bool) {
        self.player = player
        self.surface = surface
        self.position = position
        self.failed = failed
        self.buffering = buffering
    }

    var frameVisible: Bool { surface.isReadyForDisplay }
    var displayedSize: CGSize? {
        frameVisible ? player.currentItem?.presentationSize : nil
    }

    var externalPlayback: Bool { player.isExternalPlaybackActive }
    var volume: Float {
        get { player.volume }
        nonmutating set { player.volume = newValue }
    }
    var muted: Bool {
        get { player.isMuted }
        nonmutating set { player.isMuted = newValue }
    }
    var preventsDisplaySleep: Bool {
        get { player.preventsDisplaySleepDuringVideoPlayback }
        nonmutating set { player.preventsDisplaySleepDuringVideoPlayback = newValue }
    }
    var continuesInBackground: Bool {
        get { player.audiovisualBackgroundPlaybackPolicy == .continuesIfPossible }
        nonmutating set { player.audiovisualBackgroundPlaybackPolicy = newValue ? .continuesIfPossible : .automatic }
    }
    var hasFiniteDuration: Bool {
        guard let duration = player.currentItem?.duration else { return false }
        return duration.isNumeric && duration.seconds > 0
    }
    var hasItem: Bool { player.currentItem != nil }
    var currentSeconds: Double { player.currentTime().seconds }

    func bufferedSeconds(at point: Double) -> Double? {
        player.currentItem.map { MediaPreview.bufferedSeconds($0, at: point) }
    }

    // Periodic observers may stop before the last rendered frame. Use the
    // same player clock for stall detection, the trial seek and the handoff.
    var mediaPosition: Double {
        let time = currentSeconds
        if failed, !time.isFinite || time < 0.1 { return position }
        return time.isFinite && time >= 0 ? time : position
    }

    var stalled: Bool {
        guard let item = player.currentItem else { return false }
        #if os(macOS)
        return failed || buffering || item.isPlaybackBufferEmpty
            || MediaPreview.bufferedSeconds(item, at: mediaPosition) < 0.3
        #else
        if failed { return true }
        guard player.timeControlStatus != .playing else { return false }
        return buffering || item.isPlaybackBufferEmpty
            || MediaPreview.bufferedSeconds(item, at: mediaPosition) < 0.3
        #endif
    }

    var hasMP4Buffer: Bool {
        guard let item = player.currentItem, !item.isPlaybackBufferEmpty,
            player.timeControlStatus != .waitingToPlayAtSpecifiedRate else { return false }
        let target = item.preferredForwardBufferDuration
        guard target > 0 else { return false }
        let now = item.currentTime()
        // A disjoint range beyond a seek says nothing about data at the playhead.
        return item.loadedTimeRanges.contains {
            let range = $0.timeRangeValue
            return range.containsTime(now) && range.end.seconds - now.seconds >= target
        }
    }

    static func configureBuffer(_ item: AVPlayerItem, path: NetworkPathFingerprint?) {
        let power = ProcessInfo.processInfo
        let duration = PlaybackNetwork.forwardBuffer(
            path, lowPower: power.isLowPowerModeEnabled, thermal: power.thermalState)
        if item.preferredForwardBufferDuration != duration { item.preferredForwardBufferDuration = duration }
    }

    func transfer(to prepared: AVPlayer, item: AVPlayerItem, speed: Float) {
        prepared.pause()
        prepared.isMuted = player.isMuted
        prepared.volume = player.volume
        prepared.defaultRate = speed
        prepared.preventsDisplaySleepDuringVideoPlayback = player.preventsDisplaySleepDuringVideoPlayback
        #if os(iOS)
        prepared.audiovisualBackgroundPlaybackPolicy = player.audiovisualBackgroundPlaybackPolicy
        #endif
        item.preferredForwardBufferDuration = 0
    }

    func limitHeight(_ heightLimit: Int) {
        guard let item = player.currentItem else { return }
        item.preferredMaximumResolution =
            heightLimit > 0 ? CGSize(width: heightLimit * 2, height: heightLimit) : .zero
    }

    func configure(controlled: Bool) {
        #if DEBUG && os(macOS)
        player.allowsExternalPlayback = !controlled && !LocalFiles.verifyingPlayback
        if LocalFiles.verifyingPlayback { player.isMuted = true }
        #else
        player.allowsExternalPlayback = !controlled
        #endif
        player.actionAtItemEnd = .pause
    }
}
