import AVFoundation
import AVKit
import KazumiCore
import MediaPlayer
import SwiftUI

@MainActor @Observable
final class PlaybackSession {
    private(set) var queue: Playlist
    private(set) var index: Int
    let engine = AppleEngine()
    let picture = PictureInPicture()
    let together = WatchTogether()
    let renderer: RendererSession
    private(set) var resolvedURL: URL?
    private(set) var resolving = false
    private(set) var problem: String?
    var notice: String?
    var controls = true
    var fill = false
    var locked = false
    var seeking: Double?
    var banner: String?
    var showNext = false
    private(set) var stopAfterCurrent = false
    var showingSheet = false
    let overlays: EpisodeText
    var sleepTime: Date?
    var endOfEpisodeSleep = false
    var onClose: (() -> Void)?
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private let remote: RemotePlayback
    @ObservationIgnored private var resolver: Task<Void, Never>?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var noteTask: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var lastWrite = Date.distantPast
    private(set) var finished = false
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var wasPlaying = false
    @ObservationIgnored private var pausedBySheet = false
    private var pendingResume = 0.0
    private var waitToken = UUID()
    private let resolutionLimit: Duration
    @ObservationIgnored private var openingPending = false
    @ObservationIgnored private var trackGeneration = UUID()
    @ObservationIgnored private var priorSpeed: Float?
    @ObservationIgnored private var resumeAfterInterruption = false
    @ObservationIgnored private var playWhenReady = true

