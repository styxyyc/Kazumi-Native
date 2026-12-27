import KazumiCore
import SwiftUI

struct WatchRoomView: View {
    let session: PlaybackSession
    @State private var server = "syncplay.pl"
    @State private var port = "8996"
    @State private var room = "Kazumi-" + String(UUID().uuidString.prefix(8))
    @State private var nickname = "观众" + String(Int.random(in: 1000...9999))
    @State private var serverOptions = false
    @State private var restored = false
    @FocusState private var field: Field?
    private enum Field { case server, port, room, nickname }
    private var sync: WatchTogether { session.together }
    private var draft: SyncplayRoom? {
        guard port.utf8.allSatisfy({ (48...57).contains($0) }), let number = UInt16(port) else { return nil }
        return try? SyncplayRoom(host: server, port: number, name: room, nickname: nickname)
    }
    private var retry: Bool {
        if case .failed = sync.phase { return true }
        return false
    }

    var body: some View {
        Form {
            if !session.canSynchronize {
                Section {
                    ContentUnavailableView(
                        "当前无法同步", systemImage: "clock",
                        description: Text("请等待视频载入。直播或没有完整时长的影片无法一起看。"))
                }
            } else if sync.active, let joined = sync.room {
                status(joined)
            } else {
                configuration
            }
        }
        .navigationTitle("一起看")
        .inlineTitle()
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            guard !restored else { return }
            restored = true
            if let details = sync.room {
                room = details.name
                nickname = details.nickname
                server = details.host
                port = String(details.port)
            }
        }
    }

    @ViewBuilder private var configuration: some View {
        Section {
            HStack(alignment: .top, spacing: 15) {
                Image(systemName: "person.2.fill").font(.title3)
                    .frame(width: 46, height: 46).glassEffect(.regular, in: .circle).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("和朋友同步播放").font(.headline)
                    Text("各自打开同一集，填写相同的房间名和服务器。任何房间成员都能暂停、播放和拖动进度。")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.padding(.vertical, 5)
        }

        Section {
            HStack {
                Text("房间").fixedSize()
                TextField("约定的房间名", text: $room)
                    .multilineTextAlignment(.trailing).focused($field, equals: .room).submitLabel(.next)
                    .onSubmit { field = .nickname }
                    .accessibilityIdentifier("roomName")
                Button {
                    room = "Kazumi-" + String(UUID().uuidString.prefix(8))
                } label: {
                    Image(systemName: "dice").frame(width: 36, height: 40)
                }.buttonStyle(.borderless).accessibilityLabel("生成随机房间名")
                    .accessibilityIdentifier("newRoom")
            }
            HStack {
                Text("昵称").fixedSize()
                TextField("房间里显示的名字", text: $nickname)
                    .multilineTextAlignment(.trailing).focused($field, equals: .nickname).submitLabel(.done)
                    .onSubmit { field = nil }.accessibilityIdentifier("roomNickname")
            }
            DisclosureGroup(isExpanded: $serverOptions) {
                HStack {
                    Text("主机").fixedSize()
                    TextField("主机名或 IP 地址", text: $server)
                        .multilineTextAlignment(.trailing).inputKeyboard(.ascii)
                        .focused($field, equals: .server).submitLabel(.next)
                        .onSubmit { field = .port }.accessibilityIdentifier("roomServer")
                }
                HStack {
                    Text("端口").fixedSize()
                    TextField("1 至 65535", text: $port)
                        .multilineTextAlignment(.trailing).inputKeyboard(.port)
                        .focused($field, equals: .port).submitLabel(.done)
                        .onSubmit { field = nil }.accessibilityIdentifier("roomPort")
                }
                Button("恢复默认服务器") {
                    server = "syncplay.pl"; port = "8996"; field = nil
                }
                .accessibilityIdentifier("resetServer")
            } label: {
                LabeledContent("服务器", value: draft?.endpoint ?? server + " " + port)
            }
        } footer: {
            if draft == nil {
                Text("请检查主机名、端口、房间名和昵称。房间名最多 80 字，昵称最多 24 字。").foregroundStyle(.orange)
            }
        }
        .autocorrectionDisabled()
        .preserveCase()

        Section {
            if case .failed(let reason) = sync.phase {
                Label(reason, systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Label(
                "房间可能公开。服务器和其他成员可获知房间名、昵称、视频时长和播放进度。不会发送片名、文件或播放地址。",
                systemImage: "lock.shield"
            )
            .fixedSize(horizontal: false, vertical: true).font(.footnote).foregroundStyle(.secondary)
            Button {
                guard let draft else { return }
                field = nil
                sync.join(draft, in: session)
            } label: {
                Label(retry ? "重新加入" : "加入房间", systemImage: "person.2.fill")
                    .font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }.accessibilityIdentifier("joinRoom")
                .disabled(draft == nil)
        } footer: {
            Text("只连接支持 TLS 的免密码 Syncplay 服务器。同步时按 1 倍速播放，切集或进入后台会退出房间。")
        }
    }

    @ViewBuilder
    private func status(_ details: SyncplayRoom) -> some View {
        let connecting = sync.phase == .connecting
        Section {
            HStack(spacing: 12) {
                if connecting {
                    ProgressView()
                } else {
                    Image(systemName: "person.2.fill").symbolRenderingMode(.hierarchical).font(.title2)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(details.name).font(.headline).textSelection(.enabled)
                    Text(sync.status).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if let latency = sync.latencyMS {
                    Text("\(latency) 毫秒").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Label(details.endpoint, systemImage: "lock.fill").font(.subheadline).foregroundStyle(.secondary)
            if !connecting {
                ShareLink(item: "一起看 · Syncplay\n服务器 \(details.endpoint)\n房间 \(details.name)\n请在本机打开同一集后加入。") {
                    Label("分享房间信息", systemImage: "square.and.arrow.up")
                }
                Button(
                    session.engine.intendsPlayback ? "暂停播放" : "开始播放",
                    systemImage: session.engine.intendsPlayback ? "pause.fill" : "play.fill"
                ) {
                    session.toggle()
                }
            }
        } footer: {
            if let note = sync.lastAction { Text(note) }
        }
        if !connecting {
            Section("房间成员") {
                ForEach(sync.names, id: \.self) { user in
                    HStack {
                        Label(user, systemImage: "person")
                        if user == sync.nickname { Spacer(); Text("我").foregroundStyle(.secondary) }
                    }
                }
            }
        }
        Section {
            Button(connecting ? "取消连接" : "退出房间", role: .destructive) { sync.leave() }
                .accessibilityIdentifier("leaveRoom")
        } footer: {
            Text("同步期间固定 1 倍速，不会自动切集。可通过播放控制栏左下方的双人按钮返回这里。")
        }
    }
}
