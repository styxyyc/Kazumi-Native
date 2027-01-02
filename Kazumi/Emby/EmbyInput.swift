import Foundation
import KazumiCore
import Observation

@MainActor @Observable
final class EmbyInput: PlaybackSurfaceTarget, PlaybackDisplayTarget {
    let engine: AppleEngine
    let picture = PictureInPicture()
    let drag = PlaybackDrag()
    private let recovery: EmbyRecovery
    private let timers = PlaybackTimers(clock: PlaybackClock())
    private var intent = PlaybackIntent()
    private var priorSpeed: Float?
    private(set) var playbackToken = PlaybackToken(showID: 0, episode: 0)
    private(set) var active = false
    var controls = true
    var fill = false
    var expanded = false
    var volume: Float = 1 { didSet { engine.output.volume = volume } }
    var muted = false { didSet { engine.output.muted = muted } }
    var locked = false
    var banner: String?
    var onClose: (() -> Void)?
    var notice: String? { picture.error }
    var issue: String? { engine.problem }
    var showingSheet: Bool { false }
    var casting: Bool { false }
    var seeking: Double? {
        get { drag.seeking }
        set { drag.seeking = newValue }
    }

    init(engine: AppleEngine, recovery: EmbyRecovery) {
        self.engine = engine
        self.recovery = recovery
    }

    func begin(_ token: PlaybackToken) {
        playbackToken = token
        active = true
        controls = true
        locked = false
        intent.open(playing: true, sheet: false)
        armDismissal()
    }

    func stop() {
        active = false
        fastForward(false)
        timers.stop()
        picture.stop()
        seeking = nil
        drag.clearReturn()
        controls = true
        banner = nil
    }

    func accepts(_ token: PlaybackToken) -> Bool {
        active && recovery.current && token == playbackToken
    }

    func toggle() {
        guard accepts(playbackToken), engine.ready, seeking == nil else { return }
        fastForward(false)
        intent.request(!engine.intendsPlayback)
        engine.setPlaying(intent.shouldPlay)
        controls = true
        armDismissal()
    }

    func jump(_ seconds: Double) {
        guard accepts(playbackToken), seeking == nil else { return }
        drag.jump(seconds, engine: engine, renderer: nil, seek: engine.seek, flash: flash)
        armDismissal()
    }

    func scrubbing(_ active: Bool) {
        guard accepts(playbackToken), engine.hasTimeline, engine.duration > 0 else { return }
        if active {
            timers.keepVisible()
            clearScrubReturn()
            fastForward(false)
            intent.request(engine.intendsPlayback)
            intent.hold(.scrub, true)
            engine.setPlaying(false)
            drag.begin(engine, reversible: true)
        } else if let time = seeking {
            if drag.commit(time, engine: engine, reversible: { true }) {
                timers.expireScrubReturn(in: self)
            }
            cancelScrubbing()
        }
    }

    func cancelScrubbing() {
        seeking = nil
        intent.hold(.scrub, false)
        if accepts(playbackToken) { engine.setPlaying(intent.shouldPlay); armDismissal() }
    }

    func clearScrubReturn() {
        timers.cancelScrubReturn()
        drag.clearReturn()
    }

    func returnFromScrub() {
        guard let point = drag.returnPoint, accepts(playbackToken) else { return }
        clearScrubReturn()
        engine.seek(point)
        armDismissal()
    }

    func fastForward(_ active: Bool) {
        if active, accepts(playbackToken), engine.playing, priorSpeed == nil {
            priorSpeed = engine.speed
            engine.speed = engine.speed >= 2 ? 3 : 2
            flash(engine.speed.formatted() + "× 快进")
        } else if !active, let priorSpeed {
            engine.speed = priorSpeed
            self.priorSpeed = nil
            banner = nil
        }
    }

    var canDismissControls: Bool { engine.playing && seeking == nil && !picture.active }
    func armDismissal() { timers.armDismissal(self) }
    func flash(_ text: String) { timers.flash(text, in: self) }
    func showControls() {
        controls.toggle()
        if controls { armDismissal() }
    }
}
