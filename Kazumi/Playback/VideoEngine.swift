import AVFoundation
import AVKit
import KazumiCore
import SwiftUI

@MainActor
protocol VideoEngine: AnyObject {
    var position: Double { get }
    var externalCaptions: Bool { get set }
    var duration: Double { get }
    var playing: Bool { get }
    func load(_ url: URL, userAgent: String?, referer: String?, resumeAt seconds: Double)
    func setPlaying(_ enabled: Bool)
    func seek(_ value: Double)
    func stop()
}

@MainActor @Observable
final class AppleEngine: VideoEngine {
    private(set) var player = AVPlayer()
    var output: PlayerOutput {
        PlayerOutput(player: player, surface: surface, position: position, failed: problem != nil, buffering: buffering)
    }
    private(set) var surface = AVPlayerLayer()
    var isSeeking: Bool { seeks.active }
    let resolution = ResolutionControl()
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var playing = false
    private(set) var buffering = false
    private(set) var ready = false
    private(set) var waitingForConnection = false
    var hasTimeline: Bool { ready || (waitingForConnection && duration > 0) }
    private(set) var ended = false
    private(set) var problem: String?
    private(set) var failure: PlaybackFailure?
    private(set) var buffered: Double = 0
    private let tracks: PlaybackTracks
    var audio: [String] { tracks.audio }
    var subtitles: [String] { tracks.subtitles }
    var audioIndex: Int? { tracks.audioIndex }
    var subtitleIndex: Int? { tracks.subtitleIndex }
    var showsAudioTracks: Bool { tracks.showsAudioTracks }
    var hasNoOfflineSubtitles: Bool { tracks.hasNoOfflineSubtitles }
    private(set) var videoSize: CGSize = .zero
    private(set) var hasNetworkStream = false
    var intendsPlayback: Bool { playing || (buffering && wasPlaying && problem == nil) }
    private var requiresReferrer = false
    private var relay: PlaybackRelay?
    private var mp4: MP4ResourceLoader?
    var usesRelay: Bool { relay != nil }
    var usesControlledTransport: Bool { usesRelay || mp4 != nil }
    var hasReadyMP4: Bool { ready && mp4?.isActive == true }
    var relayFailure: PlaybackFailure? { relay?.failure }
    func relayResumeReady(at point: Double) throws(PlaybackFailure) -> Bool {
        guard !isSeeking, output.hasItem, let result = relay?.resumeResult else { return false }
        try result.get()
        return (output.bufferedSeconds(at: point) ?? 0) >= 0.3
    }

    func closeTransport() {
        relay?.stop()
        mp4?.stop()
    }
    var speed: Float = 1 {
        didSet {
            player.defaultRate = speed
            if player.rate > 0 { player.rate = speed }
        }
    }
    var heightLimit: Int = 0 { didSet { output.limitHeight(heightLimit) } }
    var canDisableSubtitles: Bool { tracks.canDisableSubtitles }
    var externalCaptions: Bool {
        get { tracks.externalCaptions }
        set { tracks.externalCaptions = newValue }
    }
    @ObservationIgnored var onTick: (() -> Void)?
    @ObservationIgnored var onEnd: (() -> Void)?
    @ObservationIgnored var onReady: (() -> Void)?
    @ObservationIgnored var onPlaybackChange: (() -> Void)?
    private let events = PlayerEvents()
    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    var observationTokensForTesting: [(String, AnyObject)] { events.observationTokensForTesting }
    #endif
    @ObservationIgnored private var failureTask: Task<Void, Never>?
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var selectionTask: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    private let seeks = PlayerSeek()
    private var wasPlaying = false

    private let routing: CatalogRouting

    init(preferences: MediaPreferences = MediaPreferences(), routing: CatalogRouting = .shared) {
        self.routing = routing
        tracks = PlaybackTracks(preferences: preferences)
    }

