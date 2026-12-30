import AVKit
import KazumiCore
import SwiftUI

struct MacPlayerHost: View {
    let workspace: MacWorkspace
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        ZStack {
            Color.black
            if let player = workspace.player {
                MacPlayer(session: player).id(ObjectIdentifier(player))
            }
        }
        .frame(minWidth: 650, minHeight: 366)
        .windowFullScreenBehavior(.enabled)
        .ignoresSafeArea()
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard let window = note.object as? NSWindow, window === workspace.videoWindow else { return }
            workspace.closePlayer()
        }
        .onAppear { if workspace.player == nil { dismissWindow(id: "player") } }
    }
}

private struct MacPlayer: View {
    private enum FocusedSlider: Hashable { case progress, volume }

    @Bindable var session: PlaybackSession
    @FocusState private var focusedSlider: FocusedSlider?
    @Environment(MacWorkspace.self) private var workspace
    @Environment(\.kazumiTint) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var sheet: PlayerSheet?
    @State private var waiting: UUID?
    @State private var isFullScreen = false
    @State private var lastMove = ContinuousClock.now
    @AppStorage("skipSeconds") private var skip = 10
    @AppStorage("playerVolume") private var volume = 1.0
    @State private var muted = false

    private var engine: AppleEngine { session.engine }
    private var recovery: Bool { session.issue != nil || (waiting != nil && session.waitingID == waiting) }
    private var visible: Bool { session.controls || session.showNext || recovery }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                MacVideoSurface(
                    workspace: workspace, session: session, player: engine.player,
                    video: engine.surface, enhanceOnline: !recovery && session.enhanceOnlineVideo,
                    algorithm: engine.resolution.useAnime4K ? .anime4K : .bicubic,
                    sliderFocused: focusedSlider != nil, action: handle
                )
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { tapVideo(.fullScreen) }
                .onTapGesture { tapVideo(.toggle) }
                .accessibilityLabel("视频画面")
                if session.renderer.active {
                    Color.black
                    ReceiverControls(session: session)
                } else if session.picture.active {
                    Color.black
                    Button("返回播放器", systemImage: "pip.exit") { session.picture.toggle() }
                        .buttonStyle(.glass)
                } else {
                    PlayerOverlay(session: session)
                    if visible {
                        if session.locked && !recovery {
                            Button("解锁", systemImage: "lock.fill") {
                                session.locked = false
                                reveal()
                            }.buttonStyle(.glass)
                        } else {
                            VStack(spacing: 8) {
                                header
                                if recovery {
                                    PlaybackRecovery(session: session, sheet: $sheet)
                                } else {
                                    Spacer(minLength: 0)
                                    next
                                    deck(layout: MacPlayerLayout(width: geo.size.width))
                                }
                            }
                            .padding(.horizontal, 18).padding(.bottom, 18)
                            .transition(.opacity)
                        }
                    } else {
                        UpNextPrompt(session: session)
                            .padding(22).frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    if !recovery {
                        feedback
                        // Stay below the header even when hovering reveals the controls.
                        ScrubReturnButton(session: session)
                            .padding(.leading, 18).padding(.top, 96)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            }
            .onContinuousHover { phase in
                if case .active = phase, !session.showingSheet {
                    let now = ContinuousClock.now
                    if !session.controls || lastMove.duration(to: now) > .milliseconds(220) {
                        lastMove = now
                        reveal()
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: visible)
        }
        .foregroundStyle(.white)
        .tint(.white)
        .buttonStyle(.plain)
        .environment(\.colorScheme, .dark)
        .navigationTitle(session.show.title)
        .focusedSceneValue(
            \.kazumiPlayerShortcuts,
            !voiceOver && focusedSlider == nil && sheet == nil && !session.showingSheet
                && session.notice == nil && !session.locked && !session.renderer.active
                && !session.renderer.preparing
        )
        .onAppear { applyVolume() }
        .onChange(of: volume) { _, _ in applyVolume() }
        .onChange(of: muted) { _, _ in applyVolume() }
        .onChange(of: workspace.app.ruleStore.macPreviewsAllowed) { _, _ in
            session.macPreviewSettingChanged()
        }
        .onChange(of: workspace.app.ruleStore.macRecoveryAllowed) { _, _ in
            session.macPreviewSettingChanged()
        }
        .onChange(of: workspace.app.resumeRequest) { _, _ in
            if !session.showingSheet, !session.locked, !session.renderer.active, !recovery { session.play(true) }
        }
        .onChange(of: session.picture.active) { _, active in engine.resolution.setPictureActive(active) }
        .onChange(of: session.picture.error) { _, error in
            if let error { session.notice = error; session.picture.error = nil }
        }
        .onChange(of: session.engine.resolution.notice) { _, message in
            if let message { session.flash(message); engine.resolution.notice = nil }
        }
        .onChange(of: session.overlays.issue) { _, message in
            if let message { session.flash(message); session.overlays.issue = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
            if note.object as? NSWindow === workspace.videoWindow { isFullScreen = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            if note.object as? NSWindow === workspace.videoWindow { isFullScreen = false }
        }
        .task(id: session.waitingID) {
            waiting = nil
            guard let token = session.waitingID else { return }
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard !Task.isCancelled, session.waitingID == token else { return }
            session.controls = true
            waiting = token
        }
        .onChange(of: sheet) { _, value in
            if value != nil && !session.showingSheet { session.modal(true) }
        }
        .sheet(
            item: $sheet,
            onDismiss: {
                if sheet == nil { session.modal(false) }
            }
        ) { page in
            NavigationStack {
                Group {
                    switch page {
                    case .settings: PlaybackOptions(session: session) {}
                    case .proxy: CatalogProxySettings()
                    case .comments: OverlayOptions(session: session, close: { sheet = nil })
                    case .episodes: EpisodeSwitcher(session: session) { sheet = nil }
                    case .together: WatchRoomView(session: session)
                    case .sources:
                        SourcePicker(request: session.request, playback: session) { queue in
                            sheet = nil
                            session.replace(queue)
                        }
                    }
                }
                .toolbar { CloseButton { sheet = nil } }
            }
            .macSheet()
            .buttonStyle(.automatic)
            .foregroundStyle(.primary)
            .tint(theme)
        }
        .statusMessage($session.notice)
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.show.title).font(.headline).lineLimit(1)
                if !session.chapter.isEmpty {
                    Text(session.chapter).font(.subheadline).foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1).accessibilityIdentifier("playingChapter")
                }
                OnlinePictureLabel(session: session)
            }
            .shadow(radius: 4)
            Spacer()
            HStack(spacing: 6) {
                if session.picture.possible {
                    control("画中画", "pip.enter", "togglePicture") { session.picture.toggle() }
                }
                MacRoutePicker(player: engine.player).frame(width: 30, height: 30).help("隔空播放")
                if !session.queue.isTest {
                    control("切换视频源", "rectangle.stack", "switchSource") { sheet = .sources }
                }
                control("播放选项", "ellipsis", "playerOptions") { sheet = .settings }
            }
            .padding(.horizontal, 7).padding(.vertical, 4)
            .glassEffect(.regular, in: Capsule())
        }
        .padding(.leading, isFullScreen ? 0 : 70).padding(.top, 14)
        .background {
            LinearGradient(colors: [.black.opacity(0.68), .clear], startPoint: .top, endPoint: .bottom)
                .padding(.horizontal, -18).padding(.bottom, -44).allowsHitTesting(false)
        }
    }

