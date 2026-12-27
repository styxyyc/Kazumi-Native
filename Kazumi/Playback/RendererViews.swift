import KazumiCore
import SwiftUI

struct RendererSetup: View {
    let session: PlaybackSession
    @AppStorage("savedRendererAddress") private var saved = ""
    @State private var address = ""
    @State private var confirmedSource: URL?
    @State private var prompt = false
    @State private var initialized = false
    @FocusState private var focused: Bool

    private var receiver: RendererSession { session.renderer }
    private var parsed: RendererAddress? {
        #if DEBUG && targetEnvironment(simulator)
        if session.testingRenderer, address == RendererAddress.testDevice.url.absoluteString {
            return .testDevice
        }
        #endif
        return try? RendererAddress(address)
    }

    var body: some View {
        Form {
            Section {
                TextField("输入局域网设备的描述网址", text: $address, axis: .vertical)
                    .lineLimit(1...4)
                    .inputKeyboard(.url).preserveCase()
                    .autocorrectionDisabled()
                    .textContentType(.URL)
                    .focused($focused)
                    .disabled(receiver.preparing)
                    .accessibilityLabel("设备描述网址").accessibilityIdentifier("rendererAddress")
                if receiver.stage == .checking {
                    HStack {
                        ProgressView("正在确认设备")
                        Spacer()
                        Button("取消") { receiver.discardSetup() }
                    }
                } else if receiver.device == nil {
                    Button("检查设备", systemImage: "tv") {
                        focused = false
                        if let parsed { receiver.inspect(parsed) }
                    }
                    .disabled(parsed == nil)
                    .accessibilityIdentifier("inspectRenderer")
                }
            } header: {
                Text("DLNA 设备描述网址")
            } footer: {
                if !address.isEmpty && parsed == nil {
                    Text("请使用局域网 IP 地址，去掉账号、密码和查询参数。")
                } else {
                    Text("与电视接入同一网络，填入投屏服务提供的设备描述网址。点检查设备后才会连接。")
                }
            }
            if let issue = receiver.issue {
                Section { Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
            }
            if let tv = receiver.device {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tv.name).font(.headline)
                            Text(tv.address.host).foregroundStyle(.secondary).font(.subheadline)
                        }
                    } icon: {
                        Image(systemName: "tv.and.mediabox")
                    }
                    if receiver.stage == .loading {
                        ProgressView("正在将视频交给电视")
                    } else {
                        Button("开始投屏", systemImage: "play.tv.fill") {
                            confirmedSource = session.castURL
                            prompt = confirmedSource != nil
                        }
                        .disabled(session.castURL == nil)
                        .accessibilityIdentifier("startRenderer")
                        if tv.address.url.absoluteString != saved {
                            Button("在本机记住设备地址", systemImage: "bookmark") {
                                saved = tv.address.url.absoluteString
                            }.accessibilityIdentifier("saveRenderer")
                        }
                    }
                } footer: {
                    Text("电视直接读取视频。需要专用请求头的来源可能无法播放，外挂字幕、弹幕和本机倍速不会随视频传送。")
                    if session.sleepTime != nil || session.endOfEpisodeSleep {
                        Text("投屏开始后将取消本机定时暂停。")
                    }
                }
            }
            if !saved.isEmpty && !receiver.preparing {
                Section {
                    Button("忘记已存地址", systemImage: "bookmark.slash", role: .destructive) {
                        if address == saved { address = "" }
                        saved = ""
                    }.accessibilityIdentifier("forgetRenderer")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("DLNA 投屏").inlineTitle()
        .interactiveDismissDisabled(receiver.stage == .loading)
        .navigationBarBackButtonHidden(receiver.stage == .loading)
        .alert("在“\(receiver.device?.name ?? "电视")”播放？", isPresented: $prompt) {
            Button("确认投屏") {
                if let confirmedSource { receiver.handoff(confirmedSource, from: session) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            let transport = receiver.device?.address.url.scheme?.lowercased() == "http" ? "局域网传输未加密。" : ""
            let source = confirmedSource?.host() ?? ""
            Text(
                "将向 \(receiver.device?.address.host ?? "") 发送 \(source) 的完整视频网址，可能包含临时凭据，并替换电视当前内容。\(transport)请确认设备可信。"
            )
        }
        .onChange(of: address) { _, _ in
            if !receiver.active && receiver.stage != .loading { receiver.discardSetup() }
        }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            address = saved
            #if DEBUG && targetEnvironment(simulator)
            if session.testingRenderer { address = RendererAddress.testDevice.url.absoluteString }
            #endif
        }
        .onDisappear { receiver.discardSetup() }
    }
}

struct ReceiverControls: View {
    let session: PlaybackSession
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @State private var detach = false
    @State private var preview: Double?
    @State private var refreshing = false
    @AppStorage("skipSeconds") private var skip = 10
    private var receiver: RendererSession { session.renderer }
    private var elapsed: Double { preview ?? receiver.position }
    private var step: Int { [5, 10, 15, 30].contains(skip) ? skip : 10 }

    private var state: String {
        if receiver.unavailable { return "连接中断" }
        switch receiver.state {
        case .playing: return "正在电视上播放"
        case .paused: return "电视已暂停"
        case .changing: return "电视正在加载"
        case .stopped: return "电视已停止"
        case .empty: return "电视未载入视频"
        case .unknown: return "等待电视回应"
        }
    }

    var body: some View {
        GeometryReader { geo in
            let split = geo.size.width > 710 && geo.size.width > geo.size.height && !size.isAccessibilitySize
            ZStack {
                LinearGradient(
                    colors: [.indigo.opacity(0.42), .black], startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
                if let poster = session.show.thumbnail {
                    Artwork(url: poster)
                        .scaleEffect(1.12)
                        .blur(radius: 44, opaque: true)
                        .overlay(.black.opacity(0.68))
                        .ignoresSafeArea()
                }
                ScrollView {
                    Group {
                        if split {
                            HStack(spacing: 38) {
                                VStack(spacing: 24) {
                                    destination
                                    issue
                                    returnOptions
                                }
                                .frame(width: min(360, geo.size.width * 0.39))
                                remoteCard
                            }
                        } else {
                            VStack(spacing: 28) {
                                destination
                                remoteCard
                                issue
                                returnOptions
                            }
                        }
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24).padding(.vertical, split ? 12 : 30)
                    .frame(maxWidth: split ? 970 : 610)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .alert("仅断开控制？", isPresented: $detach) {
            Button("断开控制", role: .destructive) { receiver.detach() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("电视可能继续播放。本机将停在最近确认的位置。")
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while receiver.active && !Task.isCancelled {
                await receiver.refresh()
                do { try await Task.sleep(for: .seconds(receiver.unavailable ? 8 : 2)) } catch { return }
            }
        }
    }

    private var destination: some View {
        VStack(spacing: 12) {
            Image(systemName: "play.tv")
                .font(.system(size: 54, weight: .light)).accessibilityHidden(true)
            Label(receiver.device?.name ?? "DLNA 投屏", systemImage: "dot.radiowaves.left.and.right")
                .font(.headline).accessibilityIdentifier("receiverName")
            Text(state).font(.subheadline).foregroundStyle(.secondary)
                .accessibilityIdentifier("receiverState")
        }
    }

    private var remoteCard: some View {
        VStack(spacing: 13) {
            VStack(spacing: 5) {
                Text(session.show.title).font(.title2.bold()).lineLimit(2)
                Text(session.chapter).foregroundStyle(.secondary).lineLimit(2)
            }
            timeline
            playback
        }
        .padding(22)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
    }

    @ViewBuilder private var issue: some View {
        if let issue = receiver.issue {
            Label(issue, systemImage: "exclamationmark.circle").font(.callout)
                .foregroundStyle(.orange)
        }
        if receiver.unavailable {
            Button("重新检查", systemImage: "arrow.clockwise") {
                refreshing = true
                Task {
                    await receiver.refresh(); refreshing = false
                }
            }.disabled(refreshing || receiver.busy)
        }
    }

    private var timeline: some View {
        VStack(spacing: 0) {
            if receiver.duration > 1 {
                Slider(
                    value: Binding(get: { min(elapsed, receiver.duration) }, set: { preview = $0 }),
                    in: 0...max(receiver.duration, 1)
                ) { editing in
                    if !editing, let value = preview { receiver.seek(to: value); preview = nil }
                }
                .accessibilityIdentifier("rendererTime")
                .accessibilityLabel("电视播放进度")
                .accessibilityValue(MediaTime.string(elapsed))
                .disabled(receiver.busy || receiver.unavailable)
            }
            HStack {
                Text(MediaTime.string(elapsed)).accessibilityIdentifier("rendererElapsed")
                Spacer()
                if receiver.duration > 1 {
                    Text("−" + MediaTime.string(max(0, receiver.duration - elapsed)))
                }
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var playback: some View {
        HStack(spacing: 26) {
            Button {
                session.jump(-Double(step))
            } label: {
                Image(systemName: "gobackward.\(step)").frame(width: 48, height: 48)
            }.accessibilityLabel("后退 \(step) 秒").disabled(receiver.duration <= 1)
            Button {
                session.toggle()
            } label: {
                Image(systemName: receiver.playing ? "pause.fill" : "play.fill")
                    .font(.title.bold()).frame(width: 62, height: 62)
            }
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(receiver.playing ? "暂停电视" : "播放电视")
            .accessibilityIdentifier("playPauseTV")
            Button {
                session.jump(Double(step))
            } label: {
                Image(systemName: "goforward.\(step)").frame(width: 48, height: 48)
            }.accessibilityLabel("快进 \(step) 秒").disabled(receiver.duration <= 1)
        }
        .font(.title2)
        .buttonStyle(.plain)
        .disabled(receiver.busy || receiver.unavailable)
    }

    private var returnOptions: some View {
        VStack(spacing: 14) {
            Button("停止投屏并在本机续播", systemImage: "play.rectangle") {
                receiver.stop(resumeHere: true)
            }
            .controlSize(.large).buttonStyle(.glassProminent).tint(.indigo)
            .accessibilityIdentifier("stopHere")
            .disabled(receiver.busy || receiver.unavailable)
            let row =
                size.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 20))
            row {
                Button {
                    receiver.stop(resumeHere: false)
                } label: {
                    Text("停止投屏").frame(minHeight: 32)
                }
                .accessibilityIdentifier("stopRenderer")
                .disabled(receiver.busy || receiver.unavailable)
                Button {
                    detach = true
                } label: {
                    Text("仅断开控制").frame(minHeight: 32)
                }.accessibilityIdentifier("detachRenderer")
            }.font(.callout).buttonStyle(.bordered)
        }
    }
}
