import AVFoundation
import AVKit
import KazumiCore
import MediaPlayer
import SwiftUI

@MainActor @Observable
final class PlaybackSession: RendererPlayback, RoomPlayback, PlaybackCommandTarget, PlaybackLifecycleTarget,
    RemotePlaybackTarget, PlaybackSourceHost
{
    private let episode: PlaybackEpisode
    private let pipeline: PlaybackPipeline
    var queue: Playlist { episode.queue }
    var index: Int { episode.index }
    var engine: AppleEngine { episode.engine }
    let picture = PictureInPicture()
    let together = WatchTogether()
    let renderer: RendererSession
    private var preparation: PlaybackPreparation { episode.preparation }
    var resolvedURL: URL? { preparation.url }
    private var pendingResume: Double { preparation.position }
    private var openingPending: Bool { preparation.timeline.needsIntro }
    private var mp4: ProxyMP4Selection { pipeline.mp4 }
    var requiresMP4Proxy: Bool { mp4.required }
    var resolving: Bool { preparation.resolving }
    var comparingSources: Bool { preparation.comparing }
    private var coordinator: PlaybackRecoveryCoordinator { episode.coordinator }
    var recoveringSource: Bool { coordinator.recovering }
    var sourcePerformance: SourcePerformance? { preparation.performance }
    #if os(iOS)
    var standby: PlaybackStandby { coordinator.standby }
    #endif
    private var automaticSource: Bool { episode.automaticSource }
    var openingFailure: PlaybackFailure? { preparation.failure }
    var failure: PlaybackFailure? { openingFailure ?? coordinator.failure ?? engine.failure }
    var problem: String? { (openingFailure ?? coordinator.failure)?.localizedDescription }
    var notice: String?
    private let lifecycle: PlaybackLifecycle
    private let input: PlaybackControls
    var fill = false
    var controls: Bool {
        get { input.controls }
        set { input.controls = newValue }
    }
    var locked: Bool {
        get { input.locked }
        set { input.locked = newValue }
    }
    var showNext: Bool {
        get { input.showNext }
        set { input.showNext = newValue }
    }
    var endOfEpisodeSleep: Bool {
        get { input.endOfEpisodeSleep }
        set { input.endOfEpisodeSleep = newValue }
    }
    var seeking: Double? {
        get { input.drag.seeking }
        set { input.drag.seeking = newValue }
    }
    var allowsStreamPreview: Bool {
        get { input.drag.allowsStreamPreview }
        set { input.drag.allowsStreamPreview = newValue }
    }
    var banner: String? { input.banner }
    var stopAfterCurrent: Bool { input.stopAfterCurrent }
    var showingSheet: Bool { input.showingSheet }
    let overlays: EpisodeText
    var sleepTime: Date? { input.sleepTime }
    var onClose: (() -> Void)?
    private var model: AppModel? { episode.model }
    var observations: PlaybackObservations? { episode.observations }
    @ObservationIgnored private let remote: RemotePlayback
    private var startup: PlaybackStartupCoordinator { pipeline.startup }
    private var timers: PlaybackTimers { input.timers }
    var playbackToken: PlaybackToken { episode.playbackToken }
    func accepts(_ token: PlaybackToken) -> Bool { episode.accepts(token) }
    private(set) var finished: Bool {
        get { episode.finished }
        set { episode.finished = newValue }
    }
    private var closed: Bool { episode.closed }
    private var intent: PlaybackIntent { input.intent }

    var show: Show { episode.show }
    var track: PlayTrack { episode.track }
    var hasNext: Bool { episode.hasNext }
    var nextNumber: Int? { episode.nextNumber }
    var nextIsAdjacent: Bool { episode.nextIsAdjacent }
    var hasPrevious: Bool { episode.hasPrevious }
    var currentEpisodeLabel: String { episode.currentEpisodeLabel }
    var chapter: String { episode.chapter }
    var issue: String? {
        mp4.issue(
            text: problem ?? engine.problem, failure: failure, queue: queue, track: track,
            label: currentEpisodeLabel, confirmed: mp4ToConfirm != nil, permits: permitsRule)
    }
    var loadingText: String {
        PlaybackPresentation.loading(
            recovering: recoveringSource, comparing: comparingSources, resolving: resolving,
            search: queue.lookup, track: track)
    }
    var recoveryPosition: Double { engine.hasTimeline ? engine.position : pendingResume }
    var waitingID: UUID? {
        guard !locked, !showingSheet, !picture.active, !renderer.active, seeking == nil, issue == nil,
            resolving || (engine.buffering && (!engine.ready || engine.intendsPlayback))
        else { return nil }
        return preparation.waitID
    }
    var request: PlayRequest { episode.request }
    var currentRoad: Int? { episode.currentRoad }
    var upcomingSeconds: Int? { lifecycle.upcomingSeconds }
    func declineNext() { lifecycle.declineNext() }
    func playNextNow() { lifecycle.playNextNow() }

    var canSynchronize: Bool {
        !closed && !finished && !renderer.active && !renderer.preparing && engine.ready
            && issue == nil && (0.1...604_800).contains(engine.duration)
    }
    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    var testingRenderer = false
    #endif
    var castURL: URL? {
        guard allowsExport, !closed, !finished, engine.ready, issue == nil, !together.active, !picture.active,
            !engine.output.externalPlayback
        else { return nil }
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if testingRenderer && queue.isTest {
            return URL(string: "https://fixture-video.example.org/dusk.mp4?part=1&lang=zh")
        }
        #endif
        guard let resolvedURL, WebAddress.allowed(resolvedURL), resolvedURL.fragment == nil,
            resolvedURL.absoluteString.utf8.count < 16_384
        else { return nil }
        return resolvedURL
    }

    func prepareForRenderer() -> (position: Double, duration: Double) {
        together.leave()
        cancelScrubbing()
        play(false)
        return (engine.position, engine.duration)
    }

    func rendererChanged() {
        guard !closed, renderer.active else { return }
        if sleepTime != nil || endOfEpisodeSleep { timer(minutes: nil) }
        controls = true
        updateSystem()
        if !renderer.playing || episode.due {
            save()
        }
    }

    func returnedFromRenderer(position: Double, resume: Bool) {
        guard !closed else { return }
        controls = true
        guard engine.ready, issue == nil else {
            preparation.checkpoint(position)
            notice = "已断开投屏，请重新加载本机视频。"
            return
        }
        let reachedEnd = engine.duration > 0 && position >= engine.duration
        engine.seek(position)
        if reachedEnd {
            finished = true
            save(completed: true)
            showNext = hasNext
            updateSystem(playing: false)
        } else {
            save()
            play(resume)
        }
    }
    var viewingState: ViewingState {
        ViewingState(position: engine.position, paused: !intent.requested, duration: engine.duration)
    }

    var editingPosition: Bool { seeking != nil }

    func prepareToSync() -> Float {
        cancelScrubbing()
        fastForward(false)
        input.syncPlayback(false)
        let prior = engine.speed
        engine.speed = 1
        updateSystem(playing: false)
        return prior
    }

    func restoreSpeedAfterSync(_ speed: Float) {
        engine.speed = speed
        updateSystem()
    }

    func follow(_ action: RoomUpdate) {
        guard canSynchronize, together.phase == .joined, seeking == nil else { return }
        if let time = action.seekTo { engine.seek(time) }
        if let enabled = action.play {
            input.syncPlayback(enabled)
            if !enabled { controls = true }
            if let actor = action.actor, actor != together.nickname {
                flash(String(actor.prefix(16)) + (enabled ? " 开始播放" : " 暂停了播放"))
            }
        }
        save()
        updateSystem(playing: intent.shouldPlay)
        armDismissal()
    }

    init(
        queue: Playlist, textStorage: OverlayFiles = .shared, renderer: RendererSession = RendererSession(),
        resolutionLimit: Duration = .seconds(30), remote: RemotePlayback = RemotePlayback(),
        clock: PlaybackClock = .init(), routing: CatalogRouting = .shared,
        openRelay: @escaping PlaybackStartupCoordinator.OpenRelay = { try await PlaybackRelay.open($0) }
    ) {
        let engine = AppleEngine(routing: routing)
        let episode = PlaybackEpisode(
            queue: queue, engine: engine, renderer: renderer, clock: clock, routing: routing)
        self.episode = episode
        self.remote = remote
        let startup = PlaybackStartupCoordinator(
            clock: clock, limit: resolutionLimit, openRelay: openRelay, routing: routing)
        pipeline = PlaybackPipeline(episode: episode, startup: startup, picture: picture, routing: routing)
        input = PlaybackControls(pipeline: pipeline, together: together, remote: remote, clock: clock)
        lifecycle = PlaybackLifecycle(pipeline: pipeline, input: input)
        self.renderer = renderer
        self.overlays = EpisodeText(engine: engine, storage: textStorage)
        pipeline.host = self
        input.target = self
        lifecycle.target = self
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        let arguments = ProcessInfo.processInfo.arguments
        testingRenderer =
            queue.isTest && arguments.contains("-UITesting") && arguments.contains("-fixtureRenderer")
            && LocalFiles.root.lastPathComponent.hasPrefix("Test-")
        #endif
    }

    func start(_ app: AppModel) {
        guard !closed, !episode.started else { return }
        episode.start(app)
        SessionPlatform.start(engine) { [weak self] in self?.notice = "音频会话未能启动，请检查系统音频设置。" }
        remote.bind(self)
        coordinator.observeNetwork(lifecycle)
        open(index, resume: queue.request.restart ? 0 : nil, continuing: queue.lookup?.startupBudget)
        if queue.isTest { PlaybackPresentation.installFixture(overlays) }
    }

    func open(
        _ at: Int, resume: Double? = nil, startPlaying: Bool = true, keepChoice: Bool = false,
        continuing: RequestBudget? = nil, renewingRelay: Bool = false
    ) {
        guard !closed, !renderer.active, queue.tracks.indices.contains(at) else { return }
        renderer.invalidate()
        together.leave()
        input.begin(playing: startPlaying, keepChoice: keepChoice)
        startup.cancel()
        coordinator.startEpisode(renewingRelay: renewingRelay)
        preparation.begin(
            track: queue.tracks[at], entry: episode.entry, resume: resume,
            restore: UserDefaults.kazumi.playbackEnabled("resumePlayback"))
        lastInfuseAttemptFailed = false
        engine.stop()
        episode.index = at
        lifecycle.bind()
        overlays.open(
            show: show.id, number: track.number, temporary: queue.isTest,
            restore: UserDefaults.kazumi.playbackEnabled("rememberText"))
        mp4.dismiss()
        finished = false
        // Publish the new chapter before resolving its URL. The control center
        // must stop advancing the previous episode while the new one loads.
        remote.prepare(self)
        updateSystem(playing: false)
        pipeline.resolve(continuing: continuing, renewingRelay: renewingRelay)
    }

    var activity: PlaybackActivity {
        PlaybackActivity(
            intent: intent, showingSheet: showingSheet, scrubbing: seeking != nil,
            busy: input.fastForwarding || renderer.active || renderer.preparing || together.active)
    }

    func sourceChanged(_ change: SourceChange) {
        switch change {
        case .retrying: timers.bind(input); controls = true
        case .stopped: controls = true; updateSystem(playing: false)
        case .rebound: controls = true; lifecycle.bind()
        case .exhausted:
            controls = true
            flash("自动恢复已停止，请重试或手动选择来源")
        case let .renew(budget):
            let resume = recoveryPosition
            save(playbackPosition: resume)
            open(index, resume: resume, keepChoice: true, continuing: budget, renewingRelay: true)
        }
    }

    var mp4ToConfirm: PlaybackToken? { mp4.confirmable(track, accepts: accepts, permits: permitsRule) }

    func confirmMP4(_ token: PlaybackToken) {
        guard mp4ToConfirm == token, !showingSheet else { return }
        episode.queue.lookup = nil
        episode.queue.manualRuleSelection = true
        episode.automaticSource = false
        mp4.confirm()
        retry()
    }

    func failOpening(_ failure: PlaybackFailure, preserveCheckpoint: Bool = false) {
        pipeline.failOpening(failure, preserveCheckpoint: preserveCheckpoint)
    }

    func continueWaiting() {
        guard waitingID != nil else { return }
        coordinator.continueWaiting()
        preparation.extendWait()
        if startup.budget != nil { startup.extend(pipeline) }
        armDismissal()
    }

    func advanceEpisode(userInitiated: Bool) { select(index + 1, userInitiated: userInitiated) }

    func reloadEpisode(resume: Double?, playing: Bool, continuing: RequestBudget?) {
        open(index, resume: resume, startPlaying: playing, keepChoice: true, continuing: continuing)
    }

    func selectAdjacent(next: Bool) {
        guard next ? hasNext : hasPrevious else { return }
        select(index + (next ? 1 : -1))
    }

    func select(_ newIndex: Int, fromBeginning: Bool = false, userInitiated: Bool = true) {
        guard !closed, !renderer.active, !renderer.preparing, queue.tracks.indices.contains(newIndex) else {
            return
        }
        save()
        mp4.reset()
        episode.queue.manualRuleSelection = userInitiated && !automaticSource && queue.binding != nil
        // A deliberate restart also includes the opening credits.
        open(newIndex, resume: fromBeginning ? 0 : nil)
    }

    func replace(_ fresh: Playlist, continuing: RequestBudget? = nil) {
        guard !closed, !renderer.active, !renderer.preparing else { return }
        let same = fresh.show.id == show.id && fresh.tracks[fresh.initial].number == track.number
        let position = same && !finished && !openingPending ? recoveryPosition : nil
        let resumePlaying = same ? intent.requested : true
        save()
        mp4.reset()
        episode.automaticSource = fresh.lookup != nil && fresh.binding?.requiresExplicitNumbers == true
        episode.queue = fresh
        episode.index = fresh.initial
        open(
            index, resume: position, startPlaying: resumePlaying, keepChoice: same,
            continuing: continuing ?? fresh.lookup?.startupBudget)
    }

    func switchRoad(_ next: Int) {
        guard var binding = queue.binding, let rule = track.rule else { return }
        binding.road = next
        binding.roadName = nil
        binding.numbering = binding.requiresExplicitNumbers == true ? .labels : nil
        do {
            var selected = try Playlist.provider(request, rule: rule, match: binding, roads: queue.roads)
            selected.manualRuleSelection = true
            replace(selected)
        } catch {
            notice = readableError(error)
        }
    }

    func retry() {
        let resume = recoveryPosition
        save()
        open(index, resume: openingPending ? nil : resume, startPlaying: intent.requested, keepChoice: true)
    }

    func save(completed: Bool = false, playbackPosition: Double? = nil) {
        episode.save(completed: completed, playbackPosition: playbackPosition)
    }

    func play(_ enabled: Bool) { input.play(enabled) }
    func restartCurrent() { open(index, resume: 0) }
    func toggle() { input.toggle() }
    func jump(_ seconds: Double) { input.jump(seconds) }
    func seek(to time: Double) { input.seek(to: time) }
    var scrubReturnTime: Double? { input.scrubReturnTime }
    func returnFromScrub() { input.returnFromScrub() }
    func clearScrubReturn() { input.clearScrubReturn() }
    func scrubbing(_ active: Bool) { input.scrubbing(active) }
    func cancelScrubbing() { input.cancelScrubbing() }

    #if os(iOS)
    func setBackgroundAudio(_ enabled: Bool) { input.setBackgroundAudio(enabled) }
    func enteringForeground() { input.enteringForeground() }
    func enteringBackground(
        automaticPicture: Bool, grace: Duration = .seconds(2), clock: PlaybackClock = .init()
    ) async {
        await input.enteringBackground(automaticPicture: automaticPicture, grace: grace, clock: clock)
    }
    #endif

    func interruption(began: Bool, mayResume: Bool) { input.interruption(began: began, mayResume: mayResume) }
    func outputDisconnected() { input.outputDisconnected() }
    func modal(_ open: Bool) { input.modal(open) }
    func showControls() { input.showControls() }
    func armDismissal() { input.armDismissal() }
    func flash(_ text: String) { input.flash(text) }
    func fastForward(_ active: Bool) { input.fastForward(active) }
    func timer(minutes: Int?) { input.timer(minutes: minutes) }

    private(set) var lastInfuseAttemptFailed = false
    var allowsExport: Bool {
        !requiresMP4Proxy && !engine.usesControlledTransport && !engine.waitingForConnection
            && pipeline.routing.route == .system
    }

    func external(includeSubtitle: Bool = false) async {
        guard allowsExport, !renderer.active, !renderer.preparing else { return }
        guard let url = resolvedURL, !url.isFileURL, let model else {
            notice = "Infuse 需要可直接访问的网络视频地址。"
            return
        }
        let position = recoveryPosition
        let token = playbackToken
        together.leave()
        coordinator.cancel()
        input.handoff(true)
        save()
        do {
            let info = try InfuseTicket(
                url: url, title: show.title + " - E" + String(track.number), seconds: position,
                subtitle: includeSubtitle ? overlays.remoteSubtitle : nil)
            let launched = await model.launchInfuse(info, for: show, episode: track.number)
            guard accepts(token) else { return }
            lastInfuseAttemptFailed = !launched
            if launched {
                input.handoff(false, launched: true)
                onClose?()
            } else {
                notice = "没有找到可用的 Infuse。已保留内置播放器。"
                input.handoff(false)
            }
        } catch {
            guard accepts(token) else { return }
            notice = readableError(error)
            input.handoff(false)
        }
    }
    func updateSystem(playing: Bool? = nil) { input.updateSystem(playing: playing) }

    // No progress writes or global audio changes from a late deinitializer.
    isolated deinit {
        if !closed, episode.started {
            episode.close()
            startup.cancel()
            timers.stop()
            picture.stop()
            renderer.invalidate()
            overlays.end()
            engine.stop()
        }
    }

    func stop() {
        guard !closed else { return }
        clearScrubReturn()
        together.leave()
        save()
        renderer.invalidate()
        episode.close()
        startup.cancel()
        timers.stop()
        picture.stop()
        overlays.end()
        engine.stop()
        remote.unbind()
        SessionPlatform.stop()
    }
}

// MARK: - Automatic media selection and recovery

extension PlaybackSession {
    func networkChanged(configurationChanged: Bool, snapshot: NetworkSnapshot) {
        lifecycle.networkChanged(configurationChanged: configurationChanged, snapshot: snapshot)
    }
    func resumeConnection() -> Bool { lifecycle.resumeConnection() }

    func permitsRule(_ rule: SourceRule) -> Bool { pipeline.permitsRule(rule) }
    var canAutoSelect: Bool { pipeline.canAutoSelect }
    var mayPrepareStandby: Bool { pipeline.mayPrepareStandby }

    #if os(macOS)
    func macPreviewSettingChanged() { lifecycle.macPreviewSettingChanged() }
    #endif
}

extension PlaybackSession {
    // The native surface stays installed for every fallback. Its video feed
    // handles transient display conditions such as PiP, heat and subtitles.
    var enhanceOnlineVideo: Bool {
        engine.resolution.enhanceOnline && engine.hasNetworkStream && engine.ready
            && !engine.ended && !finished && issue == nil && !renderer.active && !renderer.preparing
    }
}
