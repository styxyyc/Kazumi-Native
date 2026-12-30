import KazumiCore
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import AVFoundation
import MediaPlayer
#endif

enum PlayerSheet: String, Identifiable {
    case settings, episodes, sources, comments, together, proxy
    var id: String { rawValue }
}

private extension SDRDisplayState {
    var pictureDescription: String {
        switch self {
        case .original: "原画"
        case .captions: "原画 · 内嵌字幕"
        case .external: "原画 · 画中画或外部播放"
        case .limited: "原画 · 功耗或温度限制"
        case .noScale: "原画 · 当前尺寸无需或不适合放大"
        #if os(macOS)
        case let .enhanced(source, surface):
            "双三次 · " + Self.pixels(source, surface)
        case let .anime4K(source, surface):
            "Anime4K · " + Self.pixels(source, surface)
        #else
        case let .enhanced(source, surface):
            "已增强 · 输入 \(Int(source.width))×\(Int(source.height)) 像素"
                + " · 渲染画布 \(Int(surface.width))×\(Int(surface.height)) 像素"
        #endif
        }
    }

    #if os(macOS)
    private static func pixels(_ source: CGSize, _ surface: CGSize) -> String {
        "输入 \(Int(source.width))×\(Int(source.height)) · 画布 \(Int(surface.width))×\(Int(surface.height)) 像素"
    }
    #endif
}

// Opening the options normally pauses playback and restores native video.
// Show the live result with the controls, without keeping a pre-pause snapshot.
struct OnlinePictureLabel: View {
    let session: PlaybackSession

    var body: some View {
        if session.enhanceOnlineVideo && session.engine.playing && !session.showingSheet {
            let picture = session.engine.resolution.onlineDisplay.pictureDescription
            Text(picture)
                .font(.caption.monospacedDigit())
                .lineLimit(2).minimumScaleFactor(0.8)
                .accessibilityLabel("当前画面")
                .accessibilityValue(picture)
        }
    }
}

#if os(iOS)
private struct PlaybackVolume: View {
    let player: AVPlayer
    @State private var level: Float

    init(player: AVPlayer) {
        self.player = player
        _level = State(initialValue: player.volume)
    }

    private var percentage: String {
        level == 0 ? "静音" : "\(max(1, Int((level * 100).rounded())))%"
    }

    var body: some View {
        DisclosureGroup {
            Slider(
                value: Binding(
                    get: { level },
                    set: { value in
                        player.volume = value
                        level = player.volume
                    }),
                in: 0...1
            ) {
                Text("播放器音量")
            }
            .accessibilityValue(percentage)
            .accessibilityIdentifier("playerVolumeSlider")
            VStack(alignment: .leading, spacing: 4) {
                Text("系统音量")
                SystemVolumeControl()
                    .frame(maxWidth: .infinity, minHeight: 44)
                Text("播放器音量是系统音量的相对值。播放器静音时，请先调高上方滑块。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } label: {
            LabeledContent("播放器音量", value: percentage)
                .monospacedDigit()
                .accessibilityIdentifier("playerVolume")
        }
        .onReceive(player.publisher(for: \.volume).receive(on: DispatchQueue.main)) { level = $0 }
    }
}

private struct SystemVolumeControl: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView { MPVolumeView(frame: .zero) }
    func updateUIView(_ view: MPVolumeView, context: Context) {}
}
#endif

struct PlaybackOptions: View {
    @Bindable var session: PlaybackSession
    let expand: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage("autoNext") private var autoNext = true
    @State private var sendSubtitle = false
    private var engine: AppleEngine { session.engine }

