import AVFoundation
import AVKit
import KazumiCore
import SwiftUI

@MainActor
protocol VideoEngine: AnyObject {
    var position: Double { get }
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
    var displayedSize: CGSize? {
        surface.isReadyForDisplay ? player.currentItem?.presentationSize : nil
    }

    var externalPlayback: Bool { player.isExternalPlaybackActive }
    var volume: Float {
        get { player.volume }
        set { player.volume = newValue }
    }
    var muted: Bool {
        get { player.isMuted }
        set { player.isMuted = newValue }
    }
    var preventsDisplaySleep: Bool {
        get { player.preventsDisplaySleepDuringVideoPlayback }
        set { player.preventsDisplaySleepDuringVideoPlayback = newValue }
    }
    var continuesInBackground: Bool {
        get { player.audiovisualBackgroundPlaybackPolicy == .continuesIfPossible }
        set { player.audiovisualBackgroundPlaybackPolicy = newValue ? .continuesIfPossible : .automatic }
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
        if problem != nil, !time.isFinite || time < 0.1 { return position }
        return time.isFinite && time >= 0 ? time : position
    }

    var stalled: Bool {
        guard let item = player.currentItem else { return false }
        #if os(macOS)
        return problem != nil || buffering || item.isPlaybackBufferEmpty
            || MediaPreview.bufferedSeconds(item, at: mediaPosition) < 0.3
        #else
        if problem != nil { return true }
        guard player.timeControlStatus != .playing else { return false }
        return buffering || item.isPlaybackBufferEmpty
            || MediaPreview.bufferedSeconds(item, at: mediaPosition) < 0.3
        #endif
    }

    private(set) var surface = AVPlayerLayer()
    var isSeeking: Bool { pendingSeek != nil }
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
    private var groups: [AVMediaCharacteristic: MediaTrackGroup] = [:]
    var audio: [String] { groups[.audible]?.names ?? [] }
    var subtitles: [String] { groups[.legible]?.names ?? [] }
    var showsAudioTracks: Bool { audio.count > 1 || (!audio.isEmpty && groups[.audible]?.isOffline == true) }
    var hasNoOfflineSubtitles: Bool { groups[.legible]?.isOffline == true && subtitles.isEmpty }
    private(set) var audioIndex: Int?
    private(set) var subtitleIndex: Int?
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
        guard !isSeeking, hasItem, let result = relay?.resumeResult else { return false }
        try result.get()
        return (bufferedSeconds(at: point) ?? 0) >= 0.3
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
    var heightLimit: Int = 0 { didSet { applyHeightLimit() } }
    private let preferences: MediaPreferences
    var canDisableSubtitles: Bool { groups[.legible]?.allowsOff == true }
    private var suspendedSubtitle: Int?
    var externalCaptions = false {
        didSet {
            guard oldValue != externalCaptions, canDisableSubtitles else { return }
            if externalCaptions {
                suspendEmbeddedText()
            } else if let index = suspendedSubtitle {
                suspendedSubtitle = nil
                select(index, subtitles: true)
            }
        }
    }
    @ObservationIgnored var onTick: (() -> Void)?
    @ObservationIgnored var onEnd: (() -> Void)?
    @ObservationIgnored var onReady: (() -> Void)?
    @ObservationIgnored var onPlaybackChange: (() -> Void)?
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var notifications: [NSObjectProtocol] = []
    @ObservationIgnored private var timer: Any?
    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    /// The probes retain only weak references after returning from this accessor.
    var observationTokensForTesting: [(String, AnyObject)] {
        var tokens: [(String, AnyObject)] = observers.map { ("kvo", $0) }
        tokens += notifications.map { ("notification", $0 as AnyObject) }
        if let timer { tokens.append(("periodic", timer as AnyObject)) }
        return tokens
    }
    #endif
    @ObservationIgnored private var selectionTask: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var pendingSeek: (id: UUID, beforeStart: Bool)?
    private var wasPlaying = false

    init(preferences: MediaPreferences = MediaPreferences()) {
        self.preferences = preferences
    }

