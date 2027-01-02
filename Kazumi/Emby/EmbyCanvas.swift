#if os(iOS)
import SwiftUI

extension EmbyInput: PlaybackGestureTarget {
    var gestures: PlaybackGestureState {
        .init(engine: engine, locked: locked, picture: picture, sheet: false,
              notice: picture.error != nil, failed: engine.problem != nil, casting: false)
    }
    func unlockGestures() { locked = false; controls = true }
    func setGestureFill(_ fill: Bool) { self.fill = fill; armDismissal() }
}

struct EmbyCanvas: View {
    let input: EmbyInput
    let skip: Int
    @Binding var motion: PlaybackSwipe?
    @State private var rotation = PlaybackRotation()

    var body: some View {
        let engine = input.engine
        ZStack {
            VideoSurface(player: engine.player, video: engine.surface, fill: input.fill,
                         picture: input.picture, resolution: engine.resolution, enhanceOnline: false,
                         rotation: rotation, handleKey: key)
                .allowsHitTesting(false)
            PlaybackGestures(session: input, skip: skip, rotation: rotation, motion: $motion)
            if case let .level(control, _, value) = motion {
                PlaybackLevelHUD(control: control, value: value)
            }
        }
        .onDisappear { rotation.restore() }
    }

    private func key(_ command: UIKeyCommand) {
        guard !input.locked, !input.picture.active, input.seeking == nil else { return }
        switch command.input {
        case " ": input.toggle()
        case UIKeyCommand.inputLeftArrow: input.jump(-Double(skip))
        case UIKeyCommand.inputRightArrow: input.jump(Double(skip))
        case UIKeyCommand.inputEscape: input.onClose?()
        default: return
        }
    }
}
#endif
