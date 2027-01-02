import Foundation
import KazumiCore
import Observation

@MainActor protocol PlaybackCommandTarget: AnyObject {
    var issue: String? { get }
    var mp4ToConfirm: PlaybackToken? { get }
    func retry()
    func restartCurrent()
    func resumeConnection() -> Bool
}

/// Owns user intent and transient holds. A seek, sheet or interruption never
/// overrides an independent hold when it ends.
@MainActor @Observable
final class PlaybackControls: PlaybackTimerTarget {
    @ObservationIgnored weak var target: (any PlaybackCommandTarget)?
    let drag = PlaybackDrag()
    let timers: PlaybackTimers
    let together: WatchTogether
    private let remote: RemotePlayback
    private let pipeline: PlaybackPipeline
    private var episode: PlaybackEpisode { pipeline.episode }
    private var renderer: RendererSession { episode.renderer }
    private var engine: AppleEngine { episode.engine }
    private var picture: PictureInPicture { pipeline.picture }
    private var startup: PlaybackStartupCoordinator { pipeline.startup }
    private var coordinator: PlaybackRecoveryCoordinator { episode.coordinator }
    private var closed: Bool { episode.closed }
    private var issue: String? { target?.issue }
    private var finished: Bool {
        get { episode.finished }
        set { episode.finished = newValue }
    }
    var playbackToken: PlaybackToken { episode.playbackToken }
    func accepts(_ token: PlaybackToken) -> Bool { episode.accepts(token) }
    private(set) var intent = PlaybackIntent()
    @ObservationIgnored private var priorSpeed: Float?
    var fastForwarding: Bool { priorSpeed != nil }
    var controls = true
    var banner: String?
    var locked = false
    var showNext = false
    var stopAfterCurrent = false
    private(set) var showingSheet = false
    var sleepTime: Date?
    var endOfEpisodeSleep = false

    init(pipeline: PlaybackPipeline, together: WatchTogether, remote: RemotePlayback, clock: PlaybackClock) {
        self.pipeline = pipeline
        self.together = together
        self.remote = remote
        timers = PlaybackTimers(clock: clock)
    }

    func begin(playing: Bool, keepChoice: Bool) {
        fastForward(false)
        intent.open(playing: playing, sheet: showingSheet)
        if !keepChoice { stopAfterCurrent = false }
        showNext = false
        drag.seeking = nil
        controls = true
    }

    func syncPlayback(_ enabled: Bool) {
        intent.request(enabled)
        intent.hold(.sheet, false)
        engine.setPlaying(intent.shouldPlay)
    }

    func handoff(_ active: Bool, launched: Bool = false) {
        if launched { intent.request(false) }
        intent.hold(.handoff, active)
        if !launched { applyIntent() }
    }

    func play(_ enabled: Bool) {
        guard !closed else { return }
        if renderer.active { renderer.play(enabled); return }
        if enabled && renderer.stage == .loading { return }
        intent.request(enabled)
        if target?.mp4ToConfirm != nil { return }
        if target?.resumeConnection() == true { return }
        if enabled && issue != nil {
            target?.retry()
            return
        }
        if !enabled {
            if engine.ready { startup.cancel() }
            coordinator.cancel()
            fastForward(false)
        }
        if enabled && finished {
            if engine.usesControlledTransport { target?.restartCurrent(); return }
            finished = false; showNext = false
            stopAfterCurrent = false
            engine.seek(0)
        }
        engine.setPlaying(intent.shouldPlay)
        together.localChange(seek: false)
        if !enabled { episode.save(); controls = true }
        updateSystem(playing: intent.shouldPlay)
        armDismissal()
    }
    func toggle() {
        play(renderer.active ? !renderer.playing : (finished || issue != nil || !intent.requested))
    }
    func jump(_ seconds: Double) {
        guard !closed else { return }
        drag.jump(seconds, engine: engine, renderer: renderer, seek: seek, flash: flash)
    }

