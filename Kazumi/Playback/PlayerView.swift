import AVKit
import KazumiCore
import SwiftUI
import UniformTypeIdentifiers

struct PlayerView: View {
    @Environment(\.kazumiTint) private var theme
    @State private var session: PlaybackSession
    @State private var rotation = PlaybackRotation()
    @State private var swipe: PlaybackSwipe?
    @State private var sheet: PlayerSheet?
    @State private var delayedWait: UUID?
    @State private var detent: PresentationDetent = .medium
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("backgroundAudio") private var background = false
    @AppStorage("autoPiP") private var autoPiP = false
    @AppStorage("skipSeconds") private var skip = 10

    init(queue: Playlist) { _session = State(initialValue: PlaybackSession(queue: queue)) }

    var body: some View {
        @Bindable var session = session
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let recovery = session.issue != nil || (delayedWait != nil && delayedWait == session.waitingID)
            let acceptKeys =
                phase == .active && sheet == nil && !session.showingSheet && session.notice == nil && !recovery
                && !session.renderer.active && !session.picture.active
            let episodeKeys = acceptKeys && swipe == nil && Self.canChangeEpisode(session)
            let handleKey: @MainActor (UIKeyCommand) -> Void = { [session, skip] command in
                Self.playbackKey(command, in: session, skip: skip)
            }
            ZStack {
                Color.black.ignoresSafeArea()
                VideoSurface(
                    player: session.engine.player, video: session.engine.surface, fill: session.fill,
                    picture: session.picture, resolution: session.engine.resolution,
                    enhanceOnline: !recovery && session.enhanceOnlineVideo,
                    rotation: rotation,
                    handleKey: acceptKeys ? handleKey : nil,
                    hasPrevious: episodeKeys && session.hasPrevious,
                    hasNext: episodeKeys && session.hasNext
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
                if session.renderer.active {
                    Color.black.ignoresSafeArea()
                    ReceiverControls(session: session)
                } else {
                    if recovery {
                        Color.black.opacity(0.68).ignoresSafeArea()
                    } else {
                        PlayerOverlay(session: session)
                        PlaybackGestures(session: session, skip: skip, rotation: rotation, motion: $swipe)
                    }
                    if !recovery && (session.engine.buffering || session.resolving || session.recoveringSource) {
                        ProgressView(session.loadingText)
                            .tint(.white).padding(22)
                            .background(.black.opacity(0.53), in: .rect(cornerRadius: 22))
                            .allowsHitTesting(false)
                    }
                    if !recovery && session.picture.active {
                        Button("返回播放器", systemImage: "pip.exit") { session.picture.toggle() }
                            .buttonStyle(.glass)
                    }
                    if session.controls || recovery || session.showNext {
                        if session.locked && !recovery {
                            Button("解锁", systemImage: "lock.fill") {
                                session.locked = false; session.armDismissal()
                            }.buttonStyle(.glass).accessibilityIdentifier("unlockControls")
                        } else {
                            VStack(spacing: 4) {
                                header(wide: geo.size.width > 580)
                                if recovery {
                                    PlaybackRecovery(session: session, sheet: $sheet)
                                } else {
                                    Spacer(minLength: 0)
                                        .frame(maxWidth: .infinity)
                                        .overlay(alignment: .topLeading) {
                                            ScrubReturnButton(session: session)
                                        }
                                    if session.showNext, let number = session.nextNumber {
                                        let label = session.queue.request.episodeLabel(number)
                                        Button("播放" + label, systemImage: "forward.end.fill") {
                                            session.select(session.index + 1)
                                        }
                                        .buttonStyle(.glassProminent).padding(.bottom, 15)
                                        .accessibilityIdentifier("playFollowing")
                                    } else {
                                        UpNextPrompt(session: session)
                                    }
                                    PlaybackDeck(
                                        session: session, sheet: $sheet, wide: geo.size.width > 600,
                                        fitsExtraTrackButton: geo.size.width >= 426, landscape: landscape,
                                        rotation: rotation
                                    )
                                    .frame(maxWidth: 840)
                                }
                            }
                            .padding(.horizontal, landscape ? 18 : 14)
                            .padding(.top, landscape ? 11 : 6)
                            .padding(.bottom, landscape ? 12 : 16)
                            .transition(.opacity)
                        }
                    } else {
                        ScrubReturnButton(session: session)
                            .padding(.horizontal, landscape ? 18 : 14).padding(.top, 12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        UpNextPrompt(session: session)
                            .padding(.horizontal, 20).padding(.bottom, 22)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    if !recovery && session.seeking != nil {
                        SeekPreview(session: session, hint: swipe?.hint)
                    } else if !recovery, case let .level(control, _, value) = swipe {
                        PlaybackLevelHUD(control: control, value: value)
                    } else if let banner = session.banner, !recovery {
                        Text(banner).font(.headline.monospacedDigit())
                            .multilineTextAlignment(.center)
                            .padding(.vertical, 12).padding(.horizontal, 16)
                            .background(.black.opacity(0.72), in: .rect(cornerRadius: 20))
                            .padding(.horizontal, 12).allowsHitTesting(false)
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: session.controls)
        }
        .foregroundStyle(.white)
        .tint(.white)
        .preferredColorScheme(.dark)
        .statusBarHidden(!session.controls)
        .persistentSystemOverlays(session.controls ? .automatic : .hidden)
        .onAppear {
            session.onClose = { dismiss() }
            session.start(app)
        }
        .task(id: session.waitingID) {
            if delayedWait != nil && session.waitingID == nil { session.armDismissal() }
            delayedWait = nil
            guard let token = session.waitingID else { return }
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard !Task.isCancelled, session.waitingID == token else { return }
            session.controls = true
            delayedWait = token
        }
        .onDisappear {
            rotation.restore(); session.onClose = nil; session.stop()
        }
        .onChange(of: app.receivedVideos.count) { _, count in
            if count > 0 { session.flash("退出播放后可导入视频") }
        }
        .onChange(of: app.resumeRequest) { _, token in
            if token != nil, !session.renderer.active, !session.showingSheet, session.issue == nil, !session.locked
            {
                session.play(true)
            }
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active { session.save() }
            if newPhase == .background { session.together.leave() } else { session.enteringForeground() }
        }
        .onChange(of: background) { _, enabled in session.setBackgroundAudio(enabled) }
        .task(id: phase) {
            if phase == .background { await session.enteringBackground(automaticPicture: autoPiP) }
        }
        .onChange(of: session.renderer.active) { _, active in if active { sheet = nil } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.didBecomeInactiveNotification)) {
            notice in
            guard
                let context = notice.userInfo?[AVAudioSession.deactivationContextKey]
                    as? AVAudioSession.DeactivationContext,
                context.source == .system
            else { return }
            if context.interruptionContext?.reason == .routeDisconnected {
                session.outputDisconnected()
            } else {
                session.interruption(began: true, mayResume: false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.resumptionRecommendationNotification)) {
            notice in
            guard
                let context = notice.userInfo?[AVAudioSession.resumptionContextKey]
                    as? AVAudioSession.ResumptionContext
            else { return }
            session.interruption(began: false, mayResume: context.recommendation == .shouldResume)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notice in
            if let raw = (notice.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue,
                AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable
            {
                session.outputDisconnected()
            }
        }
        .onChange(of: session.picture.active) { _, active in
            session.engine.resolution.setPictureActive(active)
        }
        .onChange(of: session.engine.resolution.notice) { _, message in
            if let message { session.flash(message); session.engine.resolution.notice = nil }
        }
        .onChange(of: session.picture.error) { _, error in
            if let error { session.notice = error; session.picture.error = nil }
        }
        .onChange(of: session.overlays.issue) { _, error in
            if let error { session.flash(error); session.overlays.issue = nil }
        }
        .onChange(of: sheet) { _, value in
            if value != nil && !session.showingSheet { session.modal(true) }
        }
        .sheet(item: $sheet, onDismiss: restoreAfterSheet) { page in
            NavigationStack {
                Group {
                    switch page {
                    case .settings: PlaybackOptions(session: session) { detent = .large }
                    case .proxy: CatalogProxySettings().onAppear { detent = .large }
                    case .together: WatchRoomView(session: session).onAppear { detent = .large }
                    case .comments:
                        OverlayOptions(session: session, expand: { detent = .large }) { sheet = nil }
                    case .episodes:
                        EpisodeSwitcher(session: session) { sheet = nil }
                            .onAppear {
                                if session.queue.tracks.count > 4 || typeSize.isAccessibilitySize {
                                    detent = .large
                                }
                            }
                    case .sources:
                        SourcePicker(request: session.request, playback: session) { queue in
                            sheet = nil; session.replace(queue)
                        }
                    }
                }
                .toolbar { CloseButton() }
            }
            .presentationDetents([.medium, .large], selection: $detent)
            .presentationDragIndicator(.visible)
            .tint(theme)
        }
        .statusMessage($session.notice)
    }

    // The binding can be nil while a search field still owns keyboard focus.
    // Resume only after UIKit has dismissed the whole presentation.
    private func restoreAfterSheet() {
        guard sheet == nil else { return }
        detent = .medium
        if session.showingSheet { session.modal(false) }
    }

    private static func canChangeEpisode(_ session: PlaybackSession) -> Bool {
        !session.locked && session.seeking == nil && !session.together.active
            && !session.renderer.active && !session.renderer.preparing && !session.picture.active
    }

    static func playbackKey(_ command: UIKeyCommand, in session: PlaybackSession, skip: Int) {
        guard let key = command.input, !session.showingSheet, session.issue == nil, session.notice == nil else {
            return
        }
        if command.modifierFlags == .command {
            guard canChangeEpisode(session) else { return }
            switch key {
            case UIKeyCommand.inputLeftArrow where session.hasPrevious: session.select(session.index - 1)
            case UIKeyCommand.inputRightArrow where session.hasNext: session.select(session.index + 1)
            default: return
            }
            return
        }
        guard command.modifierFlags.isEmpty else { return }
        if key == UIKeyCommand.inputEscape {
            if session.locked { session.controls = true } else { session.onClose?() }
            return
        }
        guard !session.locked, session.seeking == nil else { return }
        switch key {
        case " ": session.toggle()
        case UIKeyCommand.inputLeftArrow: session.jump(-Double(skip))
        case UIKeyCommand.inputRightArrow: session.jump(Double(skip))
        default: return
        }
        session.controls = true
        session.armDismissal()
    }

    private var playingTitle: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(session.show.title).font(.headline).lineLimit(1).minimumScaleFactor(0.74)
            Text(session.chapter).font(.caption).foregroundStyle(.white.opacity(0.86))
                .lineLimit(2).minimumScaleFactor(0.78)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("playingChapter")
            OnlinePictureLabel(session: session)
        }
        .fixedSize(horizontal: false, vertical: true)
        .shadow(color: .black.opacity(0.9), radius: 4)
    }

    private func header(wide: Bool) -> some View {
        let stacked = typeSize.isAccessibilitySize && !wide
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.down").font(.headline.bold()).frame(width: 46, height: 46)
                        .contentShape(Circle())
                }.glassEffect(.regular.interactive(), in: .circle)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .accessibilityLabel("关闭播放器").accessibilityIdentifier("closePlayer")
                if stacked { Spacer(minLength: 0) } else { playingTitle }
                HStack(spacing: 0) {
                    if session.picture.possible {
                        Button {
                            session.picture.toggle()
                        } label: {
                            Image(systemName: session.picture.active ? "pip.exit" : "pip.enter")
                                .frame(width: 46, height: 46).contentShape(Rectangle())
                        }.accessibilityLabel(session.picture.active ? "退出画中画" : "画中画")
                            .accessibilityIdentifier("togglePicture")
                    }
                    AirPlayButton().frame(width: 44, height: 44)
                    if wide && !session.queue.isTest {
                        Button {
                            sheet = .sources
                        } label: {
                            Image(systemName: "rectangle.stack").frame(width: 46, height: 46).contentShape(
                                Rectangle())
                        }.accessibilityLabel("切换视频源")
                    }
                    Button {
                        sheet = .settings
                    } label: {
                        Image(systemName: "ellipsis").fontWeight(.bold).frame(width: 46, height: 46).contentShape(
                            Rectangle())
                    }.accessibilityLabel("播放选项").accessibilityIdentifier("playerOptions")
                }.dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .padding(.horizontal, 5).glassEffect(.regular, in: .capsule)
            }
            .buttonStyle(.plain)
            if stacked { playingTitle }
        }
    }

}

