import KazumiCore
import SwiftUI

struct PlaybackProgress {
    let position: Double
    let duration: Double
    let available: Bool
}

@MainActor protocol PlaybackSeeking: AnyObject {
    var progress: PlaybackProgress { get }
    var seeking: Double? { get set }
    func scrubbing(_ active: Bool)
    func cancelScrubbing()
}

extension AppleEngine {
    var timelineProgress: PlaybackProgress {
        PlaybackProgress(position: position, duration: duration, available: hasTimeline)
    }
}

extension PlaybackSession: PlaybackSeeking {
    var progress: PlaybackProgress { engine.timelineProgress }
}

struct PlaybackTimeline: View {
    let session: any PlaybackSeeking

    var body: some View {
        let progress = session.progress
        let total = max(0, progress.duration)
        let time = session.seeking ?? progress.position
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
        .disabled(!progress.available || total <= 0)
        .accessibilityLabel("播放进度")
        .accessibilityValue(MediaTime.string(time) + " / " + MediaTime.string(total))
    }
}

struct PlaybackSpeedChoices: View {
    let speed: Float
    let select: (Float) -> Void

    var body: some View {
        ForEach(MediaPreferences.speeds, id: \.self) { value in
            Button(value.formatted() + "×",
                   systemImage: Float(value) == speed ? "checkmark" : "speedometer") {
                select(Float(value))
            }
        }
    }
}