    static func mediaItem(_ url: URL, userAgent: String?) -> AVPlayerItem {
        let options: [String: Any] = userAgent.map { [AVURLAssetHTTPUserAgentKey: $0] } ?? [:]
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        item.audioTimePitchAlgorithm = .timeDomain
        return item
    }

    func load(_ url: URL, userAgent: String? = nil, referer: String? = nil, resumeAt seconds: Double = 0) {
        stop()
        guard PlaybackNetwork.allowsSystemPlayer(url, route: CatalogRouting.shared.route) else {
            fail(.init(.preparing, .init(.policy, proxy: true)))
            return
        }
        attach(Self.mediaItem(url, userAgent: userAgent), url: url, referer: referer, resumeAt: seconds)
    }

    func load(_ relay: PlaybackRelay, for token: PlaybackToken, resumeAt seconds: Double) {
        stop()
        guard token == relay.token, relay.epoch == CatalogRouting.shared.snapshot.transportEpoch,
            let url = relay.localURL
        else {
            relay.stop()
            fail(.init(.preparing, .init(.policy)))
            return
        }
        self.relay = relay
        let restrictions: AVAssetReferenceRestrictions = [
            .forbidCrossSiteReference, .forbidLocalReferenceToRemote, .forbidRemoteReferenceToLocal,
        ]
        let asset = AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: restrictions.rawValue])
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain
        attach(item, url: url, referer: nil, resumeAt: seconds)
    }

    func load(_ reader: MP4RangeReader, resumeAt seconds: Double, permits: @escaping (PlaybackToken) -> Bool) {
        stop()
        guard reader.isActive, reader.epoch == CatalogRouting.shared.snapshot.transportEpoch,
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
        guard PlaybackNetwork.allowsSystemPlayer(preview.url, route: CatalogRouting.shared.route),
            preview.layer.isReadyForDisplay, preview.layer.player === prepared,
            let item = prepared.currentItem, item.status == .readyToPlay, prepared !== player
        else {
            return false
        }
        stop()
        prepared.pause()
        prepared.isMuted = player.isMuted
        prepared.volume = player.volume
        prepared.defaultRate = speed
        prepared.preventsDisplaySleepDuringVideoPlayback = player.preventsDisplaySleepDuringVideoPlayback
        #if os(iOS)
        prepared.audiovisualBackgroundPlaybackPolicy = player.audiovisualBackgroundPlaybackPolicy
        #endif
        item.preferredForwardBufferDuration = 0
        player = prepared
        surface = preview.layer
        attach(item, url: preview.url, referer: referer, resumeAt: preview.point)
        return true
    }

    private func attach(_ item: AVPlayerItem, url: URL, referer: String?, resumeAt seconds: Double) {
        let key = UUID()
        generation = key
        // Apple's supported AVURLAsset options do not include arbitrary per-segment request headers.
        requiresReferrer = referer?.nonEmpty != nil
        if !url.isFileURL {
            // Read thermalState before subscribing, then reuse the item's normal
            // observer cleanup. A queued notification belongs to this item only.
            Self.configureBuffer(item, path: CatalogRouting.shared.snapshot.path)
            let changes = [
                Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification,
            ]
            for change in changes {
                notifications.append(
                    NotificationCenter.default.addObserver(forName: change, object: nil, queue: .main) {
                        [weak self] _ in
                        Task { @MainActor in
                            guard let self, self.generation == key else { return }
                            self.updateBuffer(CatalogRouting.shared.snapshot.path)
                        }
                    })
            }
        }
        hasNetworkStream = !url.isFileURL && HLSGrant.hasPlaylistExtension(url)
        #if DEBUG && os(macOS)
        player.allowsExternalPlayback = !usesControlledTransport && !LocalFiles.verifyingPlayback
        if LocalFiles.verifyingPlayback { player.isMuted = true }
        #else
        player.allowsExternalPlayback = !usesControlledTransport
        #endif
        player.actionAtItemEnd = .pause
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
        observers.append(
            item.observe(\.status, options: [.new, .initial]) { [weak self] _, _ in
                Task { @MainActor in self?.changedStatus(key: key, resumeAt: seconds) }
            })
        observers.append(
            player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.changedTimeControl(key: key) }
            })
        let center = NotificationCenter.default
        if !url.isFileURL, !hasNetworkStream, !usesControlledTransport {
            notifications.append(
                center.addObserver(forName: AVPlayerItem.newAccessLogEntryNotification, object: item, queue: .main) {
                    [weak self] _ in
                    Task { @MainActor in await self?.recognizeStream(key: key) }
                })
        }
        notifications.append(
            center.addObserver(
                forName: AVPlayerItem.mediaSelectionDidChangeNotification, object: item, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.generation == key else { return }
                    self.refreshSelection()
                }
            })
        notifications.append(
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) {
                [weak self] _ in
                Task { @MainActor in
                    guard let self, self.generation == key else { return }
                    self.ended = true
                    self.playing = false
                    self.wasPlaying = false
                    self.onEnd?()
                }
            })
        notifications.append(
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main)
            { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.generation == key else { return }
                    guard let item = self.player.currentItem else { return }
                    self.reportFailure(item, at: .segment, key: key)
                }
            })
        timer = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(key: key) }
        }
        if player.currentItem !== item { player.replaceCurrentItem(with: item) }
        applyHeightLimit()
    }

    private static func configureBuffer(_ item: AVPlayerItem, path: NetworkPathFingerprint?) {
        let power = ProcessInfo.processInfo
        let duration = PlaybackNetwork.forwardBuffer(
            path, lowPower: power.isLowPowerModeEnabled, thermal: power.thermalState)
        if item.preferredForwardBufferDuration != duration { item.preferredForwardBufferDuration = duration }
    }

    func updateBuffer(_ path: NetworkPathFingerprint?) {
        guard let item = player.currentItem, let asset = item.asset as? AVURLAsset, !asset.url.isFileURL else {
            return
        }
        Self.configureBuffer(item, path: path)
        mp4?.resumeIfNeeded()
    }

    private var hasMP4Buffer: Bool {
        guard ready, pendingSeek == nil, let item = player.currentItem, !item.isPlaybackBufferEmpty,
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
                refreshSelection()
                if externalCaptions { suspendEmbeddedText() }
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
            || (pendingSeek?.beforeStart == true && wasPlaying)
        if previous != playing { onPlaybackChange?() }
    }
    private func tick(key: UUID) {
        guard key == generation, ready, pendingSeek == nil, let item = player.currentItem else { return }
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
        Task { [weak self] in
            let cause = await PlaybackFailure.media(item, at: stage)
            guard let self, self.generation == key, self.player.currentItem === item,
                self.failure == nil
            else { return }
            if let relay = self.relay, relay.epoch != CatalogRouting.shared.snapshot.transportEpoch { return }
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
        guard ready, wasPlaying, pendingSeek?.beforeStart != true, problem == nil else { return }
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
        // A fresh controlled item must settle at the checkpoint before its clock
        // runs. A newer seek takes ownership of the pending start.
        let deferred = beforeStart || pendingSeek?.beforeStart == true
        let tolerance = deferred ? CMTime.zero : CMTime(seconds: 0.1, preferredTimescale: 600)
        // Keep an old periodic tick from replacing the new position during a seek.
        let token = UUID()
        pendingSeek = (token, deferred)
        player.seek(
            to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: tolerance,
            toleranceAfter: tolerance
        ) { [weak self] completed in
            Task { @MainActor in
                guard let self, self.pendingSeek?.id == token else { return }
                self.pendingSeek = nil
                guard self.mp4?.isActive != false else { return }
                if deferred {
                    guard completed else {
                        self.fail(self.relayFailure ?? PlaybackFailure(.preparing, .init(.stall)))
                        return
                    }
                    self.startIfReady()
                }
                self.tick(key: self.generation)
            }
        }
        mp4?.resumeIfNeeded()
    }
    private func applyHeightLimit() {
        guard let item = player.currentItem else { return }
        item.preferredMaximumResolution =
            heightLimit > 0 ? CGSize(width: heightLimit * 2, height: heightLimit) : .zero
    }

    private func loadTracks(for item: AVPlayerItem, key: UUID) async {
        for kind in [AVMediaCharacteristic.audible, .legible] {
            guard !Task.isCancelled else { return }
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: kind) else { continue }
            guard generation == key, !Task.isCancelled else { return }
            let tracks = MediaTrackGroup(group, kind: kind, asset: item.asset)
            groups[kind] = tracks
            let isText = kind == .legible
            tracks.apply(isText ? preferences.subtitles : preferences.audio, to: item)
            guard player.currentItem === item else { continue }
            refreshSelection()
            if isText && externalCaptions { suspendEmbeddedText() }
        }
        // An adopted player may already have emitted its first access log entry.
        await recognizeStream(key: key)
    }

    private func recognizeStream(key: UUID) async {
        // A media playlist need not have variants. Check the existing dynamic
        // video track against the asset's already-loaded, empty file track list.
        guard key == generation, ready, !hasNetworkStream, !usesControlledTransport,
            let item = player.currentItem, let asset = item.asset as? AVURLAsset, !asset.url.isFileURL,
            case .loaded(let tracks) = asset.status(of: .tracks), tracks.isEmpty,
            item.tracks.contains(where: { $0.isEnabled && $0.assetTrack?.mediaType == .video }),
            let type = await Self.playbackType(item), type == "VOD" || type == "LIVE",
            !Task.isCancelled, key == generation, player.currentItem === item, item.status == .readyToPlay
        else { return }
        hasNetworkStream = true
    }

    static func playbackType(_ item: AVPlayerItem) async -> String? {
        let log: AVPlayerItemAccessLog?
        #if compiler(>=6.4)
        if #available(iOS 27, macOS 27, *) {
            log = await item.accessLog
        } else {
            log = item.accessLog()
        }
        #else
        log = item.accessLog()
        #endif
        return log?.events.last?.playbackType
    }

    private func refreshSelection() {
        guard let item = player.currentItem else { return }
        audioIndex = groups[.audible]?.selectedIndex(in: item)
        subtitleIndex = groups[.legible]?.selectedIndex(in: item)
    }

    func makeOfflinePreviewItem(for item: AVPlayerItem) async -> AVPlayerItem? {
        guard player.currentItem === item, let asset = item.asset as? AVURLAsset,
            MediaTrackGroup.isOfflinePackage(asset.url), asset.assetCache?.isPlayableOffline == true,
            (try? await asset.load(.hasProtectedContent)) == false,
            !Task.isCancelled, player.currentItem === item, ready, item.status == .readyToPlay,
            player.rate == 0, !player.isExternalPlaybackActive, !usesControlledTransport
        else { return nil }

        // Mounting with automatic selection could request a rendition absent from the package.
        let preview = AVPlayerItem(asset: asset)
        for group in groups.values {
            let index = group.selectedIndex(in: item)
            guard group.isOffline, index != nil || group.allowsOff else { return nil }
            group.select(index, in: preview)
        }
        return preview
    }

    private func suspendEmbeddedText() {
        guard canDisableSubtitles else { return }
        suspendedSubtitle = subtitleIndex
        select(nil, subtitles: true)
    }

    func select(_ index: Int?, subtitles: Bool) {
        let key: AVMediaCharacteristic = subtitles ? .legible : .audible
        guard let item = player.currentItem, let group = groups[key] else { return }
        group.select(index, in: item)
        refreshSelection()
    }

    isolated deinit { stop() }

    func stop() { detach(waitingForConnection: false) }

    /// Retire the entire transport, retaining only the confirmed timeline for paused seeks.
    func suspendForConnection() { detach(waitingForConnection: true) }

    private func detach(waitingForConnection: Bool) {
        generation = UUID()
        closeTransport()
        relay = nil
        mp4 = nil
        pendingSeek = nil
        observers.removeAll()
        for token in notifications { NotificationCenter.default.removeObserver(token) }
        notifications.removeAll()
        if let timer { player.removeTimeObserver(timer); self.timer = nil }
        selectionTask?.cancel()
        selectionTask = nil
        player.pause()
        resolution.detach()
        player.replaceCurrentItem(with: nil)
        groups = [:]
        audioIndex = nil; subtitleIndex = nil
        suspendedSubtitle = nil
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