private struct PlaybackDeck: View {
    @Bindable var session: PlaybackSession
    @Binding var sheet: PlayerSheet?
    let wide: Bool
    let fitsExtraTrackButton: Bool
    let landscape: Bool
    let rotation: PlaybackRotation
    @AppStorage("skipSeconds") private var skip = 10
    @Environment(\.dynamicTypeSize) private var typeSize
    private var engine: AppleEngine { session.engine }
    private var elapsed: Double { session.seeking ?? engine.position }
    private var remaining: Double { max(0, engine.duration - elapsed) }

    private var elapsedTime: some View {
        Text(MediaTime.string(elapsed))
            .accessibilityLabel("已播放")
            .accessibilityValue(MediaTime.string(elapsed))
            .accessibilityIdentifier("elapsedTime")
    }

    private var timeLeft: some View {
        Text(engine.duration > 0 ? "−" + MediaTime.string(remaining) : "直播")
            .accessibilityLabel(engine.duration > 0 ? "剩余时间" : "直播")
            .accessibilityValue(engine.duration > 0 ? MediaTime.string(remaining) : "")
    }

    private var timeline: some View {
        Slider(
            value: Binding(get: { min(max(0, elapsed), max(1, engine.duration)) }, set: { session.seeking = $0 }),
            in: 0...max(1, engine.duration), onEditingChanged: session.scrubbing
        )
        .tint(.white).disabled(engine.duration <= 0)
        .accessibilityLabel("播放进度")
        .accessibilityValue(
            engine.duration > 0 ? "\(MediaTime.string(elapsed))，共 \(MediaTime.string(engine.duration))" : "直播"
        )
        .accessibilityIdentifier("timeline")
        .frame(minHeight: 44)
        .background(alignment: .top) { BulletDistribution(session: session) }
    }