    private var currentPicture: String? {
        let size = engine.videoSize
        let dimensions = size.width > 0 ? "\(Int(size.width)) × \(Int(size.height))" : nil
        guard engine.hasNetworkStream && engine.resolution.enhanceOnline else { return dimensions }
        let display = engine.resolution.onlineDisplay
        #if os(macOS)
        switch display {
        case .enhanced, .anime4K:
            if engine.playing { return display.pictureDescription }
            return dimensions.map { "原画 · " + $0 } ?? "原画"
        default: break
        }
        #else
        if case .enhanced = display { return display.pictureDescription }
        #endif
        return [display.pictureDescription, dimensions].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("当前来源", value: session.track.provider).accessibilityIdentifier("currentSource")
                #if os(iOS)
                PlaybackVolume(player: engine.player)
                    .id(ObjectIdentifier(engine.player))
                #endif
                #if os(macOS)
                if app.ruleStore.automaticMatching && session.canAutoSelect {
                    @Bindable var rules = app.ruleStore
                    Toggle("卡顿时自动换线或换源", isOn: $rules.macAutoRecovery)
                        .accessibilityIdentifier("playerAutoRecovery")
                }
                #endif
                if let sample = session.sourcePerformance {
                    let seconds = sample.startup.formatted(.number.precision(.fractionLength(2)))
                    let rate = sample.throughput.map {
                        ($0 / 1_000_000).formatted(.number.precision(.fractionLength(1)))
                    }
                    Text("试播首帧 " + seconds + " 秒" + (rate.map { " · 下载 " + $0 + " Mbps" } ?? ""))
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("sourcePerformance")
                }
                #if os(iOS)
                if let name = session.standby.provider {
                    LabeledContent("备用源已就绪", value: name)
                        .accessibilityIdentifier("standbySource")
                }
                #endif
                if session.castURL != nil {
                    NavigationLink {
                        RendererSetup(session: session).onAppear { expand() }
                    } label: {
                        Label("DLNA 投屏", systemImage: "tv")
                    }.accessibilityIdentifier("openRenderer")
                }
                if !session.queue.isTest {
                    if session.queue.roads.count > 1 {
                        Picker(
                            "线路",
                            selection: Binding(
                                get: { session.currentRoad ?? 0 },
                                set: { i in
                                    session.switchRoad(i); dismiss()
                                })
                        ) {
                            ForEach(session.queue.roads.indices, id: \.self) { i in
                                Text(session.queue.roads[i].name).tag(i)
                            }
                        }.accessibilityIdentifier("switchRoad")
                    }
                    NavigationLink {
                        SourcePicker(request: session.request, playback: session) { fresh in
                            dismiss(); session.replace(fresh)
                        }
                    } label: {
                        Label("切换视频源", systemImage: "rectangle.stack")
                    }.accessibilityIdentifier("switchSource")
                    if session.queue.tracks.count > 1, session.queue.tracks.contains(where: { !$0.url.isFileURL }) {
                        NavigationLink {
                            DownloadSelection(queue: session.queue).onAppear { expand() }
                        } label: {
                            Label("选集下载", systemImage: "arrow.down.circle")
                        }
                        .accessibilityIdentifier("playerDownloads")
                    }
                    if session.allowsExport, let url = session.resolvedURL, !url.isFileURL,
                        app.library.entries[session.show.id]?.files[session.track.number] == nil
                    {
                        if let job = app.downloads.job(showID: session.show.id, number: session.track.number),
                            job.state != .failed
                        {
                            DownloadRow(job: job)
                        } else {
                            Button("下载本集", systemImage: "arrow.down.circle") {
                                do {
                                    try app.downloads.enqueue(session.track, show: session.show, resolved: url)
                                } catch { session.notice = readableError(error); dismiss() }
                            }.accessibilityIdentifier("downloadCurrent")
                        }
                    }
                }
                if session.queue.tracks.count > 1 {
                    NavigationLink {
                        EpisodeSwitcher(session: session) { dismiss() }
                    } label: {
                        Label("选集", systemImage: "list.bullet")
                    }
                    Toggle("自动播放下一集", isOn: $autoNext)
                        .disabled(session.together.active)
                }
                if !session.queue.isTest, engine.ready, engine.duration > 0, engine.duration < 1_000_000_000 {
                    NavigationLink {
                        TimingEditor(show: session.show, position: engine.position, duration: engine.duration)
                            .onAppear { expand() }
                    } label: {
                        Label("片头片尾", systemImage: "timer")
                    }
                    .disabled(session.together.active)
                    .accessibilityIdentifier("episodeTiming")
                }
            }
            Section {
                Picker(
                    "播放速度",
                    selection: Binding(
                        get: { Double(engine.speed) },
                        set: { value in
                            engine.speed = Float(value); session.updateSystem()
                        })
                ) {
                    ForEach(MediaPreferences.speeds, id: \.self) { value in Text(value.formatted() + "×").tag(value)
                    }
                }
                .disabled(session.together.active)
                Picker("画面比例", selection: $session.fill) {
                    Text("适应屏幕").tag(false)
                    Text("铺满屏幕").tag(true)
                }
                if engine.hasNetworkStream {
                    Picker(
                        "清晰度上限", selection: Binding(get: { engine.heightLimit }, set: { engine.heightLimit = $0 })
                    ) {
                        QualityOptions()
                    }
                }
                if let currentPicture {
                    LabeledContent("当前画面", value: currentPicture)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if engine.hasNetworkStream {
                    @Bindable var control = engine.resolution
                    Toggle(isOn: $control.enhanceOnline) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("低清画面增强")
                            Text("仅本次播放。可放大 720p 及以下的在线 SDR 视频，可能增加耗电。暂停时显示原画，播放时可在控制栏查看效果。")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }.padding(.vertical, 4)
                    }
                    .accessibilityIdentifier("onlineVideoEnhancement")
                    #if os(macOS)
                    if control.enhanceOnline {
                        Picker("增强算法", selection: $control.useAnime4K) {
                            Text("双三次").tag(false)
                            Text("Anime4K（实验性）").tag(true)
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("onlineVideoAlgorithm")
                    }
                    #endif
                } else if let plan = engine.resolution.plan {
                    ResolutionOption(plan: plan, control: engine.resolution)
                }
                NavigationLink {
                    OverlayOptions(session: session, close: { dismiss() }).onAppear { expand() }
                } label: {
                    Label(OverlayOptions.title(engine), systemImage: "captions.bubble")
                }
                .accessibilityIdentifier("overlaySettings")
                NavigationLink {
                    WatchRoomView(session: session).onAppear { expand() }
                } label: {
                    LabeledContent {
                        Text(session.together.status).foregroundStyle(.secondary)
                    } label: {
                        Label("一起看", systemImage: "person.2.fill")
                    }
                }.accessibilityIdentifier("watchTogether")
                Button("锁定控制", systemImage: "lock") {
                    session.locked = true; session.controls = false; dismiss()
                }.accessibilityIdentifier("lockControls")
            } footer: {
                if engine.hasNetworkStream { Text("系统根据网络状况和可用码率自动选择画质，分辨率设置为期望上限。") }
            }
            Section {
                Menu {
                    Button("关闭定时") { session.timer(minutes: nil) }
                    Button("本集结束时") {
                        session.timer(minutes: nil); session.endOfEpisodeSleep = true
                    }
                    ForEach([10, 15, 30, 45, 60, 90], id: \.self) { n in
                        Button("\(n) 分钟后") { session.timer(minutes: n) }
                    }
                } label: {
                    HStack {
                        Label("定时暂停", systemImage: "moon.zzz")
                        Spacer()
                        if let date = session.sleepTime {
                            Text(date, style: .time).foregroundStyle(.secondary)
                        } else {
                            Text(session.endOfEpisodeSleep ? "本集结束时" : "关闭").foregroundStyle(.secondary)
                        }
                    }
                }
                if session.allowsExport, session.resolvedURL?.isFileURL == false {
                    Button(
                        session.lastInfuseAttemptFailed ? "重试打开 Infuse" : "在 Infuse 中播放",
                        systemImage: "arrow.up.forward.app"
                    ) {
                        if session.overlays.remoteSubtitle != nil && session.overlays.externalSubtitle {
                            sendSubtitle = true
                        } else {
                            external(withSubtitle: false)
                        }
                    }
                    .confirmationDialog(
                        "同时将本集的字幕网址发送给 Infuse？", isPresented: $sendSubtitle, titleVisibility: .visible
                    ) {
                        Button("视频和字幕网址") { external(withSubtitle: true) }
                        Button("仅视频网址") { external(withSubtitle: false) }
                    } message: {
                        Text("网址可能包含临时访问凭据。仅将你信任的网址发送到外部播放器。")
                    }
                }
            } footer: {
                if session.allowsExport, session.resolvedURL?.isFileURL == false {
                    Text(
                        session.lastInfuseAttemptFailed
                            ? "上次未能打开 Infuse，请确认已经安装。" : "外部播放会把视频网址、标题和当前进度交给已安装的 Infuse。")
                }
            }
        }
        .navigationTitle("播放选项").inlineTitle()
    }

    private func external(withSubtitle: Bool) {
        dismiss()
        Task { @MainActor in
            await Task.yield()
            await session.external(includeSubtitle: withSubtitle)
        }
    }
}

