import KazumiCore
import SwiftUI

struct WebDAVSettings: View {
    private struct Preview: Identifiable {
        let plan: LibraryComparison
        let snapshot: WebDAVSnapshot
        var id: UUID { plan.id }
    }
    @Environment(AppModel.self) private var app
    @State private var directory = ""
    @State private var username = ""
    @State private var password = ""
    @State private var problem: String?
    @State private var pending: Task<Void, Never>?
    @State private var preview: Preview?
    @State private var disconnect = false

    var body: some View {
        Form {
            if let folder = app.services.davFolder {
                Section {
                    LabeledContent("服务器", value: folder.host() ?? "")
                    Text(folder.path(percentEncoded: false)).font(.footnote).foregroundStyle(.secondary)
                    Button("读取并对照媒体库", systemImage: "arrow.triangle.2.circlepath", action: compare)
                } footer: {
                    Text("每次同步都由你发起。上传前会再次确认。")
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
        .disabled(pending != nil)
        .overlay {
            if pending != nil {
                ProgressView("正在读取").padding(26).glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
        }
        .onDisappear {
            pending?.cancel(); password = ""
        }
        .sheet(item: $preview) { info in LibraryReview(plan: info.plan, snapshot: info.snapshot) }
        .confirmationDialog("移除连接和本机凭据？", isPresented: $disconnect, titleVisibility: .visible) {
            Button("断开连接", role: .destructive) {
                Task {
                    do { try await app.services.removeDAV() } catch { problem = readableError(error) }
                }
            }
        }
        .statusMessage($problem)
    }

    private func compare() {
        guard pending == nil else { return }
        pending = Task {
            defer { pending = nil }
            do {
                let snapshot: WebDAVSnapshot
                if let service = app.services.webDAV {
                    snapshot = try await service.read()
                } else {
                    let login = try WebDAVLogin(directory: directory, username: username, password: password)
                    snapshot = try await app.services.connectDAV(login)
                    password = ""
                    username = ""
                    directory = ""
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

    private var other: String { snapshot == nil ? "备份" : "远端" }

    var body: some View {
        NavigationStack {
            Group {
                if let result {
                    ContentUnavailableView(
                        result, systemImage: "checkmark.circle", description: Text("观看位置、追番和片单已保存。"))
                } else {
                    Form {
                        counts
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
            result = sent ? "媒体库已同步" : "已合并到本机"
        } catch {
            issue = (sent ? "远端已保存，本机未能完成合并。" : "") + readableError(error)
        }
    }
}
