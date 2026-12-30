import KazumiCore
import SwiftUI

struct WebDAVSettings: View {
    @Environment(AppModel.self) private var app
    @State private var directory = ""
    @State private var username = ""
    @State private var password = ""
    @State private var problem: String?
    @State private var disconnect = false
    @State private var history: OfficialHistoryReview.File?
    @Environment(\.redactionReasons) private var redaction

    var body: some View {
        WebDAVComparison(connect: connect, content: settings)
            .onDisappear { password = "" }
            .sheet(item: $history) { file in
                if file.isCurrent(in: app) {
                    OfficialHistoryReview(file: file).privacySensitive()
                }
            }
            .onChange(of: app.services.davConnectionID) { _, _ in history = nil }
    }

    private func settings(compare: @escaping @MainActor () -> Void) -> some View {
        Form {
            if let folder = app.services.davFolder {
                Section {
                    LabeledContent("服务器", value: folder.host() ?? "")
                    Text(folder.path(percentEncoded: false)).font(.footnote).foregroundStyle(.secondary)
                    Button("读取并对照媒体库", systemImage: "arrow.triangle.2.circlepath", action: compare)
                } footer: {
                    Text("每次同步都由你发起。上传前会再次确认。")
                }
                if let connection = app.services.davConnectionID, !app.services.restoring {
                    Section {
                        Button("读取官方 Kazumi 观看快照", systemImage: "clock.arrow.circlepath") {
                            guard !redaction.contains(.privacy), connection == app.services.davConnectionID else { return }
                            history = .webDAV(connection)
                        }
                        .accessibilityIdentifier("readOfficialHistory")
                    } footer: {
                        Text("仅当官方 Kazumi 使用同一目录时可用。只读取当前目录下的 kazumiSync/history/snapshot.json，不含快照生成后的变更。核对集号后可逐条保存到本机，不会写回官方目录。")
                    }
                }
                Section {
                    Button("断开并移除本机凭据", role: .destructive) { disconnect = true }
                } footer: {
                    Text("断开不会删除本机媒体或服务器文件。")
                }
            } else {
                Section {
                    TextField("https://服务器/已有文件夹/", text: $directory)
                        .inputKeyboard(.url).preserveCase().autocorrectionDisabled()
                        .accessibilityIdentifier("davDirectory")
                    TextField("用户名", text: $username).preserveCase().autocorrectionDisabled()
                    SecureField("应用专用密码", text: $password)
                    Button("连接并预览", action: compare)
                        .disabled(directory.trimmed.isEmpty || username.trimmed.isEmpty || password.isEmpty)
                        .accessibilityIdentifier("davConnect")
                } footer: {
                    Text("使用支持 HTTPS 和 Basic 验证的 WebDAV 目录。首次连接只读取指定文件，凭据保存在本机钥匙串。文件不存在时需确认后才会创建。")
                }
            }
            Section("同步范围") {
                Label("番剧追番、喜爱、片单名、片头片尾设置和观看记录", systemImage: "checkmark.circle").foregroundStyle(.primary)
                Label("不上传个人视频条目、文件、播放地址、账号、规则或搜索记录", systemImage: "minus.circle").foregroundStyle(.secondary)
                Text("两台设备填同一个文件夹。内容以 JSON 保存在你指定的服务器，请使用可信的私人目录。").font(.footnote)
                LabeledContent("文件", value: WebDAVLogin.filename).font(.footnote)
            }.font(.subheadline)
        }
        .navigationTitle("WebDAV 同步")
        .confirmationDialog("移除连接和本机凭据？", isPresented: $disconnect, titleVisibility: .visible) {
            Button("断开连接", role: .destructive) {
                Task {
                    do { try await app.services.removeDAV() } catch { problem = readableError(error) }
                }
            }
        }
        .statusMessage($problem)
    }

    private func connect() async throws -> WebDAVSnapshot {
        let login = try WebDAVLogin(directory: directory, username: username, password: password)
        let snapshot = try await app.services.connectDAV(login)
        password = ""
        username = ""
        directory = ""
        return snapshot
    }
}

struct HistoryComparison: ViewModifier {
    var enabled = true
    @Environment(AppModel.self) private var app
    @Environment(\.redactionReasons) private var redaction