    func load(_ url: URL, userAgent: String? = nil, referer: String? = nil, resumeAt seconds: Double = 0) {
        stop()
        guard PlaybackNetwork.allowsSystemPlayer(url, route: routing.route) else {
            fail(.init(.preparing, .init(.policy, proxy: true)))
            return
        }
        attach(PlayerMedia.mediaItem(url, userAgent: userAgent), url: url, referer: referer, resumeAt: seconds)
    }

    func load(_ relay: PlaybackRelay, for token: PlaybackToken, resumeAt seconds: Double) {
        stop()
        guard token == relay.token, relay.epoch == routing.snapshot.transportEpoch,
            let url = relay.localURL
        else {
            relay.stop()
            fail(.init(.preparing, .init(.policy)))
            return
        }
        self.relay = relay
        let item = PlayerMedia.relayItem(url)
        attach(item, url: url, referer: nil, resumeAt: seconds)
    }

    func load(_ reader: MP4RangeReader, resumeAt seconds: Double, permits: @escaping (PlaybackToken) -> Bool) {
        stop()
        guard reader.isActive, reader.epoch == routing.snapshot.transportEpoch,
            permits(reader.token)
        else {
            reader.stop()
            fail(.init(.preparing, .init(.policy, proxy: true)))
            return
        }
        let loader = MP4ResourceLoader(reader: reader, permits: permits)
        loader.hasEnoughBuffer = { [weak self] in self?.hasMP4Buffer == true }
        loader.onFailure = { [weak self, weak loader] failure in
            guard let self, let loader, self.mp4 === loader else { return }
            self.fail(failure)
        }
        mp4 = loader
        let asset = loader.asset()
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain
        attach(item, url: asset.url, referer: nil, resumeAt: seconds)
    }

    /// Keep the winning player's loaded segments and decoder. A player item must
    /// never be attached to a second AVPlayer, even briefly.
    func adopt(_ preview: MediaPreview, referer: String?) -> Bool {
        let prepared = preview.player
        guard PlaybackNetwork.allowsSystemPlayer(preview.url, route: routing.route),
            preview.layer.isReadyForDisplay, preview.layer.player === prepared,
            let item = prepared.currentItem, item.status == .readyToPlay, prepared !== player
        else {
            return false
        }
        stop()
        output.transfer(to: prepared, item: item, speed: speed)
        player = prepared
        surface = preview.layer
        attach(item, url: preview.url, referer: referer, resumeAt: preview.point)
        return true
    }

    private func attach(_ item: AVPlayerItem, url: URL, referer: String?, resumeAt seconds: Double) {
        let key = UUID()
        generation = key
        tracks.attach(player)
        // Apple's supported AVURLAsset options do not include arbitrary per-segment request headers.
        requiresReferrer = referer?.nonEmpty != nil
        if !url.isFileURL {
            // Read thermalState before subscribing, then reuse the item's normal
            // observer cleanup. A queued notification belongs to this item only.
            PlayerOutput.configureBuffer(item, path: routing.snapshot.path)
            events.watchPower { [weak self] in
                guard let self, self.generation == key else { return }
                self.updateBuffer(self.routing.snapshot.path)
            }
        }
        hasNetworkStream = !url.isFileURL && HLSGrant.hasPlaylistExtension(url)
        output.configure(controlled: usesControlledTransport)
        buffering = true
        wasPlaying = true
        if MediaTrackGroup.isOfflinePackage(url) {
            // Commit cached choices before AVPlayer can start loading the package.
            selectionTask = Task { [weak self] in
                await self?.loadTracks(for: item, key: key)
                guard let self, self.generation == key, !Task.isCancelled else { return }
                self.mount(item, url: url, key: key, resumeAt: seconds)
            }
        } else {
            mount(item, url: url, key: key, resumeAt: seconds)
        }
    }