    var body: some View {
        VStack(spacing: 1) {
            Group {
                if typeSize.isAccessibilitySize || (!wide && engine.duration >= 3600 && typeSize >= .xxLarge) {
                    VStack(spacing: 0) {
                        HStack {
                            elapsedTime
                            Spacer(minLength: 6)
                            timeLeft
                        }
                        .minimumScaleFactor(0.72)
                        .lineLimit(1)
                        .padding(.top, 5)
                        timeline
                    }
                } else {
                    HStack(spacing: 11) {
                        elapsedTime; timeline; timeLeft
                    }
                }
            }
            .font(.caption.monospacedDigit().weight(.medium))
            HStack(spacing: wide ? 6 : 2) {
                HStack(spacing: 10) {
                    if session.together.active {
                        icon("一起看，" + session.together.status, "person.2.fill") { sheet = .together }
                            .accessibilityIdentifier("currentRoom")
                    } else {
                        Menu {
                            ForEach(MediaPreferences.speeds, id: \.self) { speed in
                                Button(
                                    speed.formatted() + "×",
                                    systemImage: Float(speed) == engine.speed ? "checkmark" : "speedometer"
                                ) {
                                    engine.speed = Float(speed); session.updateSystem(); session.armDismissal()
                                }
                            }
                        } label: {
                            Text(engine.speed.formatted() + "×").font(.subheadline.weight(.semibold))
                                .lineLimit(1).minimumScaleFactor(0.58)
                                .frame(width: 48, height: 48).contentShape(Rectangle())
                        }
                        .accessibilityLabel("播放速度").accessibilityValue(engine.speed.formatted() + " 倍")
                        .accessibilityIdentifier("speed")
                    }
                    if wide || (fitsExtraTrackButton && session.queue.tracks.count > 1) {
                        icon(OverlayOptions.title(engine), "captions.bubble") { sheet = .comments }
                            .accessibilityIdentifier("playerSubtitles")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: wide ? 10 : 2) {
                    if wide && session.queue.tracks.count > 1 {
                        icon("上一集", "backward.end.fill") { session.select(session.index - 1) }
                            .disabled(!session.hasPrevious).opacity(session.hasPrevious ? 1 : 0.35)
                    }
                    icon("后退 \(skip) 秒", "gobackward.\(skip)") { session.jump(-Double(skip)) }
                        .accessibilityIdentifier("backward")
                    Button {
                        session.toggle()
                    } label: {
                        Image(systemName: engine.intendsPlayback ? "pause.fill" : "play.fill")
                            .font(.title.weight(.medium)).frame(width: wide ? 72 : 57, height: 55)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(engine.intendsPlayback ? "暂停" : "播放").accessibilityIdentifier("playPause")
                    #if DEBUG && targetEnvironment(simulator)
                    .accessibilityValue(
                        Text(verbatim: session.observations?.firstDisplayedTimeForUITest.map(MediaTime.string) ?? ""),
                        isEnabled: session.observations?.firstDisplayedTimeForUITest != nil)
                    #endif
                    icon("前进 \(skip) 秒", "goforward.\(skip)") { session.jump(Double(skip)) }
                        .accessibilityIdentifier("forward")
                    if wide && session.queue.tracks.count > 1 {
                        icon("下一集", "forward.end.fill") { session.select(session.index + 1) }
                            .disabled(!session.hasNext).opacity(session.hasNext ? 1 : 0.35)
                    }
                }.fixedSize(horizontal: true, vertical: false)
                HStack(spacing: 10) {
                    if session.queue.tracks.count > 1 {
                        icon("选集", "list.bullet") { sheet = .episodes }.accessibilityIdentifier("playerEpisodes")
                    } else if !wide {
                        icon(OverlayOptions.title(engine), "captions.bubble") { sheet = .comments }
                            .accessibilityIdentifier("playerSubtitles")
                    }
                    if wide {
                        icon(
                            session.fill ? "适应屏幕" : "铺满屏幕",
                            session.fill
                                ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                        ) {
                            session.fill.toggle(); session.armDismissal()
                        }
                    }
                    if UIDevice.current.userInterfaceIdiom == .phone {
                        icon(
                            landscape ? "切换到竖屏" : "切换到横屏",
                            landscape ? "rectangle.landscape.rotate" : "rectangle.portrait.rotate"
                        ) {
                            session.armDismissal()
                            rotation.toggle { session.flash("当前无法切换方向，请检查系统旋转锁定") }
                        }.accessibilityIdentifier("rotatePlayer")
                    }
                }.frame(maxWidth: .infinity, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .padding(.horizontal, wide ? 24 : 16).padding(.top, 6).padding(.bottom, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 33))
    }

    private func icon(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title3.weight(.medium)).frame(width: 44, height: 48).contentShape(
                Rectangle())
        }.accessibilityLabel(label)
    }
}

private struct PlaybackLevelHUD: View {
    let control: PlaybackSwipe.Level
    let value: CGFloat

    private var symbol: String {
        if control == .brightness { return "sun.max.fill" }
        return value == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill"
    }

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title2)
            Text(control == .brightness ? "亮度" : "播放器音量").font(.subheadline)
            Text("\(Int((value * 100).rounded()))%").font(.headline.monospacedDigit())
        }
        .padding(.vertical, 12).padding(.horizontal, 20)
        .background(.black.opacity(0.75), in: .rect(cornerRadius: 18))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
