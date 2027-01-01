import AVFoundation
import AVKit
import KazumiCore
import MediaPlayer
import SwiftUI

@MainActor @Observable
final class PlaybackSession: RendererPlayback, RoomPlayback, PlaybackTimerTarget, PlaybackPathObserver,
    RemotePlaybackTarget
{
    #if os(macOS)
    private(set) var queue: Playlist {
        didSet {
            // Commit the queue before a window close can interleave. A late
            // result must not reclaim the library after a different open.
            if queue.id != oldValue.id, model?.playback?.id == oldValue.id {
                model?.playback = queue
            }
        }
    }
    #else
    private(set) var queue: Playlist
    #endif
    private(set) var index: Int
    let engine = AppleEngine()
    let picture = PictureInPicture()
    let together = WatchTogether()
    let renderer: RendererSession
    private(set) var resolvedURL: URL?
    private(set) var requiresMP4Proxy = false
    private var pendingMP4: (token: PlaybackToken, epoch: NetworkEpoch)?
    private(set) var resolving = false
    private(set) var comparingSources = false
    private let coordinator: PlaybackRecoveryCoordinator
    var recoveringSource: Bool { coordinator.recovering }
    private(set) var sourcePerformance: SourcePerformance?
    #if os(iOS)
    var standby: PlaybackStandby { coordinator.standby }
    #endif
    @ObservationIgnored private var automaticSource = false
    private(set) var openingFailure: PlaybackFailure?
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
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private(set) var observations: PlaybackObservations?
    @ObservationIgnored private let remote: RemotePlayback
    private let startup: PlaybackStartupCoordinator
    @ObservationIgnored private var awaitingFrame = false
    private let timers: PlaybackTimers
    @ObservationIgnored private var checkpoints: PlaybackCheckpoint
    var playbackToken: PlaybackToken {
        PlaybackToken(showID: show.id, episode: track.number, generation: trackGeneration)
    }
    func accepts(_ token: PlaybackToken) -> Bool { !closed && token == playbackToken }

    private(set) var finished = false
    @ObservationIgnored private var closed = false
    private var intent = PlaybackIntent()
    private var pendingResume = 0.0
    private var waitToken = UUID()
    @ObservationIgnored private var openingPending = false
    @ObservationIgnored private var trackGeneration = UUID()
    @ObservationIgnored private var priorSpeed: Float?

    var show: Show { queue.show }
    var track: PlayTrack { queue.tracks[index] }
    var hasNext: Bool { queue.tracks.indices.contains(index + 1) }
    var nextNumber: Int? { hasNext ? queue.tracks[index + 1].number : nil }
    var nextIsAdjacent: Bool { hasNext && queue.tracks[index + 1].number == track.number + 1 }
    var hasPrevious: Bool { index > 0 }
    var currentEpisodeLabel: String { queue.request.episodeLabel(track.number) }
    var chapter: String {
        if queue.isTest || (show.isPersonal && show.episodeCount == 1) { return track.name }
        return queue.request.episodeCaption(track)
    }
    var issue: String? {
        if pendingMP4 != nil {
            guard mp4ToConfirm != nil else { return "来源或网络已变更，请重新选择视频源。" }
            return "《\(show.title)》\(currentEpisodeLabel) · \(track.provider)（MP4）"
        }
        guard let text = problem ?? engine.problem else { return nil }
        guard requiresMP4Proxy, let failure else { return text }
        if let rule = track.rule, !permitsRule(rule) { return "原规则已停用或变更，请点“换源”重新选择。" }
        guard case .proxy = CatalogRouting.shared.route else {
            return "本集使用的指定代理已关闭或不可用。请恢复代理，或点“换源”重新选择。"
        }
        if (failure.reason.kind == .invalidData || failure.reason.kind == .segment),
            failure.reason.status == nil || failure.reason.status == 200 || failure.reason.status == 416
        {
            return "无法按需读取这条 MP4。来源需支持分段读取，并能确认文件版本一致。请点“换源”选择其他线路。"
        }
        return text
    }
    var loadingText: String {
        #if os(macOS)
        if recoveringSource { return "缓冲较久，正在试播备用源" }
        #else
        if recoveringSource { return "正在尝试备用源" }
        #endif
        if comparingSources { return "正在比较起播速度和下载带宽" }
        if !resolving { return "正在缓冲" }
        if let search = queue.lookup, search.currentRule?.id != track.rule?.id {
            return "正在尝试 " + search.status
        }
        return "正在解析视频"
    }
    var recoveryPosition: Double { engine.hasTimeline ? engine.position : pendingResume }
    var waitingID: UUID? {
        guard !locked, !showingSheet, !picture.active, !renderer.active, seeking == nil, issue == nil,
            resolving || (engine.buffering && (!engine.ready || engine.intendsPlayback))
        else { return nil }
        return waitToken
    }
    var request: PlayRequest {
        if track.number == queue.request.number, let search = queue.lookup { return search.manualRequest }
        return .init(show, number: track.number, episodes: queue.request.episodes)
    }
    var currentRoad: Int? { queue.binding?.road }
    private var entry: LibraryEntry? { model?.library.entries[show.id] }
    private var autoplay: Bool { UserDefaults.kazumi.playbackEnabled("autoNext") }
    private var timing: EpisodeTiming {
        EpisodeTiming(duration: engine.duration, intro: entry?.intro ?? 0, outro: entry?.outro ?? 0)
    }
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
            !engine.externalPlayback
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
        if !renderer.playing || checkpoints.isDue {
            save()
        }
    }

    func returnedFromRenderer(position: Double, resume: Bool) {
        guard !closed else { return }
        controls = true
        guard engine.ready, issue == nil else {
            pendingResume = position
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
        clock: PlaybackClock = .init(),
        openRelay: @escaping PlaybackStartupCoordinator.OpenRelay = { try await PlaybackRelay.open($0) }
    ) {
        self.queue = queue
        checkpoints = PlaybackCheckpoint(clock: clock)
        timers = PlaybackTimers(clock: clock)
        coordinator = PlaybackRecoveryCoordinator(clock: clock)
        self.automaticSource = queue.lookup != nil && queue.binding?.requiresExplicitNumbers == true
        self.remote = remote
        startup = PlaybackStartupCoordinator(clock: clock, limit: resolutionLimit, openRelay: openRelay)
        self.index = queue.initial
        self.renderer = renderer
        self.overlays = EpisodeText(engine: engine, storage: textStorage)
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        let arguments = ProcessInfo.processInfo.arguments
        testingRenderer =
            queue.isTest && arguments.contains("-UITesting") && arguments.contains("-fixtureRenderer")
            && UserDefaults.standard.string(forKey: "TestRunId").flatMap(UUID.init(uuidString:)) != nil
        #endif
    }

    func start(_ app: AppModel) {
        guard model == nil else { return }
        model = app
        #if os(iOS)
        PlaybackAudio.update(true) { [weak self] in self?.notice = "音频会话未能启动，请检查系统音频设置。" }
        #endif
        let settings = UserDefaults.kazumi
        // AVPlayer keeps the screen awake while presenting video. Don't keep
        // the entire application awake after a pause, error or sleep timer.
        #if DEBUG && os(macOS)
        engine.preventsDisplaySleep = !LocalFiles.verifyingPlayback
        #else
        engine.preventsDisplaySleep = true
        #endif
        #if os(iOS)
        setBackgroundAudio(settings.bool(forKey: "backgroundAudio"))
        #endif
        let speed = settings.double(forKey: "defaultSpeed")
        engine.speed = MediaPreferences.speeds.contains(speed) ? Float(speed) : 1
        engine.heightLimit = settings.integer(forKey: "videoHeight")
        remote.bind(self)
        coordinator.observeNetwork(self)
        open(index, resume: queue.request.restart ? 0 : nil, continuing: queue.lookup?.startupBudget)
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if queue.isTest && ProcessInfo.processInfo.arguments.contains("-fixtureOverlays") {
            let captions =
                "1\n00:00:00,000 --> 00:00:11,000\n湖面映着最后一缕夕阳。\n\n"
                + "2\n00:00:11,000 --> 00:00:40,000\n远山渐渐隐入夜色。\nDistant hills fade into the night."
            let comments =
                #"[{"p":"0.1,5,16777215","m":"今天的湖面好安静"},{"p":"0.4,1,13628927","m":"晚风和归鸟"},{"p":"1.1,1,16777215","m":"喜欢这个颜色"},{"p":"15,1,16773292","m":"太阳落山了"}]"#
            overlays.diagnostic(captions, comments)
        }
        #endif
    }

    private func bindPlaybackEvents() {
        let token = playbackToken
        observations = model?.network.beginPlayback(playlist: queue.id, local: track.url.isFileURL)
        checkpoints.begin(token)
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
                    if self.tryNextSource(after: failure) { return }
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
        awaitingFrame = false
        coordinator.startEpisode(renewingRelay: renewingRelay)
        sourcePerformance = nil
        trackGeneration = UUID()
        waitToken = trackGeneration
        lastInfuseAttemptFailed = false
        engine.stop()
        index = at
        bindPlaybackEvents()
        overlays.open(
            show: show.id, number: track.number, temporary: queue.isTest,
            restore: UserDefaults.kazumi.playbackEnabled("rememberText"))
        resolvedURL = nil
        pendingMP4 = nil
        openingFailure = nil
        finished = false
        showNext = false
        if !keepChoice { stopAfterCurrent = false }
        seeking = nil
        controls = true
        resolving = true
        let mark = entry?.progress[track.number]
        let shouldResume = UserDefaults.kazumi.playbackEnabled("resumePlayback")
        let preferred = shouldResume ? mark?.resume ?? 0 : 0
        // Confirm the actual asset length before applying a series-wide opening.
        openingPending = resume == nil && preferred <= 0 && (entry?.intro ?? 0) > 0
        pendingResume = resume ?? max(0, preferred)
        // Publish the new chapter before resolving its URL. The control center
        // must stop advancing the previous episode while the new one loads.
        remote.prepare(self)
        updateSystem(playing: false)
        let selection = renewingRelay ? nil : selectionPlan(recovering: false)
        comparingSources = selection != nil
        startup.start(
            self, continuing: continuing, automatic: automaticSource, plan: selection,
            renewingRelay: renewingRelay, resolve: model?.resolveTrack)
    }

    var canKeepSpare: Bool { mayPrepareStandby && intent.shouldPlay }

    func compared(_ plan: SelectionPlan, result: SourceSelection.Candidate?) -> Bool {
        guard coordinator.accepts(plan, isCurrent: accepts) else { return true }
        comparingSources = false
        coordinator.compared(plan)
        guard let result else { return false }
        return usePreview(result, plan: plan, recovering: false)
    }

    func resolved(_ url: URL, relay: PlaybackRelay?) {
        resolving = false
        requiresMP4Proxy = false
        resolvedURL = url
        if let relay {
            observations?.acceptedRelay()
            engine.load(relay, for: playbackToken, resumeAt: pendingResume)
        } else {
            engine.load(
                url, userAgent: track.rule?.userAgent, referer: track.rule?.referrer, resumeAt: pendingResume)
        }
        if !intent.shouldPlay { engine.setPlaying(false) }
    }

    // Only offered after origin validation, before any media request.
    func requestMP4Selection(rule: SourceRule, epoch: NetworkEpoch) {
        let snapshot = CatalogRouting.shared.snapshot
        guard permitsRule(rule), case .proxy = snapshot.route,
            epoch == snapshot.transportEpoch, snapshot.path?.status != .unsatisfied,
            !queue.manualRuleSelection, !queue.isTest, !queue.request.download, show.id > 0,
            !showingSheet, queue.lookup?.hasNext != true,
            queue.lookup == nil || queue.request.number == track.number,
            queue.hasSingleMatch(for: track, rule: rule)
        else {
            failOpening(.init(.preparing, .init(.policy, proxy: true)))
            return
        }
        pendingMP4 = (playbackToken, epoch)
        endOpening(preserveCheckpoint: true)
    }

    var mp4ToConfirm: PlaybackToken? {
        guard let pendingMP4, accepts(pendingMP4.token),
            pendingMP4.epoch == CatalogRouting.shared.snapshot.transportEpoch,
            let rule = track.rule, permitsRule(rule)
        else { return nil }
        return pendingMP4.token
    }

    func confirmMP4(_ token: PlaybackToken) {
        guard mp4ToConfirm == token, !showingSheet else { return }
        queue.lookup = nil
        queue.manualRuleSelection = true
        automaticSource = false
        requiresMP4Proxy = true
        retry()
    }

    func beginProxyMP4(rule: SourceRule) -> Bool {
        guard queue.manualRuleSelection, queue.lookup == nil, !automaticSource,
            !queue.isTest, !queue.request.download, queue.binding?.ruleID == rule.id
        else { return false }
        // Keep a retry or a network change from handing this item to a direct player.
        requiresMP4Proxy = true
        return permitsRule(rule)
    }

    func resolved(_ reader: MP4RangeReader, rule: SourceRule) {
        resolving = false
        engine.load(reader, resumeAt: pendingResume) { [weak self] token in
            guard let self else { return false }
            return accepts(token) && permitsRule(rule)
        }
        if !intent.shouldPlay { engine.setPlaying(false) }
    }

    func failOpening(_ failure: PlaybackFailure, preserveCheckpoint: Bool = false) {
        pendingMP4 = nil
        observations?.fail(failure)
        openingFailure = failure
        endOpening(preserveCheckpoint: preserveCheckpoint)
    }

    private func endOpening(preserveCheckpoint: Bool) {
        startup.cancel()
        queue.lookup?.cancelPending()
        coordinator.stopMonitoring()
        if engine.ready && !preserveCheckpoint { pendingResume = engine.position }
        engine.stop()
        resolving = false
        comparingSources = false
        controls = true
        updateSystem(playing: false)
    }

    func tryNextSource(after failure: PlaybackFailure) -> Bool {
        guard !closed, !engine.ready, !showingSheet, track.number == queue.request.number,
            !failure.blocksAutomaticRetry, let search = queue.lookup, search.hasNext,
            let budget = startup.budget, budget.remaining > .zero
        else { return false }
        trackGeneration = UUID()
        waitToken = trackGeneration
        timers.bind(self)
        engine.stop()
        resolvedURL = nil
        resolving = true
        controls = true
        startup.next(search, in: self, after: failure)
        return true
    }

    func continueWaiting() {
        guard waitingID != nil else { return }
        coordinator.continueWaiting()
        waitToken = UUID()
        if startup.budget != nil { startup.extend(self) }
        armDismissal()
    }

    private func rememberSource() {
        let current = track
        let binding = queue.binding
        model?.edit(show) { item in
            if let binding {
                item.binding = binding
                item.remember(.provider, episode: current.number)
            } else if current.url.isFileURL {
                item.remember(.file, episode: current.number)
            } else {
                item.links[current.number] = current.url
                item.remember(.link, episode: current.number)
            }
        }
    }

    private func didBecomeReady() {
        observations?.reached(.preparing)
        if engine.hasReadyMP4 { observations?.receivedMP4Data() }
        awaitingFrame = sourcePerformance == nil && queue.binding != nil && track.rule != nil
        startup.ready(waitForFrame: awaitingFrame && startup.automatic && intent.shouldPlay)
        queue.lookup = nil
        coordinator.monitor(self)
        if openingPending {
            openingPending = false
            pendingResume = Double(timing.opening)
            if pendingResume > 0 { engine.seek(pendingResume) }
        }
        if !queue.isTest {
            if !awaitingFrame, queue.binding != nil, let rule = track.rule { model?.ruleStore.rememberSuccess(rule) }
            // Manual choices count even when paused. An automatic match needs a decoded frame.
            if !automaticSource || !awaitingFrame { rememberSource() }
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
        requiresMP4Proxy = false
        queue.manualRuleSelection = userInitiated && !automaticSource && queue.binding != nil
        // A deliberate restart also includes the opening credits.
        open(newIndex, resume: fromBeginning ? 0 : nil)
    }

    func replace(_ fresh: Playlist, continuing: RequestBudget? = nil) {
        guard !closed, !renderer.active, !renderer.preparing else { return }
        let same = fresh.show.id == show.id && fresh.tracks[fresh.initial].number == track.number
        let position = same && !finished && !openingPending ? recoveryPosition : nil
        let resumePlaying = same ? intent.requested : true
        save()
        requiresMP4Proxy = false
        automaticSource = fresh.lookup != nil && fresh.binding?.requiresExplicitNumbers == true
        queue = fresh
        index = fresh.initial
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
        if awaitingFrame, coordinator.refreshedAddress, engine.usesRelay {
            do {
                guard try engine.relayResumeReady(at: pendingResume) else { return }
            } catch {
                failOpening(error, preserveCheckpoint: true)
                return
            }
        }
        observations?.update(engine)
        if awaitingFrame, engine.playing, engine.surface.isReadyForDisplay,
            engine.position > pendingResume + 0.01, let rule = track.rule
        {
            awaitingFrame = false
            startup.cancel()
            if coordinator.refreshedAddress && engine.usesRelay { showAddressRefresh() }
            if !queue.isTest {
                model?.ruleStore.rememberSuccess(rule)
                if automaticSource { rememberSource() }
            }
        }
        if engine.position > 0.5, checkpoints.isDue {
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
        let elapsed = renderer.active ? renderer.position : (playbackPosition ?? engine.position)
        let duration = renderer.active ? renderer.duration : engine.duration
        let done =
            completed || (renderer.active && renderer.state == .stopped && duration > 0 && elapsed >= duration)
        guard
            let mark = checkpoints.checkpoint(
                for: playbackToken, elapsed: elapsed, duration: duration, completed: done,
                diagnostic: queue.isTest, ready: engine.hasTimeline || renderer.active,
                closed: closed, finished: finished, previous: entry?.progress[track.number])
        else { return }
        model?.edit(show) { $0.record(mark) }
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
        guard engine.hasFiniteDuration else { return false }
        return !closed && !finished && !locked && !showingSheet && !together.active
            && !renderer.active && !renderer.preparing && !picture.active && !engine.externalPlayback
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
        engine.continuesInBackground = enabled
    }

    private var canContinueInBackground: Bool {
        renderer.active || picture.active || engine.externalPlayback
            || engine.continuesInBackground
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
        #if DEBUG && targetEnvironment(simulator)
        // After the menu closes, XCTest reads the new item's first displayed time from the pause button.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-UITesting"), arguments.contains("-observeEpisodeRestart"),
            index != queue.initial
        {
            return false
        }
        #endif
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
            && CatalogRouting.shared.route == .system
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
        if !closed {
            coordinator.stop()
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
        closed = true
        checkpoints.end()
        coordinator.stop()
        queue.lookup?.cancelPending()
        startup.cancel()
        timers.stop()
        picture.stop()
        overlays.end()
        engine.stop()
        remote.unbind()
        #if os(iOS)
        PlaybackAudio.update(false)
        #endif
    }
}

// MARK: - Automatic media selection and recovery

extension PlaybackSession {
    typealias SelectionPlan = PlaybackRecoveryCoordinator.Plan

    private static let offlineHint = PlaybackFailure(.segment, .init(.offline))

    func updatePlaybackBuffer(_ path: NetworkPathFingerprint?) { engine.updateBuffer(path) }

    func networkChanged(configurationChanged: Bool, snapshot: NetworkSnapshot = CatalogRouting.shared.snapshot) {
        guard !closed, !track.url.isFileURL else { return }
        allowsStreamPreview = false
        if let pendingMP4, pendingMP4.epoch != snapshot.transportEpoch {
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
            pendingResume = engine.position
        }
        if requiresNewAsset && (finished || !intent.shouldPlay || snapshot.path?.status == .unsatisfied) {
            startup.cancel()
            coordinator.stopMonitoring()
            engine.suspendForConnection()
            resolvedURL = nil
            resolving = false
            comparingSources = false
        }
        if engine.waitingForConnection {
            if snapshot.path?.status == .unsatisfied {
                if openingFailure == nil { openingFailure = Self.offlineHint }
                return
            }
            // A paused session won't reopen until Play, but its offline hint expires now.
            if snapshot.path?.status == .satisfied, openingFailure == Self.offlineHint {
                openingFailure = nil
            }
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
        guard CatalogRouting.shared.snapshot.path?.status != .unsatisfied else {
            if openingFailure == nil { openingFailure = Self.offlineHint }
            return true
        }
        open(index, resume: finished ? 0 : recoveryPosition, keepChoice: true)
        return true
    }

    func permitsRule(_ rule: SourceRule) -> Bool { model?.ruleStore.enabled.contains(rule) == true }

    private var automaticAllowed: Bool {
        guard engine.usesRelay || CatalogRouting.shared.route == .system, automaticSource, !queue.isTest,
            show.id > 0,
            !queue.request.download,
            let model, model.ruleStore.automaticMatching, let rule = track.rule,
            !track.url.isFileURL, model.ruleStore.enabled.contains(rule)
        else { return false }
        return true
    }

    var canAutoSelect: Bool {
        !engine.usesRelay && automaticAllowed
            && (queue.roads.count > 1 || (model?.ruleStore.enabled.count ?? 0) > 1)
    }

    var canRefreshAddress: Bool {
        automaticAllowed && track.rule?.useWebView == true && !PageResolver.direct(track.url)
            && resolvedURL != nil && resolvedURL != track.url
    }

    func allowsSelection(recovering: Bool) -> Bool {
        #if os(macOS)
        guard let rules = model?.ruleStore,
            recovering ? rules.macRecoveryAllowed : rules.macPreviewsAllowed
        else { return false }
        #endif
        return canAutoSelect || (recovering && canRefreshAddress)
    }

    var mayPrepareStandby: Bool {
        #if os(iOS)
        guard let model else { return false }
        let power = ProcessInfo.processInfo
        return model.ruleStore.standbyPolicy.permits(
            model.discovery.standbyNetwork, lowPower: power.isLowPowerModeEnabled, thermal: power.thermalState)
        #else
        return false
        #endif
    }

    func selectionPlan(recovering: Bool, at position: Double? = nil) -> SelectionPlan? {
        guard !engine.usesRelay, allowsSelection(recovering: recovering), !picture.active, let model else {
            return nil
        }
        // The original lookup belongs to the episode that opened the player.
        // Rebuild the request after a manual or automatic episode change.
        let request =
            track.number == queue.request.number
            ? queue.request : PlayRequest(show, number: track.number, episodes: queue.request.episodes)
        let seed = Playlist(
            request: request, tracks: queue.tracks, initial: index, binding: queue.binding, roads: queue.roads)
        let lookup =
            (track.number == queue.request.number ? queue.lookup : nil)
            ?? PlaybackLookup(
                request: request, binding: nil, store: model.ruleStore, transport: model.ruleTransport,
                lastSuccessful: model.ruleStore.lastSuccessfulID)
        let target = MediaPreview.Target(
            position: position ?? (recovering ? mediaPosition : pendingResume),
            previousDuration: recovering ? engine.duration : 0,
            intro: openingPending ? entry?.intro ?? 0 : 0,
            heightLimit: engine.heightLimit, speed: Double(engine.speed))
        return coordinator.plan(
            token: playbackToken, resolvedURL: resolvedURL, lookup: lookup, resolve: model.resolveTrack,
            seed: seed, target: target,
            recovering: recovering)
    }

    func usePreview(_ candidate: SourceSelection.Candidate, plan: SelectionPlan, recovering: Bool) -> Bool {
        let fresh = candidate.queue
        let next = fresh.tracks[fresh.initial]
        let preview = candidate.preview
        guard coordinator.accepts(plan, isCurrent: accepts), allowsSelection(recovering: recovering) else { return false }
        guard !closed, !picture.active, fresh.show.id == show.id, next.number == track.number,
            let rule = next.rule, plan.lookup.permits(rule)
        else { return false }
        let position = preview.point
        if recovering {
            guard mayRecover, stalled, abs(mediaPosition - position) < 0.2,
                preview.canTakeOver(plan.target)
            else { return false }
            save(playbackPosition: position)
        }
        guard engine.adopt(preview, referer: rule.referrer) else { return false }
        // The picture-in-picture controller belongs to the old player layer.
        picture.stop()
        coordinator.adopted(
            candidate, plan: plan, session: self, recovering: recovering,
            keepStandby: canKeepSpare)
        if recovering {
            trackGeneration = UUID()
            waitToken = trackGeneration
            controls = true
        }
        pendingResume = position
        openingPending = false
        queue = fresh
        plan.lookup.selected(rule)
        queue.lookup = plan.lookup
        index = fresh.initial
        if recovering { bindPlaybackEvents() }
        if next.rule?.useWebView == true && !PageResolver.direct(next.url) { observations?.reached(.page) }
        observations?.reached(.preparing)
        sourcePerformance = preview.performance
        resolvedURL = preview.url
        resolving = false
        if !intent.shouldPlay { engine.setPlaying(false) }
        if !recovering { startup.ready(waitForFrame: false) }
        return true
    }

    var mayRecover: Bool {
        !engine.isSeeking && seeking == nil && intent.shouldPlay && permitsAutomaticWork
            && engine.failure?.blocksAutomaticRetry != true
    }

    var canSkipStallWindow: Bool {
        #if os(macOS)
        // Preserve startup and relay timing. A later segment can expire ahead of the playhead.
        guard !awaitingFrame, !engine.usesRelay else { return false }
        #endif
        return engine.failure != nil
    }

    // A watchdog tick during a long drag must not discard a paused decoder.
    // Ignore only the scrub hold. Audio, sheet, handoff and user pause still win.
    var mayKeepStandbyForSeek: Bool {
        var afterSeek = intent
        afterSeek.hold(.scrub, false)
        return afterSeek.shouldPlay && permitsAutomaticWork && mayPrepareStandby
    }

    private var permitsAutomaticWork: Bool {
        guard !closed, !finished, engine.ready, !resolving,
            !showingSheet, priorSpeed == nil,
            !renderer.active, !renderer.preparing, !together.active, !picture.active,
            !engine.externalPlayback, engine.duration > engine.position + 2,
            !Task.isCancelled
        else { return false }
        #if os(iOS)
        guard UIApplication.shared.applicationState == .active else { return false }
        #endif
        return allowsSelection(recovering: true)
    }

    var mediaPosition: Double { engine.mediaPosition }
    var stalled: Bool { engine.stalled }

    #if os(macOS)
    func macPreviewSettingChanged() {
        guard !closed else { return }
        if allowsSelection(recovering: true) {
            if engine.ready, !recoveringSource { coordinator.monitor(self) }
        } else {
            coordinator.stopMonitoring()
        }
        // During startup the comparison is the resolver. Cancel its task
        // group and continue this episode via the normal one-source path.
        if comparingSources, resolving, !allowsSelection(recovering: false) {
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
