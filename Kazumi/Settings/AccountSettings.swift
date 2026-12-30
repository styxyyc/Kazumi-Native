import KazumiCore
import SwiftUI

struct AccountSettings: View {
    @Environment(AppModel.self) private var app
    @State private var confirmLeave = false
    @State private var notice: String?
    @State private var importing = false

    var body: some View {
        Form {
            if let profile = app.services.profile {
                Section {
                    LabeledContent("昵称", value: profile.nickname)
                    LabeledContent("用户名", value: profile.username)
                    if !app.tracking.enabled {
                        Button("导入动画收藏", systemImage: "square.and.arrow.down") { importing = true }
                    }
                } footer: {
                    Text("在番剧详情的“更多”里可修改 Bangumi 收藏、评分和可见范围。")
                }
                BangumiSyncSettings(profile: profile)
                    .id(profile.id)
                Section {
                    Button("断开 Bangumi", role: .destructive) { confirmLeave = true }
                        .confirmationDialog("断开 Bangumi 并删除本机令牌？", isPresented: $confirmLeave, titleVisibility: .visible) {
                            Button("断开连接", role: .destructive) {
                                app.tracking.pause()
                                Task {
                                    do { try await app.services.removeBangumi() } catch { notice = readableError(error) }
                                }
                            }
                        }
                } footer: {
                    Text("断开将删除本机的令牌，已导入的收藏会保留。若需撤销令牌，请前往 Bangumi 管理。")
                }
            } else {
                TokenSection(title: "个人访问令牌", action: "验证并连接") { token in
                    try await app.services.connectBangumi(token)
                }
                Section {
                    Label("首次验证只会读取你的个人资料。", systemImage: "person.crop.circle")
                    Label("连接不会开启追番同步，也不会上传已有收藏。", systemImage: "checkmark.shield")
                    Label(BangumiSyncSettings.sharingNote, systemImage: "arrow.triangle.2.circlepath")
                        .fixedSize(horizontal: false, vertical: true)
                }.font(.subheadline)
            }
            Section {
                Link("在 Bangumi 管理个人令牌", destination: URL(string: "https://next.bgm.tv/demo/access-token")!)
            }
        }
        .navigationTitle("Bangumi")
        .sheet(isPresented: $importing) { CollectionImport() }
        .statusMessage($notice)
    }
}

struct TokenSection: View {
    let title: String
    let action: String
    let authenticate: (String) async throws -> Void
    @State private var token = ""
    @State private var notice: String?
    @State private var pending: Task<Void, Never>?
    var body: some View {
        Section {
            SecureField(title, text: $token)
                .preserveCase().autocorrectionDisabled()
                .accessibilityIdentifier("serviceToken")
            Button {
                pending = Task {
                    defer { pending = nil }
                    do {
                        try await authenticate(token)
                        token = ""
                    } catch MediaError.status(401) {
                        notice = "令牌无效或已过期，请核对后重试。"
                    } catch {
                        if !Task.isCancelled { notice = readableError(error) }
                    }
                }
            } label: {
                if pending == nil { Text(action) } else { ProgressView("正在验证") }
            }
            .disabled(token.trimmed.isEmpty || pending != nil)
            .accessibilityIdentifier("serviceConnect")
        } footer: {
            Text("令牌仅存入本机钥匙串。请勿粘贴账号密码。")
        }
        .onDisappear {
            pending?.cancel(); token = ""
        }
        .statusMessage($notice)
    }
}

