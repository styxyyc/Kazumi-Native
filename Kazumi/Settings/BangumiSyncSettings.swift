import KazumiCore
import SwiftUI

struct BangumiSyncSettings: View {
    static let sharingNote = "与官方 Kazumi 使用同一 Bangumi 账号并在两端开启同步，可共享已同步到 Bangumi 的追番状态。"
    let profile: BangumiProfile
    @Environment(AppModel.self) private var app
    @State private var confirmStart = false
    @State private var confirmStopEpisodes = false
    private var sync: BangumiSync { app.tracking }

    private var startMessage: String {
        var message = "开启后会读取线上追番，自动提交此后在本机修改的状态。新收藏仅自己可见，已有本机追番需另选上传。"
        if !sync.journal.pending.isEmpty {
            message += "上次待提交的追番状态会继续同步。"
        }
        if !sync.journal.changes.isEmpty {
            message += "只同步追番状态会放弃待提交的分集修改，选择同时同步分集则继续提交。"
        }
        return message
    }

    var body: some View {
        Section {
            Toggle(
                "双向同步追番",
                isOn: Binding(
                    get: { sync.enabled },
                    set: { value in
                        if value { confirmStart = true } else { sync.pause() }
                    })
            )
            .disabled(sync.accountID != profile.id || !app.canSyncLibrary)
            .accessibilityIdentifier("bangumiTracking")
            .confirmationDialog(
                "与 \(profile.nickname) 同步追番？", isPresented: $confirmStart,
                titleVisibility: .visible
            ) {
                Button("只同步追番状态") { sync.enable(episodes: false) }
                Button("同步追番和已看分集") { sync.enable(episodes: true) }
                Button("取消", role: .cancel) {}
            } message: {
                Text(startMessage)
            }
            if sync.enabled && sync.accountID == profile.id {
                Toggle(
                    "同步普通分集的已看标记",
                    isOn: Binding(
                        get: { sync.episodes },
                        set: { value in
                            if value {
                                sync.setEpisodes(true)
                            } else if !sync.journal.changes.isEmpty {
                                confirmStopEpisodes = true
                            } else {
                                sync.setEpisodes(false)
                            }
                        })
                )
                .accessibilityIdentifier("bangumiWatched")
                .confirmationDialog(
                    "停止分集同步并放弃待提交的分集修改？", isPresented: $confirmStopEpisodes,
                    titleVisibility: .visible
                ) {
                    Button("停止分集同步", role: .destructive) { sync.setEpisodes(false) }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("本机播放记录和线上已看标记都会保留。")
                }
                if sync.busy {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(sync.status).foregroundStyle(.secondary)
                    }
                } else if let last = sync.journal.lastSync {
                    LabeledContent("上次同步") {
                        Text(last, format: .dateTime.month().day().hour().minute())
                    }
                }
                if sync.journal.pendingCount > 0 {
                    NavigationLink {
                        TrackingDetails(profile: profile, restoring: false)
                    } label: {
                        LabeledContent("待提交", value: sync.journal.pendingSummary)
                    }
                    .accessibilityIdentifier("bangumiPendingTracking")
                }
                if sync.unavailableCount > 0 {
                    Text("线上有 \(sync.unavailableCount) 部暂时无法读取作品信息，本机记录保持不变。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Button("立即同步", systemImage: "arrow.triangle.2.circlepath") { sync.refreshNow() }
                    .disabled(sync.busy)
                    .accessibilityIdentifier("bangumiSyncNow")
                NavigationLink {
                    ExistingTracking(profile: profile)
                } label: {
                    Label("选择已有本机追番上传", systemImage: "square.and.arrow.up")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("bangumiExistingTracking")
                if !sync.journal.suppressed.isEmpty {
                    NavigationLink {
                        TrackingDetails(profile: profile, restoring: true)
                    } label: {
                        Text("恢复本机取消的追番（\(sync.journal.suppressed.count) 部）")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("bangumiHiddenTracking")
                }
            }
            if let issue = sync.issue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("跨设备追番")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(Self.sharingNote)
                if sync.enabled {
                    Text("想看、在看、看完、搁置和抛弃会双向更新。取消追番只影响本机，删除线上收藏请前往 Bangumi。")
                    if sync.episodes {
                        Text("分集只同步普通集的已看标记，不同步播放秒数。")
                    }
                } else {
                    Text("同步默认关闭。开启后可选同步普通分集的已看标记。已有本机追番需另行选择上传。")
                }
                Text("同步不会更改已有评分或可见范围，也不会上传私人视频、片单、来源或具体播放位置。")
            }
            .fixedSize(horizontal: false, vertical: true)
        }

        if sync.enabled && sync.accountID == profile.id && !sync.journal.conflicts.isEmpty {
            Section {
                ForEach(sync.journal.conflicts.keys.sorted(), id: \.self) { id in
                    if let conflict = sync.journal.conflicts[id] {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(sync.displayTitle(for: id) ?? "Bangumi 条目 \(String(id))").font(.headline)
                            Text("本机  \(conflict.local?.title ?? "未追番")　·　线上  \(conflict.remote?.title ?? "未追番")")
                                .foregroundStyle(.secondary)
                            if conflict.local == nil {
                                Text("保留本机将维持未追番，不会删除线上收藏。")
                                    .font(.callout).foregroundStyle(.secondary)
                            } else if conflict.remote == nil {
                                Text(sync.journal.changes[id] == nil
                                    ? "保留本机会新建私密收藏，采用线上会在本机取消追番。"
                                    : "保留本机会新建私密收藏并提交已看标记，采用线上会取消本机追番并放弃待传分集。")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            ViewThatFits(in: .horizontal) {
                                HStack { choices(id, conflict) }.fixedSize(horizontal: true, vertical: false)
                                VStack(alignment: .leading) { choices(id, conflict) }
                            }.buttonStyle(.bordered).disabled(sync.busy)
                        }
                        .padding(.vertical, 4)
                    }
                }
            } header: {
                Text("状态不同，等待选择")
            } footer: {
                Text("本机有追番时，保留本机会将该状态提交到 Bangumi。采用线上会按线上状态更新本机。两种选择都保留具体播放位置。")
            }
        }
    }

    @ViewBuilder private func choices(_ id: Int, _ conflict: TrackingJournal.Conflict) -> some View {
        Button("保留本机") { sync.resolve(id, conflict: conflict, useLocal: true) }
        Button("采用线上") { sync.resolve(id, conflict: conflict, useLocal: false) }
    }
}

private extension TrackingJournal {
    var pendingShows: Set<Int> { Set(pending.keys).union(changes.keys) }
    var pendingSummary: String { "\(pendingCount) 项 · \(pendingShows.count) 部" }
}

private struct TrackingDetails: View {
    let profile: BangumiProfile
    let restoring: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var selection = Set<Int>()
    private var sync: BangumiSync { app.tracking }
    private var active: Bool {
        sync.enabled && sync.accountID == profile.id && app.services.profile?.id == profile.id
    }

    var body: some View {
        Form {
            if active {
                LabeledContent("Bangumi 账号", value: "\(profile.nickname) · \(String(profile.id))")
                if restoring {
                    hidden
                } else {
                    pending
                }
            } else {
                Text("同步已关闭或账号已变更，请返回账号设置。")
            }
        }
        .navigationTitle(restoring ? "恢复追番" : "待提交明细").inlineTitle()
        .onChange(of: sync.journal.suppressed) { _, ids in selection.formIntersection(ids) }
        .onChange(of: active) { _, valid in
            if !valid { selection.removeAll() }
        }
    }

    private func title(_ id: Int) -> String {
        sync.displayTitle(for: id) ?? "Bangumi 条目 \(String(id))"
    }

    @ViewBuilder private var pending: some View {
        let journal = sync.journal
        if journal.pendingCount == 0 {
            Text("暂无待提交的变更")
        } else {
            Section {
                ForEach(journal.pendingShows.sorted(), id: \.self) { id in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title(id)).font(.headline)
                        if journal.conflicts[id] != nil {
                            Label("请先返回账号设置处理状态冲突", systemImage: "exclamationmark.triangle")
                                .font(.callout)
                        }
                        if let shelf = journal.pending[id] {
                            Text("追番状态改为“\(shelf.title)”")
                        }
                        if let changes = journal.changes[id] {
                            if changes.count > 5 {
                                DisclosureGroup("普通分集 · \(changes.count) 项") { episodes(changes) }
                            } else {
                                episodes(changes)
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("bangumiPending-\(id)")
                }
            } header: {
                Text("待提交 · \(journal.pendingSummary)")
            }
        }
    }

    private func episodes(_ changes: [Int: TrackingJournal.EpisodeChange]) -> some View {
        ForEach(changes.keys.sorted(), id: \.self) { number in
            if let change = changes[number] {
                Text("第 \(number) 集 · \(change.watched ? "标为已看" : "取消已看")")
                    .font(.callout)
            }
        }
    }

    @ViewBuilder private var hidden: some View {
        let all = sync.journal.suppressed
        let selected = selection.intersection(all)
        if all.isEmpty {
            Text("暂无仅在本机取消的追番")
        } else {
            Section {
                Button("恢复所选 \(selected.count) 部") {
                    guard active, app.canSyncLibrary, !sync.busy else { return }
                    let current = selected.intersection(sync.journal.suppressed)
                    guard !current.isEmpty else { return }
                    sync.restoreHidden(current, accountID: profile.id)
                    dismiss()
                }
                .disabled(selected.isEmpty || sync.busy || !app.canSyncLibrary)
                .accessibilityIdentifier("bangumiRestoreSelected")
            } footer: {
                Text("下次同步时按线上最新状态恢复，线上已删除的收藏不会重建。本机取消或恢复都不会删除线上收藏，也不会将其改为抛弃。")
            }
            Section {
                Button(selected == all ? "取消全选" : "全部选择") { selection = selected == all ? [] : all }
                    .accessibilityIdentifier("bangumiSelectAllHidden")
                ForEach(all.sorted(), id: \.self) { id in
                    Toggle(
                        isOn: Binding(
                            get: { selection.contains(id) },
                            set: { value in
                                if value { selection.insert(id) } else { selection.remove(id) }
                            })
                    ) {
                        Text(title(id)).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("bangumiHidden-\(id)")
                }
            } header: {
                Text("仅在本机取消 · \(all.count) 部")
            }
        }
    }
}

private struct ExistingTracking: View {
    let profile: BangumiProfile
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var selection = Set<Int>()
    @State private var includeEpisodes = false
    @State private var confirm = false

    var body: some View {
        let sync = app.tracking
        let candidates = app.library.collected.filter { entry in
            guard entry.id > 0, entry.shelf != nil, sync.journal.conflicts[entry.id] == nil,
                !sync.journal.suppressed.contains(entry.id)
            else { return false }
            if sync.journal.base[entry.id] == nil && sync.journal.pending[entry.id] == nil { return true }
            return includeEpisodes && sync.episodes
                && entry.progress.contains {
                    $0.value.completed && sync.journal.histories[entry.id]?.watched[$0.key] == nil
                }
        }
        let all = Set(candidates.map(\.id))
        let selected = selection.intersection(all)
        let ready = sync.enabled && sync.accountID == profile.id && !sync.busy
        Form {
            Section {
                if sync.episodes {
                    Toggle("同时上传已看分集", isOn: $includeEpisodes)
                        .accessibilityIdentifier("bangumiUploadEpisodes")
                }
                Button("上传所选 \(selected.count) 部", systemImage: "square.and.arrow.up") { confirm = true }
                    .disabled(!ready || selected.isEmpty)
                    .accessibilityIdentifier("bangumiUploadSelected")
                    .confirmationDialog(
                        "向 \(profile.nickname) 提交所选 \(selected.count) 部追番？",
                        isPresented: $confirm, titleVisibility: .visible
                    ) {
                        Button("确认提交") {
                            guard sync.enabled, sync.accountID == profile.id, !sync.busy else { return }
                            sync.includeExisting(selected, withEpisodes: includeEpisodes)
                            dismiss()
                        }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text(includeEpisodes ? "将上传追番状态和看过的普通集。新收藏仅自己可见。" : "只上传追番状态。新收藏仅自己可见。")
                    }
            } footer: {
                Text("这里只列出可上传的本机追番。若两端状态不同，请先返回处理冲突。")
            }
            Section {
                if candidates.isEmpty {
                    Text("没有待上传的本机追番").foregroundStyle(.secondary)
                } else {
                    Button(selected == all ? "取消全选" : "全部选择") { selection = selected == all ? [] : all }
                    ForEach(candidates) { entry in
                        Toggle(
                            isOn: Binding(
                                get: { selection.contains(entry.id) },
                                set: { value in
                                    if value { selection.insert(entry.id) } else { selection.remove(entry.id) }
                                })
                        ) {
                            VStack(alignment: .leading) {
                                Text(entry.show.title)
                                Text(entry.shelf?.title ?? "").font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("上传已有追番").inlineTitle()
    }
}
