import KazumiCore
import SwiftUI

/// Only presentation and local transport commands belong to the video surface.
@MainActor protocol PlaybackSurfaceTarget: AnyObject {
    var engine: AppleEngine { get }
    var picture: PictureInPicture { get }
    var fill: Bool { get set }
    var locked: Bool { get set }
    var controls: Bool { get set }
    var showingSheet: Bool { get }
    var casting: Bool { get }
    var issue: String? { get }
    var notice: String? { get }
    var seeking: Double? { get set }
    var onClose: (() -> Void)? { get }
    func toggle()
    func jump(_ seconds: Double)
    func showControls()
    func armDismissal()
    func fastForward(_ active: Bool)
    func scrubbing(_ active: Bool)
    func cancelScrubbing()
}

extension PlaybackSession: PlaybackSurfaceTarget {
    var casting: Bool { renderer.active }
}

struct PlaybackTimeline: View {
    let session: any PlaybackSurfaceTarget

    var body: some View {
        let engine = session.engine
        let total = max(0, engine.duration)
        let time = session.seeking ?? engine.position
        Slider(value: Binding(
            get: { min(total, max(0, time)) },
            set: { value in
                // AppKit can send the new value before begin-editing.
                if session.seeking == nil { session.scrubbing(true) }
                session.seeking = value
            }), in: 0...max(1, total),
            onEditingChanged: { editing in
                if !editing || session.seeking == nil { session.scrubbing(editing) }
            })
        .disabled(!engine.hasTimeline || total <= 0)
        .accessibilityLabel("播放进度")
        .accessibilityValue(MediaTime.string(time) + " / " + MediaTime.string(total))
    }
}

struct PlaybackSpeedChoices: View {
    let session: any PlaybackSurfaceTarget
    var changed: () -> Void = {}

    var body: some View {
        ForEach(MediaPreferences.speeds, id: \.self) { speed in
            Button(speed.formatted() + "×",
                   systemImage: Float(speed) == session.engine.speed ? "checkmark" : "speedometer") {
                session.fastForward(false)
                session.engine.speed = Float(speed)
                changed()
                session.armDismissal()
            }
        }
    }
}