    var show: Show { queue.show }
    var track: PlayTrack { queue.tracks[index] }
    var hasNext: Bool { queue.tracks.indices.contains(index + 1) }
    var nextNumber: Int? { hasNext ? queue.tracks[index + 1].number : nil }
    var nextIsAdjacent: Bool { hasNext && queue.tracks[index + 1].number == track.number + 1 }
    var hasPrevious: Bool { index > 0 }
    var chapter: String {
        if queue.isTest || (show.isPersonal && show.episodeCount == 1) { return track.name }
        return queue.request.episodeCaption(track)
    }
    var issue: String? { problem ?? engine.problem }
    var loadingText: String {
        if !resolving { return "正在缓冲" }
        if let search = queue.lookup, search.currentRule?.id != track.rule?.id {
            return "正在尝试 " + search.status
        }
        return "正在解析视频"
    }
    var recoveryPosition: Double { engine.ready ? engine.position : pendingResume }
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
        didFinish()
    }

    var canSynchronize: Bool {
        !closed && !finished && !renderer.active && !renderer.preparing && engine.ready
            && issue == nil && (0.1...604_800).contains(engine.duration)
    }
    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    var testingRenderer = false
    #endif
    var castURL: URL? {
        guard !closed, !finished, engine.ready, issue == nil, !together.active, !picture.active,
            !engine.player.isExternalPlaybackActive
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

    func prepareForRenderer() {
        together.leave()
        cancelScrubbing()
        play(false)
    }

    func rendererChanged() {
        guard !closed, renderer.active else { return }
        if sleepTime != nil || endOfEpisodeSleep { timer(minutes: nil) }
        controls = true
        updateSystem()
        if !renderer.playing || Date().timeIntervalSince(lastWrite) > 5 {
            save()
            lastWrite = Date()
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
        ViewingState(position: engine.position, paused: !playWhenReady, duration: engine.duration)
    }

    func prepareToSync() {
        cancelScrubbing()
        fastForward(false)
        pausedBySheet = false
        playWhenReady = false
        resumeAfterInterruption = false
        engine.setPlaying(false)
    }

    func follow(_ action: RoomUpdate) {
        guard canSynchronize, together.phase == .joined, seeking == nil else { return }
        if let time = action.seekTo { engine.seek(time) }
        if let enabled = action.play {
            playWhenReady = enabled
            pausedBySheet = false
            engine.setPlaying(enabled)
            if !enabled { controls = true }
            if let actor = action.actor, actor != together.nickname {
                flash(String(actor.prefix(16)) + (enabled ? " 开始播放" : " 暂停了播放"))
            }
        }
        save()
        updateSystem(playing: playWhenReady)
        armDismissal()
    }

    init(
        queue: Playlist, textStorage: OverlayFiles = .shared, renderer: RendererSession = RendererSession(),
        resolutionLimit: Duration = .seconds(30), remote: RemotePlayback = RemotePlayback()
    ) {
        self.queue = queue
        self.remote = remote
        self.resolutionLimit = resolutionLimit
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
        engine.player.preventsDisplaySleepDuringVideoPlayback = true
        #if os(iOS)
        setBackgroundAudio(settings.bool(forKey: "backgroundAudio"))
        #endif
        let speed = settings.double(forKey: "defaultSpeed")
        engine.speed = MediaPreferences.speeds.contains(speed) ? Float(speed) : 1
        engine.heightLimit = settings.integer(forKey: "videoHeight")
        engine.onReady = { [weak self] in self?.didBecomeReady() }
        engine.onTick = { [weak self] in self?.tick() }
        engine.onEnd = { [weak self] in self?.didFinish() }
        engine.onPlaybackChange = { [weak self] in
            guard let self, !self.closed, !self.renderer.active else { return }
            if let issue = self.issue {
                if self.tryNextSource(after: issue) { return }
                self.together.leave()
                self.controls = true
            }
            self.updateSystem()
        }
        remote.bind(self)
        open(index, resume: queue.request.restart ? 0 : nil)
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if queue.isTest && ProcessInfo.processInfo.arguments.contains("-fixtureOverlays") {
            let captions =
                "1\n00:00:00,000 --> 00:00:11,000\n湖面映着最后一缕夕阳。\n\n2\n00:00:11,000 --> 00:00:40,000\n远山渐渐隐入夜色。"
            let comments =
                #"[{"p":"0.1,5,16777215","m":"今天的湖面好安静"},{"p":"0.4,1,13628927","m":"晚风和归鸟"},{"p":"1.1,1,16777215","m":"喜欢这个颜色"},{"p":"15,1,16773292","m":"太阳落山了"}]"#
            overlays.diagnostic(captions, comments)
        }
        #endif
    }

    func open(_ at: Int, resume: Double? = nil, startPlaying: Bool = true, keepChoice: Bool = false) {
        guard !closed, !renderer.active, queue.tracks.indices.contains(at) else { return }
        renderer.invalidate()
        together.leave()
        fastForward(false)
        playWhenReady = startPlaying
        pausedBySheet = false
        resumeAfterInterruption = false
        resolver?.cancel()
        timeout?.cancel()
        let generation = UUID()
        trackGeneration = generation
        waitToken = generation
        lastInfuseAttemptFailed = false
        engine.stop()
        index = at
        overlays.open(
            show: show.id, number: track.number, temporary: queue.isTest,
            restore: UserDefaults.kazumi.playbackEnabled("rememberText"))
        resolvedURL = nil
        problem = nil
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
        let current = track
        let loadURL = model?.resolveTrack
        limitStartup()
        resolver = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let url: URL
                if let loadURL { url = try await loadURL(current) } else { url = try await current.resolve() }
                try Task.checkCancellation()
                guard let self, self.trackGeneration == generation else { return }
                self.resolving = false
                self.resolvedURL = url
                self.engine.load(
                    url, userAgent: current.rule?.userAgent, referer: current.rule?.referrer,
                    resumeAt: self.pendingResume)
                if !self.playWhenReady { self.engine.setPlaying(false) }
                self.limitStartup()
            } catch {
                guard let self, !Task.isCancelled, self.trackGeneration == generation else { return }
                if self.tryNextSource(after: readableError(error)) { return }
                self.timeout?.cancel()
                self.resolving = false
                self.problem = readableError(error)
                self.controls = true
            }
        }
    }

    /// Only an automatic startup may consume the remaining sources. An explicit
    /// switch or a failure after playback began keeps the normal retry controls.
    private func tryNextSource(after failure: String) -> Bool {
        guard !closed, !engine.ready, !showingSheet, track.number == queue.request.number,
            let search = queue.lookup, search.hasNext
        else { return false }
        resolver?.cancel()
        timeout?.cancel()
        let generation = UUID()
        trackGeneration = generation
        waitToken = generation
        engine.stop()
        resolvedURL = nil
        resolving = true
        controls = true
        resolver = Task { [weak self] in
            let next = try? await search.next()
            guard let self, !self.closed, !Task.isCancelled, self.trackGeneration == generation else { return }
            self.resolving = false
            if let next {
                self.replace(next)
            } else {
                self.problem = failure
                self.updateSystem(playing: false)
            }
        }
        return true
    }

    private func limitStartup() {
        timeout?.cancel()
        let generation = trackGeneration
        let delay = resolving ? resolutionLimit : .seconds(30)
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled, !self.closed, self.trackGeneration == generation,
                !self.engine.ready, self.issue == nil
            else { return }
            let message = self.resolving ? "获取视频地址超时，请检查网络或更换来源。" : "视频加载时间过长，请重试或更换来源。"
            if self.tryNextSource(after: message) { return }
            self.resolver?.cancel()
            self.problem = message
            self.resolving = false
            self.engine.stop()
            self.controls = true
            self.updateSystem(playing: false)
        }
    }

    func continueWaiting() {
        guard waitingID != nil else { return }
        waitToken = UUID()
        if !engine.ready { limitStartup() }
        armDismissal()
    }

    private func didBecomeReady() {
        timeout?.cancel()
        queue.lookup = nil
        if openingPending {
            openingPending = false
            pendingResume = Double(timing.opening)
            if pendingResume > 0 { engine.seek(pendingResume) }
        }
        if !queue.isTest {
            let current = track
            let binding = queue.binding
            if binding != nil, let rule = current.rule { model?.ruleStore.rememberSuccess(rule) }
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
        if pendingResume > 0 && engine.duration > pendingResume {
            flash("已跳至 " + MediaTime.string(pendingResume))
        }
        if showingSheet { engine.setPlaying(false); pausedBySheet = playWhenReady }
        if !playWhenReady { engine.setPlaying(false) }
        lastWrite = .distantPast
        updateSystem()
        armDismissal()
    }

    func select(_ newIndex: Int, fromBeginning: Bool = false) {
        guard !closed, !renderer.active, !renderer.preparing, queue.tracks.indices.contains(newIndex) else {
            return
        }
        save()
        // A deliberate restart also includes the opening credits.
        open(newIndex, resume: fromBeginning ? 0 : nil)
    }

    func replace(_ fresh: Playlist) {
        guard !renderer.active, !renderer.preparing else { return }
        let same = fresh.show.id == show.id && fresh.tracks[fresh.initial].number == track.number
        let position = same && !finished && !openingPending ? recoveryPosition : nil
        let resumePlaying = same ? playWhenReady : true
        save()
        queue = fresh
        index = fresh.initial
        open(index, resume: position, startPlaying: resumePlaying, keepChoice: same)
    }

    func switchRoad(_ next: Int) {
        guard var binding = queue.binding, let rule = track.rule else { return }
        binding.road = next
        binding.roadName = nil
        binding.numbering = binding.requiresExplicitNumbers == true ? .labels : nil
        do { replace(try Playlist.provider(request, rule: rule, match: binding, roads: queue.roads)) } catch {
            notice = readableError(error)
        }
    }

    func retry() {
        let resume = recoveryPosition
        save()
        open(index, resume: openingPending ? nil : resume, startPlaying: playWhenReady, keepChoice: true)
    }

    private func tick() {
        guard !closed, !renderer.active, !finished, seeking == nil, engine.ready else { return }
        if engine.position > 0.5, Date().timeIntervalSince(lastWrite) > 5 {
            save()
            updateSystem()
            lastWrite = Date()
        }
        if engine.playing, nextAllowed {
            let policy = timing
            if policy.closing > 0, engine.position >= policy.transition { didFinish() }
        }
    }

    private func didFinish() {
        guard !finished, !closed, !renderer.active else { return }
        let advance = nextAllowed
        together.leave()
        finished = true
        engine.setPlaying(false)
        save(completed: true)
        if endOfEpisodeSleep {
            endOfEpisodeSleep = false
            controls = true
            flash("本集已结束")
        } else if advance {
            select(index + 1)
        } else {
            controls = true; showNext = hasNext
        }
        updateSystem()
    }

    func save(completed: Bool = false) {
        let elapsed = renderer.active ? renderer.position : engine.position
        let duration = renderer.active ? renderer.duration : engine.duration
        let done =
            completed || (renderer.active && renderer.state == .stopped && duration > 0 && elapsed >= duration)
        guard !queue.isTest, engine.ready || renderer.active, !closed, !finished || done,
            elapsed > 0.25 || done
        else { return }
        if renderer.active, let old = entry?.progress[track.number],
            old.elapsed == elapsed, old.duration == duration, old.completed == done
        {
            return
        }
        let mark = PlaybackMark(episode: track.number, elapsed: elapsed, duration: duration, completed: done)
        model?.edit(show) { $0.record(mark) }
    }

    func play(_ enabled: Bool) {
        guard !closed else { return }
        if renderer.active { renderer.play(enabled); return }
        if enabled && renderer.stage == .loading { return }
        playWhenReady = enabled
        if enabled && issue != nil {
            retry()
            return
        }
        if !enabled {
            fastForward(false)
            pausedBySheet = false
            wasPlaying = false
            resumeAfterInterruption = false
        }
        if enabled && finished {
            finished = false; showNext = false
            stopAfterCurrent = false
            engine.seek(0)
        }
        engine.setPlaying(enabled)
        together.localChange(seek: false)
        if !enabled { save(); controls = true }
        updateSystem(playing: enabled)
        armDismissal()
    }
    func toggle() {
        play(renderer.active ? !renderer.playing : (resolving ? !playWhenReady : !engine.intendsPlayback))
    }
    func jump(_ seconds: Double) {
        guard !closed, seconds.isFinite, abs(seconds) < 1_000_000 else { return }
        if renderer.active { renderer.seek(to: renderer.position + seconds); return }
        guard engine.ready else { return }
        seek(to: engine.position + seconds)
        flash((seconds > 0 ? "+" : "−") + String(Int(abs(seconds))) + " 秒")
    }

    func seek(to time: Double) {
        guard !closed, time.isFinite else { return }
        if renderer.active { renderer.seek(to: time); return }
        guard engine.ready, renderer.stage != .loading else { return }
        if finished { finished = false; showNext = false }
        engine.seek(time)
        together.localChange(seek: true)
        save()
        updateSystem()
        armDismissal()
    }

    func scrubbing(_ active: Bool) {
        guard !closed, !renderer.active else { return }
        if active {
            guard engine.ready, engine.duration > 0 else { return }
            wasPlaying = engine.intendsPlayback
            fastForward(false)
            engine.setPlaying(false)
            if seeking == nil { seeking = engine.position }
            hideTask?.cancel()
        } else {
            guard let time = seeking else { return }
            finished = false; showNext = false
            engine.seek(time)
            seeking = nil
            if wasPlaying && !showingSheet { engine.setPlaying(true) }
            wasPlaying = false
            together.localChange(seek: true)
            save()
            updateSystem()
            armDismissal()
        }
    }
    func cancelScrubbing() {
        guard seeking != nil else { return }
        seeking = nil
        if wasPlaying && !closed && !showingSheet { engine.setPlaying(true) }
        wasPlaying = false
        armDismissal()
    }

    #if os(iOS)
    func setBackgroundAudio(_ enabled: Bool) {
        engine.player.audiovisualBackgroundPlaybackPolicy = enabled ? .continuesIfPossible : .automatic
    }

    /// Starting automatic PiP can complete after the scene backgrounds.
    /// A possible route alone doesn't mean the video actually left the app.
    func enteringBackground(automaticPicture: Bool, grace: Duration = .seconds(2)) async {
        guard !closed, !renderer.active, engine.player.audiovisualBackgroundPlaybackPolicy != .continuesIfPossible,
            !engine.player.isExternalPlaybackActive, !picture.active
        else { return }
        if automaticPicture && picture.possible {
            do { try await Task.sleep(for: grace) } catch { return }
        }
        guard !Task.isCancelled, !closed, !renderer.active, !picture.active,
            !engine.player.isExternalPlaybackActive,
            engine.player.audiovisualBackgroundPlaybackPolicy != .continuesIfPossible
        else { return }
        play(false)
    }
    #endif

    func interruption(began: Bool, mayResume: Bool) {
        guard !renderer.active else { return }
        if began {
            let wasSharing = together.active
            together.leave()
            let active = engine.intendsPlayback || (resolving && playWhenReady)
            play(false)
            resumeAfterInterruption = active && !wasSharing
        } else {
            defer { resumeAfterInterruption = false }
            if mayResume && resumeAfterInterruption && !showingSheet && !closed && !finished { play(true) }
        }
    }

    func outputDisconnected() {
        guard !renderer.active else { return }
        together.leave()
        if engine.intendsPlayback || pausedBySheet || resolving || resumeAfterInterruption || wasPlaying {
            play(false)
            flash("音频设备已断开")
        }
    }
    func modal(_ open: Bool) {
        showingSheet = open
        if renderer.active { pausedBySheet = false; return }
        if open {
            hideTask?.cancel()
            fastForward(false)
            if together.active { pausedBySheet = false; return }
            pausedBySheet = engine.intendsPlayback || (resolving && playWhenReady)
            engine.setPlaying(false)
            save()
        } else {
            if pausedBySheet && !finished && playWhenReady { engine.setPlaying(true) }
            pausedBySheet = false
            armDismissal()
        }
    }
    func showControls() {
        controls.toggle()
        if controls { armDismissal() }
    }
    func armDismissal() {
        hideTask?.cancel()
        #if os(iOS)
        guard !UIAccessibility.isVoiceOverRunning else { return }
        #else
        guard !NSWorkspace.shared.isVoiceOverEnabled else { return }
        #endif
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.6))
            guard let self, !Task.isCancelled, self.engine.playing, self.seeking == nil, !self.showingSheet else {
                return
            }
            withAnimation(.easeOut(duration: 0.22)) { self.controls = false }
        }
    }
    func flash(_ text: String) {
        noteTask?.cancel()
        banner = text
        noteTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.banner = nil }
        }
    }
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
    func timer(minutes: Int?) {
        sleepTask?.cancel(); endOfEpisodeSleep = false
        guard let minutes else { sleepTime = nil; return }
        sleepTime = Date().addingTimeInterval(Double(minutes) * 60)
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            if !Task.isCancelled {
                self?.together.leave()
                self?.play(false); self?.sleepTime = nil
                self?.flash("定时暂停")
            }
        }
    }
    private(set) var lastInfuseAttemptFailed = false
    func external(includeSubtitle: Bool = false) async {
        guard !renderer.active, !renderer.preparing else { return }
        guard let url = resolvedURL, !url.isFileURL, let model else {
            notice = "Infuse 需要可直接访问的网络视频地址。"
            return
        }
        let resume = engine.intendsPlayback || pausedBySheet
        let position = recoveryPosition
        let generation = trackGeneration
        together.leave()
        // A failed engine is already stopped. Keep the user's play/pause
        // choice in case the external application cannot open the stream.
        if issue == nil { play(false) }
        do {
            let info = try InfuseTicket(
                url: url, title: show.title + " - E" + String(track.number), seconds: position,
                subtitle: includeSubtitle ? overlays.remoteSubtitle : nil)
            let launched = await model.launchInfuse(info, for: show, episode: track.number)
            guard !closed, generation == trackGeneration else { return }
            lastInfuseAttemptFailed = !launched
            if launched {
                onClose?()
            } else {
                notice = "没有找到可用的 Infuse。已保留内置播放器。"
                if resume && issue == nil { play(true) }
            }
        } catch {
            notice = readableError(error)
            if resume && issue == nil { play(true) }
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

    func stop() {
        guard !closed else { return }
        together.leave()
        save()
        renderer.invalidate()
        closed = true
        resolver?.cancel(); timeout?.cancel(); hideTask?.cancel(); noteTask?.cancel(); sleepTask?.cancel()
        picture.stop()
        overlays.end()
        engine.stop()
        remote.unbind()
        #if os(iOS)
        PlaybackAudio.update(false)
        #endif
    }
}