    func seek(to time: Double) {
        guard !closed, time.isFinite else { return }
        clearScrubReturn()
        if renderer.active { renderer.seek(to: time); return }
        guard engine.hasTimeline, renderer.stage != .loading else { return }
        coordinator.prepareForSeek(keepStandby: pipeline.mayKeepStandbyForSeek)
        coordinator.committedSeek()
        if finished { finished = false; showNext = false }
        engine.seek(time)
        together.localChange(seek: true)
        episode.save()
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
        guard let returnPoint = drag.returnPoint, drag.seeking == nil, canReturnFromScrub else { return nil }
        return returnPoint
    }

    func returnFromScrub() {
        guard let time = scrubReturnTime else { return }
        seek(to: time)
    }

    func clearScrubReturn() {
        timers.cancelScrubReturn()
        drag.clearReturn()
    }

    func scrubbing(_ active: Bool) {
        guard !closed, !renderer.active else { return }
        if active {
            clearScrubReturn()
            guard engine.hasTimeline, engine.duration > 0 else { return }
            let reversible = canReturnFromScrub
            coordinator.prepareForSeek(keepStandby: pipeline.mayKeepStandbyForSeek)
            intent.hold(.scrub, true)
            fastForward(false)
            engine.setPlaying(false)
            drag.begin(engine, reversible: reversible)
            timers.keepVisible()
        } else {
            guard let time = drag.seeking else { return }
            coordinator.committedSeek()
            finished = false; showNext = false
            if drag.commit(time, engine: engine, reversible: { canReturnFromScrub }) {
                timers.expireScrubReturn(in: self)
            }
            intent.hold(.scrub, false)
            episode.save()
            applyIntent()
            together.localChange(seek: true)
            updateSystem()
            armDismissal()
        }
    }
    func cancelScrubbing() {
        clearScrubReturn()
        guard drag.seeking != nil else { return }
        drag.seeking = nil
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
        if target?.resumeConnection() == true { return }
        guard issue == nil || !intent.shouldPlay else { return }
        engine.setPlaying(intent.shouldPlay)
        updateSystem(playing: intent.shouldPlay)
        if intent.shouldPlay { armDismissal() }
    }

    func interruption(began: Bool, mayResume: Bool) {
        guard !closed, !renderer.active else { return }
        if began {
            drag.allowsStreamPreview = false
            intent.interrupt(sharing: together.active)
            together.leave()
            coordinator.cancel()
            fastForward(false)
            if engine.ready { startup.cancel() }
            controls = true
            episode.save()
        } else {
            guard intent.resumeAudio(allowed: mayResume) else { return }
        }
        applyIntent()
    }

    func outputDisconnected() {
        guard !closed, !renderer.active else { return }
        drag.allowsStreamPreview = false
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
            episode.save()
        }
        applyIntent()
    }

    func showControls() {
        controls.toggle()
        if controls { armDismissal() }
    }

    func armDismissal() { timers.armDismissal(self) }
    var canDismissControls: Bool {
        guard PlaybackPresentation.permitsDismissal(changed: episode.index != episode.queue.initial) else {
            return false
        }
        return engine.playing && drag.seeking == nil && !showingSheet && issue == nil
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

    func updateSystem(playing: Bool? = nil) {
        guard !closed else { return }
        if renderer.active {
            remote.update(
                title: episode.show.title, chapter: episode.chapter, time: renderer.position,
                duration: renderer.duration,
                rate: renderer.playing && !renderer.unavailable ? 1 : 0, hasNext: false, hasPrevious: false)
            return
        }
        let advancing = engine.ready && issue == nil && !finished && (playing ?? engine.playing)
        remote.update(
            title: episode.show.title, chapter: episode.chapter, time: engine.position, duration: engine.duration,
            rate: advancing ? engine.speed : 0, hasNext: episode.hasNext, hasPrevious: episode.hasPrevious)
    }
}