struct QualityOptions: View {
    var body: some View {
        Text("自动").tag(0)
        ForEach([480, 720, 1080, 1440, 2160], id: \.self) { h in Text(String(h) + "p").tag(h) }
    }
}

struct ScriptCaptionPreferences: DynamicProperty {
    @AppStorage("scriptSecondaryStyle") var secondaryStyle = ""
    @AppStorage("scriptSecondSize") var secondSize = 16.0
    @AppStorage("scriptPrimaryInk") var primary: ScriptCaptionRenderer.Ink = .white
    @AppStorage("scriptSecondaryInk") var secondary: ScriptCaptionRenderer.Ink = .gold
    @AppStorage("scriptStroke") var stroke = true
    @AppStorage("scriptShadow") var shadow = true

    func renderer(size: Double, background: Bool) -> ScriptCaptionRenderer {
        .init(
            size: size, secondSize: secondSize, primary: primary, secondary: secondary,
            stroke: stroke, shadow: shadow, background: background)
    }
}

private struct ScriptCaptionOptions: View {
    let choices: [String]
    private var script = ScriptCaptionPreferences()

    private var selectedStyle: Binding<String> {
        Binding(
            get: { choices.contains { $0.lowercased() == script.secondaryStyle } ? script.secondaryStyle : "" },
            set: { script.secondaryStyle = $0 })
    }