    private func mount(_ item: AVPlayerItem, url: URL, key: UUID, resumeAt seconds: Double) {
        events.bind(player, item: item, watchStream: !url.isFileURL && !hasNetworkStream && !usesControlledTransport) {
            [weak self] event in
            guard let self, generation == key else { return }
            switch event {
            case .status: changedStatus(key: key, resumeAt: seconds)
            case .control: changedTimeControl(key: key)
            case .selection: tracks.refreshSelection()
            case .tick: tick(key: key)
            case .access:
                streamTask?.cancel()
                streamTask = Task { [weak self] in await self?.recognizeStream(key: key) }
            case .end:
                ended = true
                playing = false
                wasPlaying = false
                onEnd?()
            case .failure:
                if let current = player.currentItem { reportFailure(current, at: .segment, key: key) }
            }
        }
        if player.currentItem !== item { player.replaceCurrentItem(with: item) }
        output.limitHeight(heightLimit)
    }

    func updateBuffer(_ path: NetworkPathFingerprint?) {
        guard let item = player.currentItem, let asset = item.asset as? AVURLAsset, !asset.url.isFileURL else {
            return
        }
        PlayerOutput.configureBuffer(item, path: path)
        mp4?.resumeIfNeeded()
    }

    private var hasMP4Buffer: Bool { ready && !isSeeking && output.hasMP4Buffer }

    private func changedStatus(key: UUID, resumeAt: Double) {
        guard key == generation, let item = player.currentItem else { return }
        switch item.status {
        case .readyToPlay where !ready:
            if item.duration.seconds.isFinite { duration = max(0, item.duration.seconds) }
            ready = true
            videoSize = item.presentationSize
            // Avoid a second HLS seek to the frame just decoded by the probe.
            // Re-seeking can discard buffered segments and block the clock.
            let loaded = item.currentTime().seconds
            if loaded.isFinite, abs(loaded - resumeAt) < 0.2 {
                position = max(0, loaded)
            } else if resumeAt > 0 && (duration == 0 || resumeAt < duration - 0.5) {
                seek(resumeAt, beforeStart: usesControlledTransport)
            } else if resumeAt == 0, item.currentTime().seconds > 0 {
                seek(0)
            }
            if selectionTask == nil {
                selectionTask = Task { [weak self] in await self?.loadTracks(for: item, key: key) }
            } else {
                tracks.refreshSelection()
                if externalCaptions { tracks.suspendEmbeddedText() }
            }
            if wasPlaying { startIfReady() } else { buffering = false }
            resolution.inspect(player: player)
            onReady?()
        case .failed:
            reportFailure(item, at: .preparing, key: key)
        default: break
        }
    }

    private func changedTimeControl(key: UUID) {
        guard key == generation, problem == nil else { return }
        mp4?.resumeIfNeeded()
        let previous = playing
        playing = player.timeControlStatus == .playing
        buffering =
            !ready || player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            || (seeks.beforeStart == true && wasPlaying)
        if previous != playing { onPlaybackChange?() }
    }
    private func tick(key: UUID) {
        guard key == generation, ready, !seeks.active, let item = player.currentItem else { return }
        // A final tick can report zero while the failed item's error log is being read.
        guard failure == nil, item.status != .failed else { return }
        mp4?.resumeIfNeeded()
        let current = item.currentTime().seconds
        if current.isFinite { position = max(0, current) }
        if item.duration.seconds.isFinite { duration = max(0, item.duration.seconds) }
        if let range = item.loadedTimeRanges.last?.timeRangeValue, range.end.seconds.isFinite {
            buffered = range.end.seconds
        }
        if item.presentationSize != .zero { videoSize = item.presentationSize }
        onTick?()
    }
    private func reportFailure(_ item: AVPlayerItem, at stage: PlaybackStage, key: UUID) {
        failureTask?.cancel()
        failureTask = Task { [weak self] in
            let cause = await PlaybackFailure.media(item, at: stage)
            guard !Task.isCancelled, let self, self.generation == key, self.player.currentItem === item,
                self.failure == nil
            else { return }
            if let relay = self.relay, relay.epoch != self.routing.snapshot.transportEpoch { return }
            if self.mp4?.isActive == false { return }
            self.fail(self.relay?.failure ?? cause)
        }
    }