    func body(content: Content) -> some View {
        if enabled, app.canSyncLibrary, !app.services.restoring, !redaction.contains(.privacy),
            app.services.davFolder != nil, app.services.webDAV != nil
        {
            WebDAVComparison { compare in
                content.toolbar {
                    ToolbarItem(placement: .appAction) {
                        Button("读取并对照", action: compare)
                            .help("读取并对照 WebDAV 媒体库")
                            .accessibilityLabel("读取并对照 WebDAV 媒体库")
                            .accessibilityIdentifier("historyWebDAV")
                    }
                }
            }
        } else {
            content
        }
    }
}

/// Only Settings can establish a connection. Both entry points present the same review.
private struct WebDAVComparison<Content: View>: View {
    private struct Preview: Identifiable {
        let plan: LibraryComparison
        let snapshot: WebDAVSnapshot
        var id: UUID { plan.id }
    }

    var connect: (@MainActor () async throws -> WebDAVSnapshot)? = nil
    let content: @MainActor (@escaping @MainActor () -> Void) -> Content
    @Environment(AppModel.self) private var app
    @Environment(\.redactionReasons) private var redaction
    @State private var pending: Task<Void, Never>?
    @State private var preview: Preview?
    @State private var problem: String?

    var body: some View {
        content(compare)
            .disabled(pending != nil)
            .overlay {
                if let pending {
                    VStack(spacing: 12) {
                        ProgressView("正在读取 WebDAV")
                        Button("取消读取", role: .cancel) { pending.cancel() }
                    }.padding(24).glassEffect(.regular, in: .rect(cornerRadius: 24))
                }
            }
            .onDisappear { pending?.cancel() }
            .onChange(of: app.services.davFolder) { old, _ in
                if old != nil {
                    pending?.cancel()
                    preview = nil
                }
            }
            .sheet(item: $preview) { info in
                LibraryReview(plan: info.plan, snapshot: info.snapshot).privacySensitive()
            }
            .statusMessage($problem)
    }

    private func compare() {
        guard pending == nil, !redaction.contains(.privacy) else { return }
        pending = Task {
            defer { pending = nil }
            do {
                let snapshot: WebDAVSnapshot
                if let service = app.services.webDAV {
                    snapshot = try await service.read()
                } else if let connect {
                    snapshot = try await connect()
                } else {
                    return
                }
                try Task.checkCancellation()
                let plan = try LibraryComparison(local: app.library, incoming: snapshot.library, catalogOnly: true)
                preview = Preview(plan: plan, snapshot: snapshot)
            } catch { if !Task.isCancelled { problem = readableError(error) } }
        }
    }
}

struct LibraryReview: View {
    let plan: LibraryComparison
    let snapshot: WebDAVSnapshot?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<Int>()
    @State private var confirming = false
    @State private var saving = false
    @State private var issue: String?
    @State private var result: String?

    private var other: String { snapshot == nil ? "备份" : "服务器" }

    var body: some View {
        NavigationStack {
            Group {
                if let result {
                    ContentUnavailableView(
                        result, systemImage: "checkmark.circle", description: Text("观看位置、追番和片单已保存。"))
                } else {
                    Form {
                        counts
                        recentProgress
                        conflicts
                        Section {
                            if let snapshot, snapshot.canWrite {
                                Button(snapshot.exists ? "合并本机并更新 WebDAV" : "在 WebDAV 创建媒体库") { confirming = true }
                                    .disabled(!snapshot.exists && plan.localOnly == 0 && app.library.groups.isEmpty)
                            }
                            if snapshot?.exists ?? true {
                                Button("仅合并到本机") { Task { await merge(publish: false) } }
                                    .disabled(plan.incoming.entries.isEmpty && plan.incoming.groups.isEmpty)
                            }
                        } footer: {
                            if let snapshot, !snapshot.canWrite {
                                Text("服务器未提供可靠的文件版本，只能合并到本机。")
                            } else {
                                Text("合并保留两端独有的记录和片单。删除不会传递到另一端，之前移除的记录可能重新出现。")
                            }
                        }
                    }
                }
            }
            .disabled(saving)
            .overlay {
                if saving { ProgressView("正在合并").padding(26).glassEffect(.regular, in: .rect(cornerRadius: 24)) }
            }
            .navigationTitle("对照媒体库").inlineTitle()
            .toolbar { if !saving { CloseButton() } }
            .interactiveDismissDisabled(saving)
            .confirmationDialog(
                "将合并后的媒体库写入 \(app.services.davFolder?.host() ?? "WebDAV")？",
                isPresented: $confirming, titleVisibility: .visible
            ) {
                Button("确认写入并合并") { Task { await merge(publish: true) } }
            } message: {
                Text("将写入 \(WebDAVLogin.filename)，包括片单名和番剧观看记录，不上传本地视频、个人标题和播放网址。")
            }
            .statusMessage($issue)
        }
        #if os(macOS)
        .macSheet()
        #endif
    }

