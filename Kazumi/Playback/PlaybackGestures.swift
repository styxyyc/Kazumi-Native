import AVFoundation
import KazumiCore
import SwiftUI

struct PlaybackGestures: View {
    let session: PlaybackSession
    let skip: Int
    let rotation: PlaybackRotation
    @Environment(\.scenePhase) private var phase
    @State private var brightness = PlaybackBrightness()
    @AppStorage("swipeToSeek") private var swipeToSeek = true
    @AppStorage("brightnessVolumeGesture") private var adjustLevels = true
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
                .onChange(of: adjustLevels) { _, enabled in
                    if !enabled {
                        if case .level = motion { motion = .ignore }
                        brightness.restore()
                    }
                }
                .onChange(of: session.locked) { _, locked in if locked { cancel() } }
                .onChange(of: session.picture.active) { _, active in
                    if active { cancel(); brightness.restore() }
                }
                .onChange(of: phase) { _, phase in
                    if phase != .active { cancel(); brightness.restore() }
                }
                .onDisappear { cancel(); brightness.restore() }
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

    private var acceptsDrag: Bool {
        phase == .active && !session.locked && !session.showingSheet && session.notice == nil
            && !zooming && !pressing && !UIAccessibility.isVoiceOverRunning && session.issue == nil
    }

    private var localPlayback: Bool {
        !session.picture.active && !session.renderer.active && !session.engine.player.isExternalPlaybackActive
    }

    private func swipe(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 18)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                guard acceptsDrag else {
                    cancel()
                    motion = .ignore
                    return
                }
                let x = value.translation.width, y = value.translation.height
                if motion == nil {
                    guard session.seeking == nil else { motion = .ignore; return }
                    if swipeToSeek && abs(x) > 1.45 * abs(y) && session.engine.hasTimeline
                        && session.engine.duration > 0
                    {
                        motion = .skip(start: session.engine.position, anchor: value.startLocation)
                        session.scrubbing(true)
                    } else if !adjustLevels {
                        motion = y > 1.7 * abs(x) ? .close : .ignore
                    } else {
                        motion = .vertical(
                            from: value.startLocation, translation: value.translation, in: size,
                            brightness: localPlayback && value.startLocation.x < size.width / 2
                                ? brightness.initial(in: rotation.scene) : nil,
                            volume: CGFloat(session.engine.player.volume))
                    }
                }
                if case let .level(control, start, _) = motion {
                    guard localPlayback, session.seeking == nil else { motion = .ignore; return }
                    let level = PlaybackSwipe.adjusted(start, translation: y, height: size.height)
                    switch control {
                    case .brightness:
                        guard brightness.apply(level, in: rotation.scene) else {
                            motion = .ignore
                            return
                        }
                    case .volume:
                        session.engine.player.volume = Float(level)
                    }
                    motion = .level(control, start: start, value: level)
                } else if let time = motion?.preview(at: value.location, in: size, duration: session.engine.duration) {
                    session.seeking = time
                }
            }
            .onEnded { value in
                guard acceptsDrag else { cancel(); return }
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

/// Only undo brightness changes that still belong to this player.
@MainActor private final class PlaybackBrightness {
    private weak var display: UIScreen?
    private var original: CGFloat = 0
    private var applied: CGFloat = 0

    private func screen(in scene: UIWindowScene?) -> UIScreen? {
        // UIKit supports brightness on the built-in display only. Never target a different scene.
        guard let scene, scene.activationState == .foregroundActive, scene.screen === UIScreen.main else { return nil }
        return scene.screen
    }

    func initial(in scene: UIWindowScene?) -> CGFloat? {
        guard let screen = screen(in: scene) else { return nil }
        let current = screen.brightness
        if display !== screen || current != applied { display = nil }
        applied = current
        return current
    }

    func apply(_ value: CGFloat, in scene: UIWindowScene?) -> Bool {
        guard let screen = screen(in: scene) else { return false }
        guard screen.brightness == applied else {
            display = nil
            return false
        }
        guard value != applied else { return true }
        if display == nil { original = applied }
        screen.brightness = value
        applied = screen.brightness
        display = applied == original ? nil : screen
        return true
    }

    func restore() {
        defer { display = nil }
        guard let display, display.brightness == applied else { return }
        display.brightness = original
    }
}
