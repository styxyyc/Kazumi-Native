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
            if sync.enabled {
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
                    LabeledContent("待提交", value: "\(sync.journal.pendingCount) 项")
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
                    Button("恢复本机取消的追番（\(sync.journal.suppressed.count)）") { sync.restoreHidden() }
                        .disabled(sync.busy)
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

        if sync.enabled && !sync.journal.conflicts.isEmpty {
            Section {
                ForEach(sync.journal.conflicts.keys.sorted(), id: \.self) { id in
                    if let conflict = sync.journal.conflicts[id] {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(app.library.entries[id]?.show.title ?? "Bangumi 条目 \(id)").font(.headline)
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
