import KazumiCore
import SwiftUI

struct EmbyCanvas: View {
    let input: EmbyInput
    let skip: Int
    @Binding var motion: PlaybackSwipe?
    @State private var lastMove = ContinuousClock.now

    var body: some View {
        let engine = input.engine
        MacVideoSurface(workspace: nil, fill: input.fill, picture: input.picture, resolution: nil,
                        player: engine.player, video: engine.surface,
                        algorithm: .bicubic, keysBlocked: input.seeking != nil || input.picture.error != nil,
                        action: handle)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { handle(.fullScreen) }
            .onTapGesture { handle(.toggle) }
            .onContinuousHover { phase in
                if case .active = phase, lastMove.duration(to: .now) > .milliseconds(200) {
                    lastMove = .now
                    input.controls = true
                    input.armDismissal()
                }
            }
    }

    private func handle(_ key: MacPlayerKey) {
        switch key.action(locked: input.locked, fullScreen: input.expanded,
                          transportAvailable: !input.picture.active && input.seeking == nil) {
        case nil: return
        case .closePlayer: input.onClose?(); return
        case .toggleFullScreen: input.expanded.toggle()
        case .revealControls: break
        case .playback:
            switch key {
            case .toggle: input.toggle()
            case .back: input.jump(-Double(skip))
            case .forward: input.jump(Double(skip))
            case .mute: input.muted.toggle()
            case .quieter, .louder:
                input.volume = min(1, max(0, input.volume + (key == .louder ? 0.05 : -0.05)))
                input.muted = false
                input.flash("音量 " + input.volume.formatted(.percent.precision(.fractionLength(0))))
            default: break
            }
        }
        input.controls = true
        input.armDismissal()
    }
}