    private func fail(_ cause: PlaybackFailure) {
        closeTransport()
        failure = cause
        problem = cause.localizedDescription + (requiresReferrer ? " 该规则指定了 Referer，系统播放器无法保证传递该请求头。" : "");
        buffering = false;
        playing = false; wasPlaying = false
        player.pause()
        onPlaybackChange?()
    }

    private func startIfReady() {
        guard ready, wasPlaying, seeks.beforeStart != true, problem == nil else { return }
        player.playImmediately(atRate: speed)
    }

    func setPlaying(_ enabled: Bool) {
        wasPlaying = enabled && problem == nil
        if wasPlaying {
            if ended { seek(0) }
            startIfReady()
        } else {
            let wasAdvancing = playing
            playing = false
            if ready { buffering = false }
            player.pause()
            if wasAdvancing { onPlaybackChange?() }
        }
    }

    func seek(_ value: Double) {
        seek(value, beforeStart: false)
    }

    private func seek(_ value: Double, beforeStart: Bool) {
        guard value.isFinite else { return }
        ended = false
        let time = max(0, duration > 0 ? min(duration, value) : value)
        position = time
        // A suspended item has no AVPlayer seek to finish. Reopen at this point on resume.
        guard !waitingForConnection else { return }
        seeks.seek(player, to: time, beforeStart: beforeStart) { [weak self] completed, deferred in
            guard let self, mp4?.isActive != false else { return }
            if deferred {
                guard completed else {
                    fail(relayFailure ?? PlaybackFailure(.preparing, .init(.stall)))
                    return
                }
                startIfReady()
            }
            tick(key: generation)
        }
        mp4?.resumeIfNeeded()
    }
    private func loadTracks(for item: AVPlayerItem, key: UUID) async {
        await tracks.load(item)
        guard key == generation, !Task.isCancelled else { return }
        await recognizeStream(key: key)
    }

    private func recognizeStream(key: UUID) async {
        guard key == generation, ready, !hasNetworkStream, !usesControlledTransport,
            let item = player.currentItem, await PlayerMedia.isStream(item),
            !Task.isCancelled, key == generation, player.currentItem === item, item.status == .readyToPlay
        else { return }
        hasNetworkStream = true
    }

    func makeOfflinePreviewItem(for item: AVPlayerItem) async -> AVPlayerItem? {
        guard let asset = await PlayerMedia.offlineAsset(item), player.currentItem === item,
            ready, item.status == .readyToPlay, player.rate == 0, !player.isExternalPlaybackActive,
            !usesControlledTransport else { return nil }
        return tracks.preview(asset, for: item)
    }

    func select(_ index: Int?, subtitles: Bool) { tracks.select(index, subtitles: subtitles) }

    isolated deinit { stop() }

    func stop() { detach(waitingForConnection: false) }

    /// Retire the entire transport, retaining only the confirmed timeline for paused seeks.
    func suspendForConnection() { detach(waitingForConnection: true) }

    private func detach(waitingForConnection: Bool) {
        generation = UUID()
        closeTransport()
        relay = nil
        mp4 = nil
        seeks.invalidate()
        events.stop()
        failureTask?.cancel()
        failureTask = nil
        streamTask?.cancel()
        streamTask = nil
        selectionTask?.cancel()
        selectionTask = nil
        player.pause()
        resolution.detach()
        player.replaceCurrentItem(with: nil)
        tracks.reset()
        requiresReferrer = false
        self.waitingForConnection = waitingForConnection
        if !waitingForConnection || !ready {
            duration = 0
            position = 0
        }
        ready = false; playing = false; ended = false; problem = nil
        failure = nil
        wasPlaying = false; hasNetworkStream = false
        buffered = 0; buffering = false; videoSize = .zero
    }
}
