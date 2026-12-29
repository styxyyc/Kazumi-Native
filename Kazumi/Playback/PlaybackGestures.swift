import AVFoundation
import KazumiCore
import SwiftUI

struct PlaybackGestures: View {
    let session: PlaybackSession
    let skip: Int
    @AppStorage("swipeToSeek") private var swipeToSeek = true
    @AppStorage("holdToSpeed") private var hold = true
    @GestureState private var pressing = false
    @GestureState private var dragging = false
    @GestureState private var zooming = false
    @Binding var motion: PlaybackSwipe?

    var body: some View {
        GeometryReader { bounds in
            Color.clear
                .contentShape(Rectangle())
                .gesture(taps(bounds.size))
                .simultaneousGesture(holdGesture)
                .simultaneousGesture(swipe(bounds.size))
                .simultaneousGesture(
                    MagnifyGesture()
                        .updating($zooming) { _, state, _ in state = true }
                        .onEnded { value in
                            guard !session.locked else { return }
                            if value.magnification > 1.06 { session.fill = true }
                            if value.magnification < 0.94 { session.fill = false }
                            session.armDismissal()
                        }
                )
                .onChange(of: pressing) { _, active in
                    if !active {
                        session.fastForward(false)
                    } else if hold && !session.locked && !zooming && motion == nil {
                        session.fastForward(true)
                    }
                }
                .onChange(of: zooming) { _, active in
                    if active { cancel(); session.fastForward(false) }
                }
                .onChange(of: dragging) { _, active in
                    if !active {
                        Task { @MainActor in
                            await Task.yield()
                            if !dragging { cancel() }
                        }
                    }
                }
                .onChange(of: session.showingSheet) { _, open in
                    if open { cancel() }
                }
                .onDisappear { cancel() }
                .accessibilityElement()
                .accessibilityLabel("播放画面")
                .accessibilityIdentifier("videoGestures")
                .accessibilityHint("轻点显示或隐藏控制")
                .accessibilityAction { session.showControls() }
                .accessibilityActions {
                    if session.locked {
                        Button("解锁") {
                            session.locked = false; session.controls = true
                        }
                    } else {
                        Button(session.engine.intendsPlayback ? "暂停" : "播放") { session.toggle() }
                        Button("前进 \(skip) 秒") { session.jump(Double(skip)) }
                        Button("后退 \(skip) 秒") { session.jump(-Double(skip)) }
                    }
                }
        }.ignoresSafeArea()
    }

    private func taps(_ size: CGSize) -> some Gesture {
        SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture()).onEnded { gesture in
            switch gesture {
            case .first(let tap):
                guard !session.locked, session.issue == nil else { return }
                let ratio = tap.location.x / max(1, size.width)
                if ratio < 0.37 {
                    session.jump(-Double(skip))
                } else if ratio > 0.63 {
                    session.jump(Double(skip))
                } else {
                    session.toggle()
                }
            case .second: session.showControls()
            }
        }
    }

    private var holdGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.44, maximumDistance: 16)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($pressing) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
    }

    private func swipe(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 18)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                guard !session.locked, !session.showingSheet, !zooming, !pressing,
                    !UIAccessibility.isVoiceOverRunning, session.issue == nil
                else { return }
                let x = value.translation.width, y = value.translation.height
                if motion == nil {
                    if swipeToSeek && abs(x) > 1.45 * abs(y) && session.engine.hasTimeline
                        && session.engine.duration > 0
                    {
                        motion = .skip(start: session.engine.position, anchor: value.startLocation)
                        session.scrubbing(true)
                    } else if y > 1.7 * abs(x) {
                        motion = .close
                    } else {
                        motion = .ignore
                    }
                }
                if let time = motion?.preview(at: value.location, in: size, duration: session.engine.duration) {
                    session.seeking = time
                }
            }
            .onEnded { value in
                guard !session.locked, !zooming, !pressing else { cancel(); return }
                switch motion {
                case .skip: session.scrubbing(false)
                case .close
                where value.translation.height >= min(size.height * 0.24, 146)
                    && value.translation.height > 1.55 * abs(value.translation.width):
                    session.onClose?()
                default: break
                }
                motion = nil
            }
    }

    private func cancel() {
        if case .skip = motion { session.cancelScrubbing() }
        motion = nil
    }
}