    private var counts: some View {
        Section {
            if let snapshot, !snapshot.exists {
                Label("目录中未找到媒体库文件", systemImage: "doc.badge.plus")
            }
            LabeledContent("仅本机有的作品", value: "\(plan.localOnly) 部")
            LabeledContent("仅\(other)有的作品", value: "\(plan.incomingOnly) 部")
            LabeledContent("采用本机进度", value: "\(plan.localProgress) 集")
            LabeledContent("采用\(other)进度", value: "\(plan.remoteProgress) 集")
        } footer: {
            Text("按集保留记录时间较新的观看位置，包括主动回看和标为看过。合并不改变本机已保存的播放来源。")
        }
    }

    @ViewBuilder private var recentProgress: some View {
        if !plan.recentProgress.isEmpty {
            Section {
                ForEach(plan.recentProgress) { change in
                    let source = change.keepsRemote ? other : "本机"
                    let opposite = change.keepsRemote ? "本机" : other
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: change.title).font(.headline).lineLimit(2)
                        Text("第 \(change.kept.episode) 集 · 将保留\(source)进度（\(position(change.kept))）")
                        if let previous = change.previous {
                            Text("\(opposite)原进度（\(position(previous))）").foregroundStyle(.secondary)
                        } else {
                            Text("\(opposite)暂无记录").foregroundStyle(.secondary)
                        }
                    }
                    .font(.subheadline.monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("最近进度变化")
            } footer: {
                if snapshot?.exists ?? true {
                    Text("选择“仅合并到本机”不会修改\(other)中的记录。")
                }
            }
        }
    }

    private func position(_ mark: PlaybackMark) -> String {
        mark.completed ? "已看完" : MediaTime.string(mark.elapsed)
    }

    @ViewBuilder private var conflicts: some View {
        if !plan.conflicts.isEmpty {
            Section {
                let all = Set(plan.conflicts.map(\.id))
                Button(selected == all ? "全部使用本机设置" : "全部使用\(other)设置") { selected = selected == all ? [] : all }
                ForEach(plan.conflicts) { item in
                    VStack(alignment: .leading, spacing: 9) {
                        Text(item.title).font(.headline)
                        ForEach([false, true], id: \.self) { incoming in
                            Button {
                                if incoming { selected.insert(item.id) } else { selected.remove(item.id) }
                            } label: {
                                HStack(alignment: .firstTextBaseline) {
                                    Image(
                                        systemName: selected.contains(item.id) == incoming
                                            ? "checkmark.circle.fill" : "circle")
                                    Text(
                                        "\(incoming ? other : "本机")   \(incoming ? item.remote.label : item.local.label)"
                                    )
                                    .font(.subheadline).foregroundStyle(.primary).multilineTextAlignment(.leading)
                                }.frame(maxWidth: .infinity, minHeight: 38, alignment: .leading).contentShape(
                                    Rectangle())
                            }.buttonStyle(.borderless)
                        }
                    }.padding(.vertical, 4)
                }
            } header: {
                Text("\(plan.conflicts.count) 部作品的设置不同")
            }
        }
    }

    private func merge(publish: Bool) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        var sent = false
        do {
            if publish {
                guard let service = app.services.webDAV, let snapshot else {
                    throw MediaError.message("请先连接 WebDAV。")
                }
                let merged = try plan.resolving(current: app.library, preferRemote: selected)
                try await service.write(merged, replacing: snapshot)
                sent = true
            }
            try await app.applyComparison(plan, selected: selected)
            result = sent ? "已更新 WebDAV 记录" : "已合并到本机"
        } catch {
            issue = (sent ? "远端已保存，本机未能完成合并。" : "") + readableError(error)
        }
    }
}
