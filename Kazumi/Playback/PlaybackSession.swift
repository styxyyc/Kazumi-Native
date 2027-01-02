import AVFoundation
import AVKit
import KazumiCore
import MediaPlayer
import SwiftUI

@MainActor @Observable
final class PlaybackSession: RendererPlayback, RoomPlayback, PlaybackTimerTarget, PlaybackPathObserver,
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
    private var awaitingFrame: Bool { preparation.timeline.awaitingFrame }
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
    var controls = true
    var fill = false
    var locked = false
    var seeking: Double? {
        didSet { if seeking == nil { allowsStreamPreview = false } }
    }
    @ObservationIgnored private var scrubStart: Double?
    private var returnPoint: Double?
    var allowsStreamPreview = false
    var banner: String?
    var showNext = false
    private(set) var stopAfterCurrent = false
    var showingSheet = false
    let overlays: EpisodeText
    var sleepTime: Date?
    var endOfEpisodeSleep = false
    var onClose: (() -> Void)?
    private var model: AppModel? { episode.model }
    var observations: PlaybackObservations? { episode.observations }
    @ObservationIgnored private let remote: RemotePlayback
    private var startup: PlaybackStartupCoordinator { pipeline.startup }
    private let timers: PlaybackTimers
    var playbackToken: PlaybackToken { episode.playbackToken }
    func accepts(_ token: PlaybackToken) -> Bool { episode.accepts(token) }
    var finished: Bool {
        get { episode.finished }
        set { episode.finished = newValue }
    }
    private var closed: Bool { episode.closed }
    private var intent = PlaybackIntent()
    @ObservationIgnored private var priorSpeed: Float?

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
    private var entry: LibraryEntry? { episode.entry }
    private var autoplay: Bool { UserDefaults.kazumi.playbackEnabled("autoNext") }
    private var timing: EpisodeTiming { episode.timing }
    private var nextAllowed: Bool {
        nextIsAdjacent && !stopAfterCurrent && !endOfEpisodeSleep && !together.active && !renderer.active
            && !renderer.preparing && autoplay
    }
    var upcomingSeconds: Int? {
        guard !closed, !finished, !locked, !showingSheet, !picture.active, seeking == nil,
            engine.ready, issue == nil, nextAllowed
        else { return nil }
        return timing.secondsToNext(position: engine.position, speed: Double(engine.speed))
    }

    func declineNext() {
        guard upcomingSeconds != nil else { return }
        stopAfterCurrent = true
        flash("本集结束后暂停")
    }

    func playNextNow() {
        guard upcomingSeconds != nil else { return }
        didFinish(advanceRequested: true)
    }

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
        intent.hold(.sheet, false)
        intent.request(false)
        engine.setPlaying(false)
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
            intent.request(enabled)
            intent.hold(.sheet, false)
            engine.setPlaying(intent.shouldPlay)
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
        let episode = PlaybackEpisode(queue: queue, engine: engine, renderer: renderer, clock: clock, routing: routing)
        self.episode = episode
        timers = PlaybackTimers(clock: clock)
        self.remote = remote
        let startup = PlaybackStartupCoordinator(clock: clock, limit: resolutionLimit, openRelay: openRelay, routing: routing)
        pipeline = PlaybackPipeline(episode: episode, startup: startup, picture: picture, routing: routing)
        self.renderer = renderer
        self.overlays = EpisodeText(engine: engine, storage: textStorage)
        pipeline.host = self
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
        coordinator.observeNetwork(self)
        open(index, resume: queue.request.restart ? 0 : nil, continuing: queue.lookup?.startupBudget)
        if queue.isTest { PlaybackPresentation.installFixture(overlays) }
    }

    private func bindPlaybackEvents() {
        let token = playbackToken
        episode.bind()
        timers.bind(self)
        engine.onReady = { [weak self] in
            guard let self, self.accepts(token) else { return }
            self.didBecomeReady()
        }
        engine.onTick = { [weak self] in
            guard let self, self.accepts(token) else { return }
            self.tick()
        }
        engine.onEnd = { [weak self] in
            guard let self, self.accepts(token), self.intent.shouldPlay, !self.engine.isSeeking else { return }
            self.didFinish()
        }
        engine.onPlaybackChange = { [weak self] in
            guard let self, self.accepts(token), !self.renderer.active else { return }
            if self.issue != nil {
                self.observations?.fail(self.failure)
                if let failure = self.engine.failure, !self.engine.ready {
                    if self.pipeline.tryNextSource(after: failure) { return }
                    self.startup.cancel()
                }
                self.together.leave()
                self.controls = true
            }
            self.updateSystem()
        }
    }

    func open(
        _ at: Int, resume: Double? = nil, startPlaying: Bool = true, keepChoice: Bool = false,
        continuing: RequestBudget? = nil, renewingRelay: Bool = false
    ) {
        guard !closed, !renderer.active, queue.tracks.indices.contains(at) else { return }
        renderer.invalidate()
        together.leave()
        fastForward(false)
        intent.open(playing: startPlaying, sheet: showingSheet)
        startup.cancel()
        coordinator.startEpisode(renewingRelay: renewingRelay)
        preparation.begin(
            track: queue.tracks[at], entry: entry, resume: resume,
            restore: UserDefaults.kazumi.playbackEnabled("resumePlayback"))
        lastInfuseAttemptFailed = false
        engine.stop()
        episode.index = at
        bindPlaybackEvents()
        overlays.open(
            show: show.id, number: track.number, temporary: queue.isTest,
            restore: UserDefaults.kazumi.playbackEnabled("rememberText"))
        mp4.dismiss()
        finished = false
        showNext = false
        if !keepChoice { stopAfterCurrent = false }
        seeking = nil
        controls = true
        // Publish the new chapter before resolving its URL. The control center
        // must stop advancing the previous episode while the new one loads.
        remote.prepare(self)
        updateSystem(playing: false)
        pipeline.resolve(continuing: continuing, renewingRelay: renewingRelay)
    }

    var activity: PlaybackActivity {
        PlaybackActivity(intent: intent, showingSheet: showingSheet, scrubbing: seeking != nil,
            busy: priorSpeed != nil || renderer.active || renderer.preparing || together.active)
    }

    func sourceChanged(_ change: SourceChange) {
        switch change {
        case .retrying: timers.bind(self); controls = true
        case .stopped: controls = true; updateSystem(playing: false)
        case .rebound: controls = true; bindPlaybackEvents()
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

    private func didBecomeReady() {
        observations?.reached(.preparing)
        if engine.hasReadyMP4 { observations?.receivedMP4Data() }
        let seek = preparation.ready(bound: queue.binding != nil && track.rule != nil, opening: Double(timing.opening))
        startup.ready(waitForFrame: awaitingFrame && startup.automatic && intent.shouldPlay)
        episode.queue.lookup = nil
        pipeline.monitor()
        if let seek { engine.seek(seek) }
        if !queue.isTest {
            if !awaitingFrame, queue.binding != nil, let rule = track.rule { model?.ruleStore.rememberSuccess(rule) }
            // Manual choices count even when paused. An automatic match needs a decoded frame.
            if !automaticSource || !awaitingFrame { episode.rememberSource() }
        }
        if coordinator.refreshedAddress {
            if !engine.usesRelay { showAddressRefresh() }
        } else if coordinator.didSwitch {
            flash("已切换到 " + track.provider + "，从 " + MediaTime.string(pendingResume) + " 继续播放")
        } else if pendingResume > 0 && engine.duration > pendingResume {
            flash("已跳至 " + MediaTime.string(pendingResume))
        }
        if !intent.shouldPlay { engine.setPlaying(false) }
        updateSystem()
        armDismissal()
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

    private func showAddressRefresh() {
        flash("已刷新本集播放地址，从 " + MediaTime.string(pendingResume) + " 继续播放")
    }

    private func tick() {
        guard !closed, !renderer.active, !finished, seeking == nil, engine.ready else { return }
        let frame: PlaybackPreparation.Frame
        do {
            frame = try preparation.observe(engine, refreshed: coordinator.refreshedAddress, observations: observations)
        } catch {
            failOpening(error, preserveCheckpoint: true)
            return
        }
        guard frame != .waitingForData else { return }
        if frame == .first, let rule = track.rule {
            startup.cancel()
            if coordinator.refreshedAddress && engine.usesRelay { showAddressRefresh() }
            if !queue.isTest {
                model?.ruleStore.rememberSuccess(rule)
                if automaticSource { episode.rememberSource() }
            }
        }
        if engine.position > 0.5, episode.due {
            save()
            updateSystem()
        }
        if engine.playing, nextAllowed {
            let policy = timing
            if policy.closing > 0, engine.position >= policy.transition { didFinish() }
        }
    }

    private func didFinish(advanceRequested: Bool = false) {
        guard !finished, !closed, !renderer.active else { return }
        let advance = nextAllowed
        together.leave()
        coordinator.cancel()
        startup.cancel()
        finished = true
        engine.setPlaying(false)
        engine.closeTransport()
        save(completed: true)
        if endOfEpisodeSleep {
            endOfEpisodeSleep = false
            controls = true
            flash("本集已结束")
        } else if advance {
            select(index + 1, userInitiated: advanceRequested)
        } else {
            controls = true; showNext = hasNext
        }
        updateSystem()
    }

    func save(completed: Bool = false, playbackPosition: Double? = nil) {
        episode.save(completed: completed, playbackPosition: playbackPosition)
    }

    func play(_ enabled: Bool) {
        guard !closed else { return }
        if renderer.active { renderer.play(enabled); return }
        if enabled && renderer.stage == .loading { return }
        intent.request(enabled)
        if mp4ToConfirm != nil { return }
        if resumeConnection() { return }
        if enabled && issue != nil {
            retry()
            return
        }
        if !enabled {
            if engine.ready { startup.cancel() }
            coordinator.cancel()
            fastForward(false)
        }
        if enabled && finished {
            if engine.usesControlledTransport { open(index, resume: 0); return }
            finished = false; showNext = false
            stopAfterCurrent = false
            engine.seek(0)
        }
        engine.setPlaying(intent.shouldPlay)
        together.localChange(seek: false)
        if !enabled { save(); controls = true }
        updateSystem(playing: intent.shouldPlay)
        armDismissal()
    }
    func toggle() {
        play(renderer.active ? !renderer.playing : (finished || issue != nil || !intent.requested))
    }
    func jump(_ seconds: Double) {
        guard !closed, seconds.isFinite, seconds != 0, abs(seconds) < 1_000_000 else { return }
        if renderer.active { renderer.seek(to: renderer.position + seconds); return }
        guard engine.hasTimeline, renderer.stage != .loading else { return }
        let start = engine.position
        let duration = engine.duration
        if duration > 0, (seconds < 0 && start == 0) || (seconds > 0 && start >= duration) {
            let edge = seconds < 0 ? "片头" : "片尾"
            flash("已在\(edge) · \(MediaTime.string(min(start, duration)))")
            return
        }

        // The engine records the clamped target synchronously, including during rapid taps.
        seek(to: start + seconds)
        let target = engine.position
        guard duration > 0, target != start else { return }
        let direction = target > start ? "前进" : "后退"
        let distance = abs(target - start)
        let amount = distance < 1 ? "不足 1" : distance.formatted(.number.precision(.fractionLength(0...1)))
        flash("\(direction) \(amount) 秒 · \(MediaTime.string(target))")
    }

    func seek(to time: Double) {
        guard !closed, time.isFinite else { return }
        clearScrubReturn()
        if renderer.active { renderer.seek(to: time); return }
        guard engine.hasTimeline, renderer.stage != .loading else { return }
        coordinator.prepareForSeek(keepStandby: mayKeepStandbyForSeek)
        coordinator.committedSeek()
        if finished { finished = false; showNext = false }
        engine.seek(time)
        together.localChange(seek: true)
        save()
        updateSystem()
        armDismissal()
    }

    private var canReturnFromScrub: Bool {
        guard engine.output.hasFiniteDuration else { return false }
        return !closed && !finished && !locked && !showingSheet && !together.active
            && !renderer.active && !renderer.preparing && !picture.active && !engine.output.externalPlayback
            && engine.ready && issue == nil
    }

    var scrubReturnTime: Double? {
        guard let returnPoint, seeking == nil, canReturnFromScrub else { return nil }
        return returnPoint
    }

    func returnFromScrub() {
        guard let time = scrubReturnTime else { return }
        seek(to: time)
    }

    func clearScrubReturn() {
        timers.cancelScrubReturn()
        scrubStart = nil
        returnPoint = nil
    }

    func scrubbing(_ active: Bool) {
        guard !closed, !renderer.active else { return }
        if active {
            clearScrubReturn()
            guard engine.hasTimeline, engine.duration > 0 else { return }
            // A slider may have already written the new value into seeking.
            if canReturnFromScrub { scrubStart = engine.position }
            coordinator.prepareForSeek(keepStandby: mayKeepStandbyForSeek)
            intent.hold(.scrub, true)
            fastForward(false)
            engine.setPlaying(false)
            allowsStreamPreview = engine.hasNetworkStream
            if seeking == nil { seeking = engine.position }
            timers.keepVisible()
        } else {
            guard let time = seeking else { return }
            coordinator.committedSeek()
            finished = false; showNext = false
            engine.seek(time)
            seeking = nil
            // seek records the clamped target immediately, even if the frame is still loading.
            if let start = scrubStart, time.isFinite, abs(engine.position - start) >= 10, canReturnFromScrub {
                returnPoint = start
                timers.expireScrubReturn(in: self)
            }
            scrubStart = nil
            intent.hold(.scrub, false)
            save()
            applyIntent()
            together.localChange(seek: true)
            updateSystem()
            armDismissal()
        }
    }
    func cancelScrubbing() {
        clearScrubReturn()
        guard seeking != nil else { return }
        seeking = nil
        intent.hold(.scrub, false)
        applyIntent()
    }

    #if os(iOS)
    func setBackgroundAudio(_ enabled: Bool) {
        engine.output.continuesInBackground = enabled
    }

    private var canContinueInBackground: Bool {
        renderer.active || picture.active || engine.output.externalPlayback
            || engine.output.continuesInBackground
    }

    func enteringForeground() { intent.enterForeground() }

    func enteringBackground(
        automaticPicture: Bool, grace: Duration = .seconds(2), clock: PlaybackClock = .init()
    ) async {
        guard !closed, !Task.isCancelled else { return }
        coordinator.cancel()
        let token = playbackToken
        let ticket = intent.enterBackground()
        if !canContinueInBackground && automaticPicture && picture.possible {
            do { try await clock.sleep(for: grace) } catch { return }
        }
        guard !Task.isCancelled, accepts(token),
            intent.finishGrace(ticket, canContinue: canContinueInBackground)
        else { return }
        play(false)
    }
    #endif

    private func applyIntent() {
        guard !closed, !renderer.active, !finished else { return }
        if resumeConnection() { return }
        guard issue == nil || !intent.shouldPlay else { return }
        engine.setPlaying(intent.shouldPlay)
        updateSystem(playing: intent.shouldPlay)
        if intent.shouldPlay { armDismissal() }
    }

    func interruption(began: Bool, mayResume: Bool) {
        guard !closed, !renderer.active else { return }
        if began {
            allowsStreamPreview = false
            intent.interrupt(sharing: together.active)
            together.leave()
            coordinator.cancel()
            fastForward(false)
            if engine.ready { startup.cancel() }
            controls = true
            save()
        } else {
            guard intent.resumeAudio(allowed: mayResume) else { return }
        }
        applyIntent()
    }

    func outputDisconnected() {
        guard !closed, !renderer.active else { return }
        allowsStreamPreview = false
        together.leave()
        if intent.requested || engine.intendsPlayback {
            play(false)
            flash("音频设备已断开")
        }
    }

    func modal(_ open: Bool) {
        guard !closed, showingSheet != open else { return }
        showingSheet = open
        intent.hold(.sheet, open && !renderer.active && !together.active)
        guard !renderer.active else { return }
        if open {
            coordinator.cancel(keepReady: true)
            timers.keepVisible()
            fastForward(false)
            if together.active { return }
            if engine.ready { startup.cancel() }
            save()
        }
        applyIntent()
    }

    func showControls() {
        controls.toggle()
        if controls { armDismissal() }
    }

    func armDismissal() { timers.armDismissal(self) }
    var canDismissControls: Bool {
        guard PlaybackPresentation.permitsDismissal(changed: index != queue.initial) else { return false }
        return engine.playing && seeking == nil && !showingSheet && issue == nil
    }

    func sleepTimerExpired() {
        together.leave()
        play(false)
        sleepTime = nil
        flash("定时暂停")
    }

    func flash(_ text: String) { timers.flash(text, in: self) }

    func fastForward(_ active: Bool) {
        if active && engine.playing && priorSpeed == nil && !together.active && !renderer.active {
            priorSpeed = engine.speed
            engine.speed = engine.speed >= 2 ? 3 : 2
            flash(engine.speed.formatted() + "× 快进")
            updateSystem()
        } else if !active, let old = priorSpeed {
            engine.speed = old; priorSpeed = nil; banner = nil
            updateSystem()
        }
    }
    func timer(minutes: Int?) { timers.setSleep(minutes, in: self) }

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
        intent.hold(.handoff, true)
        applyIntent()
        save()
        do {
            let info = try InfuseTicket(
                url: url, title: show.title + " - E" + String(track.number), seconds: position,
                subtitle: includeSubtitle ? overlays.remoteSubtitle : nil)
            let launched = await model.launchInfuse(info, for: show, episode: track.number)
            guard accepts(token) else { return }
            lastInfuseAttemptFailed = !launched
            if launched {
                intent.request(false)
                intent.hold(.handoff, false)
                onClose?()
            } else {
                notice = "没有找到可用的 Infuse。已保留内置播放器。"
                intent.hold(.handoff, false)
                applyIntent()
            }
        } catch {
            guard accepts(token) else { return }
            notice = readableError(error)
            intent.hold(.handoff, false)
            applyIntent()
        }
    }
    func updateSystem(playing: Bool? = nil) {
        guard !closed else { return }
        if renderer.active {
            remote.update(
                title: show.title, chapter: chapter, time: renderer.position, duration: renderer.duration,
                rate: renderer.playing && !renderer.unavailable ? 1 : 0, hasNext: false, hasPrevious: false)
            return
        }
        let advancing = engine.ready && issue == nil && !finished && (playing ?? engine.playing)
        remote.update(
            title: show.title, chapter: chapter, time: engine.position, duration: engine.duration,
            rate: advancing ? engine.speed : 0, hasNext: hasNext, hasPrevious: hasPrevious)
    }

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
    func updatePlaybackBuffer(_ path: NetworkPathFingerprint?) { engine.updateBuffer(path) }

    func networkChanged(configurationChanged: Bool, snapshot: NetworkSnapshot = CatalogRouting.shared.snapshot) {
        guard !closed, !track.url.isFileURL else { return }
        allowsStreamPreview = false
        if mp4.isStale(snapshot.transportEpoch) {
            failOpening(.init(.preparing, .init(.policy, proxy: true)))
            return
        }
        queue.lookup?.cancelPending()
        let requiresNewAsset =
            engine.usesControlledTransport || (requiresMP4Proxy && resolving)
            || (configurationChanged && snapshot.route != .system && resolvedURL != nil)
        guard requiresNewAsset || engine.waitingForConnection || (resolving && !engine.ready) else { return }
        if engine.ready {
            save()
            preparation.checkpoint(engine.position)
        }
        if requiresNewAsset && (finished || !intent.shouldPlay || snapshot.path?.status == .unsatisfied) {
            startup.cancel()
            coordinator.stopMonitoring()
            engine.suspendForConnection()
            preparation.suspend()
        }
        if engine.waitingForConnection {
            preparation.connectionChanged(snapshot.path)
            if snapshot.path?.status == .unsatisfied { return }
            guard !finished else { return }
            _ = resumeConnection()
            return
        }
        open(
            index, resume: openingPending ? nil : pendingResume, startPlaying: intent.requested,
            keepChoice: true, continuing: startup.budget)
    }

    private func resumeConnection() -> Bool {
        guard engine.waitingForConnection, intent.shouldPlay, !closed, !renderer.active else { return false }
        guard pipeline.routing.snapshot.path?.status != .unsatisfied else {
            preparation.connectionChanged(pipeline.routing.snapshot.path)
            return true
        }
        open(index, resume: finished ? 0 : recoveryPosition, keepChoice: true)
        return true
    }

    func permitsRule(_ rule: SourceRule) -> Bool { pipeline.permitsRule(rule) }
    var canAutoSelect: Bool { pipeline.canAutoSelect }
    var mayPrepareStandby: Bool { pipeline.mayPrepareStandby }
    private var mayKeepStandbyForSeek: Bool { pipeline.mayKeepStandbyForSeek }

    #if os(macOS)
    func macPreviewSettingChanged() {
        guard !closed else { return }
        if pipeline.allowsSelection(recovering: true) {
            if engine.ready, !recoveringSource { pipeline.monitor() }
        } else {
            coordinator.stopMonitoring()
        }
        // During startup the comparison is the resolver. Cancel its task
        // group and continue this episode via the normal one-source path.
        if comparingSources, resolving, !pipeline.allowsSelection(recovering: false) {
            open(
                index, resume: openingPending ? nil : pendingResume, startPlaying: intent.requested,
                keepChoice: true,
                continuing: startup.budget)
        }
    }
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