    @ViewBuilder private var feedback: some View {
        if session.seeking != nil {
            SeekPreview(session: session)
        } else if let banner = session.banner {
            Text(banner).font(.headline.monospacedDigit())
                .padding(.vertical, 10).padding(.horizontal, 16)
                .background(.black.opacity(0.72), in: Capsule()).allowsHitTesting(false)
        } else if session.resolving || engine.buffering {
            ProgressView(session.loadingText)
                .padding(20).background(.black.opacity(0.6), in: .rect(cornerRadius: 20))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var next: some View {
        if session.showNext, let number = session.nextNumber {
            Button("播放" + session.queue.request.episodeLabel(number), systemImage: "forward.end.fill") {
                session.select(session.index + 1)
            }
            .buttonStyle(.glass).controlSize(.large).padding(.bottom, 12)
            .accessibilityIdentifier("playFollowing")
        } else {
            UpNextPrompt(session: session)
        }
    }

    private func deck(layout: MacPlayerLayout) -> some View {
        VStack(spacing: 6) {
            timeBar
            ZStack {
                HStack(spacing: 6) {
                    speed
                    control(
                        OverlayOptions.title(engine),
                        "captions.bubble", "mediaTracks"
                    ) { sheet = .comments }
                    Spacer()
                    control(
                        muted ? "取消静音" : "静音", muted || volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        "mutePlayback"
                    ) { handle(.mute) }
                    Slider(
                        value: Binding(
                            get: { muted ? 0 : volume },
                            set: {
                                volume = $0; muted = false
                            }), in: 0...1
                    )
                    .focused($focusedSlider, equals: .volume)
                    .frame(width: layout.volumeWidth).accessibilityLabel("音量").accessibilityIdentifier(
                        "mediaVolume")
                    if session.queue.tracks.count > 1 {
                        control("选集", "list.bullet", "showEpisodes") { sheet = .episodes }
                    }
                    control(
                        isFullScreen ? "退出全屏" : "进入全屏",
                        isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        "toggleFullScreen"
                    ) { handle(.fullScreen) }
                }
                HStack(spacing: layout.transportSpacing) {
                    if session.queue.tracks.count > 1 {
                        control("上一集", "backward.end.fill", "previousEpisode") { session.select(session.index - 1) }
                            .disabled(!session.hasPrevious || session.together.active)
                    }
                    control("快退 \(skip) 秒", "gobackward.\(skip)", "seekBack", size: 18) { handle(.back) }
                    control(
                        engine.intendsPlayback ? "暂停" : "播放",
                        engine.intendsPlayback ? "pause.fill" : "play.fill", "playPause", size: 23
                    ) { handle(.toggle) }
                    control("快进 \(skip) 秒", "goforward.\(skip)", "seekForward", size: 18) { handle(.forward) }
                    if session.queue.tracks.count > 1 {
                        control("下一集", "forward.end.fill", "nextEpisode") { session.select(session.index + 1) }
                            .disabled(!session.hasNext || session.together.active)
                    }
                }
            }
        }
        .padding(.horizontal, 19).padding(.top, 11).padding(.bottom, 10)
        .frame(maxWidth: 840)
        .glassEffect(.regular, in: .rect(cornerRadius: 31))
    }

    private var speed: some View {
        Menu {
            Picker(
                "速度",
                selection: Binding(
                    get: { Double(engine.speed) },
                    set: {
                        engine.speed = Float($0)
                        session.updateSystem()
                    })
            ) {
                ForEach(MediaPreferences.speeds, id: \.self) { value in Text(value.formatted() + "×").tag(value) }
            }
        } label: {
            Text(Double(engine.speed).formatted(.number.precision(.fractionLength(0...2))) + "×")
                .font(.body.monospacedDigit().weight(.semibold)).frame(minWidth: 39, minHeight: 32)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(session.together.active).help("播放速度").accessibilityIdentifier("playSpeed")
    }

    private var timeBar: some View {
        let time = session.seeking ?? engine.position
        let total = max(0, engine.duration)
        return HStack(spacing: 10) {
            Text(MediaTime.string(time)).accessibilityIdentifier("currentTime")
            Slider(
                value: Binding(
                    get: { min(total, time) },
                    set: { value in
                        if session.seeking == nil { session.scrubbing(true) }
                        session.seeking = value
                    }), in: 0...max(1, total),
                onEditingChanged: { editing in
                    // macOS can set the value before delivering its begin-editing callback.
                    if !editing || session.seeking == nil { session.scrubbing(editing) }
                }
            )
            .focused($focusedSlider, equals: .progress)
            .disabled(!engine.hasTimeline || total <= 0)
            .accessibilityLabel("播放进度")
            .accessibilityValue(MediaTime.string(time) + " / " + MediaTime.string(total))
            .accessibilityIdentifier("mediaProgress")
            .background(alignment: .top) { BulletDistribution(session: session).offset(y: -7) }
            Text(MediaTime.string(total)).accessibilityIdentifier("duration")
                .help("还剩 " + MediaTime.string(max(0, total - time)))
        }
        .font(.callout.monospacedDigit())
    }

    private func control(
        _ label: String, _ symbol: String, _ id: String, size: CGFloat = 15,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action(); reveal()
        } label: {
            Image(systemName: symbol).font(.system(size: size, weight: .medium)).frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label).accessibilityIdentifier(id).help(label)
    }

    private func applyVolume() {
        engine.player.volume = Float(max(0, min(volume, 1)))
        engine.player.isMuted = muted
    }

    private func reveal() {
        session.controls = true
        session.armDismissal()
    }

    private func tapVideo(_ key: MacVideoSurface.Key) {
        focusedSlider = nil
        handle(key)
    }

    private func handle(_ key: MacVideoSurface.Key) {
        guard !session.showingSheet, session.notice == nil, !session.renderer.active else { return }
        let window = workspace.videoWindow
        switch key.action(
            locked: session.locked, fullScreen: window?.styleMask.contains(.fullScreen) == true,
            transportAvailable: !recovery && !session.picture.active)
        {
        case nil: return
        case .revealControls: reveal(); return
        case .toggleFullScreen: workspace.toggleFullScreen()
        case .closePlayer: window?.performClose(nil); return
        case .playback:
            switch key {
            case .toggle: session.toggle()
            case .back: session.jump(-Double(skip))
            case .forward: session.jump(Double(skip))
            case .mute: muted.toggle()
            case .quieter, .louder:
                volume = min(1, max(0, volume + (key == .louder ? 0.05 : -0.05)))
                muted = false
                session.flash("音量 " + volume.formatted(.percent.precision(.fractionLength(0))))
            default: break
            }
        }
        reveal()
    }
}