private struct CollectionImport: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var collections: [CollectedShow]?
    @State private var selected = Set<Int>()
    @State private var issue: String?
    @State private var attempt = 0
    @State private var completed: Int?

    var body: some View {
        NavigationStack {
            Group {
                if let completed {
                    ContentUnavailableView(
                        "已导入 \(completed) 部动画", systemImage: "checkmark.circle", description: Text("可在媒体库中查看追番状态。"))
                } else if let collections {
                    let changes = CollectionPreview(collections, local: app.library)
                    let total =
                        changes.additions.count + changes.conflicts.filter { selected.contains($0.id) }.count
                    List {
                        Section {
                            LabeledContent("新增追番", value: String(changes.additions.count))
                            LabeledContent("与本机一致", value: String(changes.unchanged))
                            LabeledContent("状态不同", value: String(changes.conflicts.count))
                        } footer: {
                            Text("只导入动画的追番状态。保留本机的喜爱、片单和每一集的观看位置。")
                        }
                        if !changes.conflicts.isEmpty {
                            Section {
                                let all = Set(changes.conflicts.map(\.id))
                                Button(selected == all ? "全部保留本机状态" : "全部采用线上状态") {
                                    selected = selected == all ? [] : all
                                }
                                ForEach(changes.conflicts) { item in
                                    Button {
                                        if !selected.insert(item.id).inserted { selected.remove(item.id) }
                                    } label: {
                                        HStack {
                                            Image(
                                                systemName: selected.contains(item.id)
                                                    ? "checkmark.circle.fill" : "circle")
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(item.show.title).foregroundStyle(.primary)
                                                Text(
                                                    "本机 \(app.library.entries[item.id]?.shelf?.title ?? "无")   →   线上 \(item.shelf.title)"
                                                )
                                                .font(.footnote).foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                    .accessibilityValue(selected.contains(item.id) ? "采用线上" : "保留本机")
                                }
                            } header: {
                                Text("勾选要采用线上状态的作品")
                            }
                        }
                        if !changes.additions.isEmpty {
                            Section("即将新增") {
                                ForEach(changes.additions) { item in
                                    LabeledContent(item.show.title, value: item.shelf.title)
                                }
                            }
                        }
                    }
                    .safeAreaInset(edge: .bottom) {
                        Button {
                            changes.apply(to: &app.library, replace: selected)
                            app.persist()
                            completed = total
                        } label: {
                            Text(total > 0 ? "导入 \(total) 部到本机" : "没有需要导入的变更")
                                .frame(maxWidth: 480, minHeight: 34)
                        }
                        .buttonStyle(.glassProminent).disabled(total == 0).padding()
                    }
                } else if let issue {
                    LoadProblem(title: "收藏读取失败", message: issue) { attempt += 1 }
                } else {
                    ProgressView("正在读取动画收藏")
                }
            }
            .navigationTitle("导入收藏")
            .inlineTitle()
            .toolbar { CloseButton() }
            .task(id: attempt) {
                issue = nil
                guard let account = app.services.account, let profile = app.services.profile else {
                    issue = "请先连接 Bangumi。"; return
                }
                do {
                    let current = try await account.profile()
                    guard current.id == profile.id else { throw MediaError.message("账号已变更，请先重新连接。") }
                    let rows = try await account.collections(current)
                    try Task.checkCancellation()
                    collections = rows
                } catch { if !Task.isCancelled { issue = readableError(error) } }
            }
        }
    }
}

struct RatingEditor: View {
    let show: Show
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var previous: BangumiRating?
    @State private var rating = BangumiRating(shelf: .wish)
    @State private var updateLocal = false
    @State private var loadedAccount: Int?
    @State private var attempt = 0
    @State private var loaded = false
    @State private var working = false
    @State private var confirm = false
    @State private var issue: String?
    @State private var notice: String?
    private var visibility: String { rating.isPrivate ? "仅自己可见" : "公开" }
    private var score: String { rating.score == 0 ? "未评分" : "\(rating.score) 分" }

    var body: some View {
        NavigationStack {
            Group {
                if let issue {
                    LoadProblem(title: "暂时无法编辑", message: issue) { attempt += 1 }
                } else if loaded {
                    Form {
                        Section {
                            Text(show.title).font(.headline)
                            LabeledContent("Bangumi 账号", value: app.services.profile?.nickname ?? "")
                            Picker("追番状态", selection: $rating.shelf) {
                                ForEach(Shelf.allCases) { Text($0.title).tag($0) }
                            }
                            Stepper("我的评分   \(score)", value: $rating.score, in: 0...10)
                            Toggle("仅自己可见", isOn: $rating.isPrivate)
                        } footer: {
                            Text("0 分表示移除评分。其他评论、标签和剧集进度不会改动。")
                        }
                        if app.tracking.enabled {
                            Label("双向同步已开启，追番状态会同步到本机。", systemImage: "arrow.triangle.2.circlepath")
                                .font(.callout).foregroundStyle(.secondary)
                        } else {
                            Toggle("同时更新本机追番状态", isOn: $updateLocal)
                        }
                        Button("更新 Bangumi 收藏") { confirm = true }
                            .disabled(previous == rating)
                    }
                } else {
                    ProgressView("正在读取线上收藏")
                }
            }
            .disabled(working)
            .overlay { if working { ProgressView() } }
            .navigationTitle("收藏与评分").inlineTitle()
            .toolbar { if !working { CloseButton() } }
            .interactiveDismissDisabled(working)
            .task(id: attempt) { await load() }
            .confirmationDialog(
                "将《\(show.title)》更新为\(rating.shelf.title) · \(score) · \(visibility)？",
                isPresented: $confirm, titleVisibility: .visible
            ) {
                Button("确认更新线上收藏") { Task { await save() } }
            }
            .statusMessage($notice)
        }
    }

    private func load() async {
        issue = nil
        guard let account = app.services.account, let profile = app.services.profile else {
            issue = "请先连接 Bangumi。"; return
        }
        do {
            let current = try await account.profile()
            guard current.id == profile.id else { throw MediaError.message("账号已变更，请先重新连接。") }
            let existing = try await account.rating(show.id, profile: current)
            try Task.checkCancellation()
            guard app.services.profile?.id == current.id else { throw MediaError.message("已切换账号，请重新打开。") }
            loadedAccount = current.id
            previous = existing
            rating = existing ?? BangumiRating(shelf: app.library.entries[show.id]?.shelf ?? .wish)
            loaded = true
        } catch { if !Task.isCancelled { issue = readableError(error) } }
    }

    private func save() async {
        guard !working, let account = app.services.account, let profile = app.services.profile else { return }
        working = true
        defer { working = false }
        do {
            guard loadedAccount == profile.id else { throw MediaError.message("已切换账号，请重新打开。") }
            try await account.update(show.id, profile: profile, from: previous, to: rating)
            guard app.services.profile?.id == profile.id else { return }
            if app.tracking.enabled {
                app.tracking.confirmRating(show, shelf: rating.shelf, accountID: profile.id)
            } else if updateLocal {
                app.setShelf(show, rating.shelf)
            }
            dismiss()
        } catch { notice = readableError(error) }
    }
}