    var body: some View {
        DisclosureGroup("ASS / SSA 样式") {
            if choices.count > 1 {
                Picker("次行对应样式", selection: selectedStyle) {
                    Text("只按换行").tag("")
                    ForEach(choices, id: \.self) { name in
                        Text(verbatim: name).tag(name.lowercased())
                    }
                }
                Text("双语分成两条对白时，可指定其中一种字幕样式使用次行字号和颜色。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ink("首行颜色", selection: script.$primary)
            Stepper("次行字号 \(Int(script.secondSize))", value: script.$secondSize, in: 12...36)
            ink("次行颜色", selection: script.$secondary)
            Toggle("文字描边", isOn: script.$stroke)
            Toggle("文字阴影", isOn: script.$shadow)
            Text("显式换行后的对白使用次行样式。自动折行保留原来的样式。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func ink(_ label: String, selection: Binding<ScriptCaptionRenderer.Ink>) -> some View {
        Picker(label, selection: selection) {
            ForEach(ScriptCaptionRenderer.Ink.allCases, id: \.self) { value in
                Text(value.rawValue).tag(value)
            }
        }
    }
}

struct OverlayOptions: View {
    static func title(_ engine: AppleEngine) -> String {
        engine.showsAudioTracks ? "音轨、字幕与弹幕" : "字幕与弹幕"
    }

    let session: PlaybackSession
    var expand: () -> Void = {}
    let close: () -> Void
    @Environment(AppModel.self) private var app
    @State private var dialogue: SubtitleSelection?
    @State private var searchComments = false
    @State private var importing = false
    @State private var kind: OverlayKind = .subtitle
    @State private var online: OverlayKind?
    @State private var confirmRemoval: OverlayKind?
    @State private var encoding: SubtitleEncoding = .automatic
    @State private var message: String?
    @State private var transfer: Task<Void, Never>?
    @AppStorage("showBullets") private var showBullets = true
    @AppStorage("rememberText") private var remember = true
    @AppStorage("subtitleSize") private var subtitleSize = 19.0
    @AppStorage("subtitleOutline") private var subtitleOutline = true

    private var engine: AppleEngine { session.engine }
    private var tracks: EpisodeText { session.overlays }

    var body: some View {
        @Bindable var captions = tracks
        Form {
            if engine.showsAudioTracks {
                Section("音轨") {
                    trackChoices(audio: true)
                }
            }
            if !engine.subtitles.isEmpty {
                Section("内嵌字幕") {
                    trackChoices(audio: false)
                }
            } else if engine.hasNoOfflineSubtitles {
                LabeledContent("内嵌字幕", value: engine.canDisableSubtitles ? "关闭 · 本机无可用字幕" : "本机无可用字幕")
            }
            Section {
                if let track = tracks.subtitle {
                    Toggle("外挂字幕 · \(track.cues.count) 条", isOn: $captions.externalSubtitle)
                        .accessibilityIdentifier("externalSubtitleSwitch")
                    Button("查找台词", systemImage: "text.magnifyingglass") {
                        dialogue = SubtitleSelection(session: session, track: track)
                        expand()
                    }
                    .disabled(!SubtitleSelection.canSeek(session))
                    .accessibilityIdentifier("findDialogue")
                    Stepper(
                        "时间偏移 \(tracks.subtitleOffset.formatted()) 秒", value: $captions.subtitleOffset,
                        in: -60...60, step: 0.5
                    )
                    .accessibilityIdentifier("subtitleDelay")
                    let sizeLabel = track.format == .script ? "首行字号" : "字幕字号"
                    Stepper("\(sizeLabel) \(Int(subtitleSize))", value: $subtitleSize, in: 12...36)
                    Toggle("字幕底色", isOn: $subtitleOutline)
                    if track.format == .script { ScriptCaptionOptions(choices: track.dialogueStyles) }
                }
                actions(.subtitle, exists: tracks.subtitle != nil)
                Picker("导入编码", selection: $encoding) {
                    ForEach(SubtitleEncoding.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                }
            } header: {
                Text(engine.subtitles.isEmpty ? "字幕" : "外挂字幕")
            } footer: {
                Text("支持 SRT、WebVTT 和 ASS / SSA 静态对白。自动识别 UTF-8、带标记的 UTF-16 和 GB18030。遇到乱码可选择编码后重新导入。正偏移会延迟显示。")
            }
            Section {
                if let bullets = tracks.bullets {
                    Toggle("显示弹幕 · \(bullets.comments.count) 条", isOn: $showBullets)
                        .accessibilityIdentifier("visibleComments")
                    Stepper(
                        "时间偏移 \(tracks.bulletOffset.formatted()) 秒", value: $captions.bulletOffset, in: -120...120,
                        step: 0.5)
                }
                actions(.comments, exists: tracks.bullets != nil)
                if app.services.comments == nil {
                    NavigationLink {
                        DanmakuSettings()
                    } label: {
                        Label("设置在线弹幕", systemImage: "text.bubble")
                    }.accessibilityIdentifier("enableComments")
                }
            } header: {
                Text("弹幕")
            } footer: {
                if session.queue.isTest {
                    Text("测试片只在本次播放使用导入的文件。")
                } else if remember {
                    Text("按集保留字幕与弹幕的本机副本。在“设置 → 播放”中可以关闭或清除。")
                } else {
                    Text("本次导入仅用于当前播放。可在“设置 → 播放”中开启保留。")
                }
            }
            BulletPreferences()
        }
        .navigationTitle(Self.title(engine)).inlineTitle()
        .navigationDestination(item: $dialogue) { selection in
            SubtitleSearch(session: session, selection: selection, close: close)
        }
        .toolbar {
            if app.services.comments != nil {
                ToolbarItem(placement: .appAction) {
                    Button("搜索弹幕") { searchComments = true }
                        .disabled(tracks.loading)
                        .accessibilityLabel("搜索弹弹play 弹幕")
                        .accessibilityIdentifier("searchComments")
                }
            }
        }
        .navigationDestination(isPresented: $searchComments) {
            if let client = app.services.comments {
                DanmakuSearch(session: session, client: client) {
                    showBullets = true
                    searchComments = false
                }
            }
        }
        .disabled(tracks.loading)
        .overlay {
            if tracks.loading {
                VStack(spacing: 14) {
                    ProgressView("读取中")
                    if transfer != nil { Button("取消") { transfer?.cancel() } }
                }.padding(20).glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
        }
        .onDisappear { transfer?.cancel() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .text, .xml, .json]) { result in
            do { start(try result.get(), kind: kind) } catch { message = readableError(error) }
        }
        .sheet(item: $online) { choice in
            TrackLink(kind: choice, remember: remember && !session.queue.isTest) { url in
                online = nil
                start(url, kind: choice)
            }
        }
        .statusMessage($message)
    }

    @ViewBuilder private func trackChoices(audio: Bool) -> some View {
        let names = audio ? engine.audio : engine.subtitles
        let selected = audio ? engine.audioIndex : engine.subtitleIndex
        let allowsOff = !audio && engine.canDisableSubtitles
        let identifier = audio ? "audioTrack" : "subtitleTrack"
        let choice = Binding<Int>(
            get: { selected ?? -1 },
            set: { value in
                if !audio && value != -1 { tracks.externalSubtitle = false }
                engine.select(value < 0 ? nil : value, subtitles: !audio)
            })
        if names.count <= 3 {
            let indexes = (allowsOff ? [-1] : []) + Array(names.indices)
            ForEach(indexes, id: \.self) { i in
                let on = i == choice.wrappedValue
                Button {
                    choice.wrappedValue = i
                } label: {
                    HStack(spacing: 12) {
                        Text(i < 0 ? "关闭" : names[i]).foregroundStyle(.primary)
                        Spacer()
                        if on { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
                    }.frame(minHeight: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("\(identifier)-\(i)")
            }
        } else {
            Picker("选择语言", selection: choice) {
                if allowsOff { Text("关闭").tag(-1) }
                ForEach(names.indices, id: \.self) { i in Text(names[i]).tag(i) }
            }
            #if os(iOS)
            .pickerStyle(.navigationLink)
            #else
            .pickerStyle(.menu)
            #endif
            .accessibilityIdentifier(identifier)
        }
    }

    private func actions(_ value: OverlayKind, exists: Bool) -> some View {
        HStack(spacing: 12) {
            Menu {
                Button(PlatformText.chooseFile, systemImage: "folder") {
                    kind = value; importing = true
                }
                Button("从网址读取", systemImage: "link") { online = value }
                    .accessibilityIdentifier("remote-\(value.id)")
            } label: {
                Label(
                    (exists ? "替换" : "导入") + value.label,
                    systemImage: exists ? "arrow.triangle.2.circlepath" : "plus.circle"
                )
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }.accessibilityIdentifier("import-\(value.id)")
            if exists {
                Button(role: .destructive) {
                    confirmRemoval = value
                } label: {
                    Image(systemName: "trash").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("移除" + value.label)
                .buttonStyle(.borderless)
                .confirmationDialog(
                    "移除本集的\(value.label)？",
                    isPresented: Binding(
                        get: { confirmRemoval == value }, set: { if !$0 { confirmRemoval = nil } }),
                    titleVisibility: .visible
                ) {
                    Button("移除副本", role: .destructive) {
                        Task {
                            do { try await tracks.remove(value) } catch { message = readableError(error) }
                        }
                    }
                } message: {
                    Text("原始文件和视频会保留。")
                }
            }
        }
    }

    private func start(_ url: URL, kind: OverlayKind) {
        let charset = encoding
        transfer?.cancel()
        transfer = Task {
            defer { transfer = nil }
            do {
                try await tracks.importTrack(url, kind: kind, encoding: charset, remember: remember)
                if kind == .comments { showBullets = true }
            } catch {
                if !Task.isCancelled { message = readableError(error) }
            }
        }
    }
}

private struct TrackLink: View {
    let kind: OverlayKind
    let remember: Bool
    var submit: (URL) -> Void
    @State private var value = ""
    @State private var error: String?
    @FocusState private var editing: Bool
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("https://…", text: $value, axis: .vertical)
                            .inputKeyboard(.url).preserveCase().autocorrectionDisabled()
                            .focused($editing)
                            .onChange(of: value) { error = nil }
                            .lineLimit(1...4).accessibilityIdentifier("trackURL")
                        PasteButton(payloadType: String.self) { values in value = values.first?.trimmed ?? "" }
                            .labelStyle(.iconOnly).controlSize(.small)
                    }
                    if let error {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                                .accessibilityHidden(true)
                            Text(error).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("trackURLError")
                        }.font(.subheadline)
                    }
                    Button("读取\(kind.label)") {
                        editing = false
                        do { submit(try WebAddress.checked(value)) } catch { self.error = readableError(error) }
                    }.disabled(value.trimmed.isEmpty).accessibilityIdentifier("readTrackURL")
                } footer: {
                    Text("使用允许访问的 HTTPS 直链，最大 \(kind.limit >> 20) MB。不会将网址写入媒体库。")
                    Text(remember ? "读取成功后只保留本机副本，替换本集已导入的同类文件。" : "本次读取仅在当前播放时生效。")
                }
            }
            .navigationTitle("\(kind.label)网址").inlineTitle()
            .toolbar { CloseButton() }
        }.presentationDetents([.medium, .large])
    }
}

struct BulletPreferences: View {
    @AppStorage("bulletSize") private var size = 18.0
    @AppStorage("bulletAlpha") private var opacity = 0.85
    @AppStorage("bulletLife") private var lifetime = 7.0
    @AppStorage("bulletRows") private var maxRows = 7
    @AppStorage("hideFixed") private var hideFixed = false
    @AppStorage("showBulletDistribution") private var showDistribution = false
    @AppStorage("blockedWords") private var blocked = ""
    var body: some View {
        Section("弹幕样式") {
            Stepper("字号 \(Int(size))", value: $size, in: 12...34)
            Stepper("最多 \(maxRows) 行", value: $maxRows, in: 1...18)
            Stepper("横穿时间 \(Int(lifetime)) 秒", value: $lifetime, in: 4...14)
            LabeledContent("不透明度") {
                Slider(value: $opacity, in: 0.15...1, step: 0.05).frame(maxWidth: 180)
                Text(opacity, format: .percent.precision(.fractionLength(0))).font(.caption.monospacedDigit())
            }
            Toggle("隐藏固定弹幕", isOn: $hideFixed)
            Toggle("进度条显示弹幕分布", isOn: $showDistribution)
                .accessibilityIdentifier("showBulletDistribution")
        }
        Section {
            TextField("用逗号分隔多个关键词", text: $blocked, axis: .vertical)
                .autocorrectionDisabled().lineLimit(2...5)
        } header: {
            Text("屏蔽词")
        } footer: {
            Text("支持 Bilibili XML 和弹弹 JSON。关键词按文本匹配，最多使用 80 个。")
        }
    }
}
private struct ResolutionOption: View {
    let plan: ResolutionPlan
    let control: ResolutionControl
    private var dimensions: String {
        "\(plan.width) × \(plan.height) → \(Int(plan.outputSize.width)) × \(Int(plan.outputSize.height))"
    }
    private var hint: String {
        if let issue = control.unavailable { return issue }
        switch control.state {
        case .off: return "通过 Apple 视频处理器增强本机画面。仅在本次播放中生效，可能增加耗电。"
        case .preparing: return "正在准备，播放时自动应用"
        case .active: return "正在使用超分辨率"
        }
    }
    var body: some View {
        Toggle(isOn: Binding(get: { control.enabled }, set: control.setEnabled)) {
            VStack(alignment: .leading, spacing: 5) {
                Text(plan.factor.formatted() + "× 超分辨率")
                Text(dimensions).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(hint).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(.vertical, 4)
        }
        .disabled(control.unavailable != nil)
        .accessibilityIdentifier("resolutionEnhancement")
    }
}
