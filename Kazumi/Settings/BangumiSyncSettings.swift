import KazumiCore
import SwiftUI

struct BangumiSyncSettings: View {
    let profile: BangumiProfile
    @Environment(AppModel.self) private var app
    @State private var confirmStart = false
    @State private var confirmStopEpisodes = false
    private var sync: BangumiSync { app.tracking }

    var body: some View {
        Section {
            Toggle("双向同步追番", isOn: Binding(get: { sync.enabled }, set: { value in
                if value { confirmStart = true } else { sync.pause() }
            }))
            .disabled(sync.accountID != profile.id || !app.canSyncLibrary)
            .accessibilityIdentifier("bangumiTracking")
            .confirmationDialog("与 \(profile.nickname) 同步追番？", isPresented: $confirmStart,
                                titleVisibility: .visible) {
                Button("同步追番和已看分集") { sync.enable(episodes: true) }
                Button("只同步追番状态") { sync.enable(episodes: false) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("首次同步会读取线上追番。此后在本机修改状态会自动提交，新建收藏仅自己可见。已有本机追番需另行选择上传。")
            }
            if sync.enabled {
                Toggle("同步普通分集的已看标记", isOn: Binding(get: { sync.episodes }, set: { value in
                    if value { sync.setEpisodes(true) }
                    else if !sync.journal.changes.isEmpty { confirmStopEpisodes = true }
                    else { sync.setEpisodes(false) }
                }))
                .accessibilityIdentifier("bangumiWatched")
                .confirmationDialog("停止分集同步并放弃待提交的分集修改？", isPresented: $confirmStopEpisodes,
                                    titleVisibility: .visible) {
                    Button("停止分集同步", role: .destructive) { sync.setEpisodes(false) }
                    Button("取消", role: .cancel) {}
                } message: { Text("本机播放记录和线上已看标记都会保留。") }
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
                }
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
            if sync.enabled {
                Text("在使用同一 Bangumi 账号的设备上分别开启。在看、想看、看完、搁置和抛弃会双向更新。取消追番只影响本机，线上删除请前往 Bangumi。具体播放位置、私人视频、片单和来源保留在本机。")
            } else {
                Text("默认只保存在本机。开启后自动检查线上改动，离线时保留待提交的修改。更改追番状态不会修改已有评分和可见范围。")
            }
        }

        if sync.enabled && !sync.journal.conflicts.isEmpty {
            Section {
                ForEach(sync.journal.conflicts.keys.sorted(), id: \.self) { id in
                    if let conflict = sync.journal.conflicts[id] {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(app.library.entries[id]?.show.title ?? "Bangumi 条目 \(id)").font(.headline)
                            Text("本机  \(conflict.local?.title ?? "未追番")　·　线上  \(conflict.remote?.title ?? "未追番")")
                                .foregroundStyle(.secondary)
                            if conflict.remote == nil, sync.journal.changes[id] != nil {
                                Text("线上已删除。保留本机会重新创建私密收藏并提交已看标记，采用线上会放弃待传分集。")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            HStack {
                                Button("保留本机") { sync.resolve(id, conflict: conflict, useLocal: true) }
                                Button("采用线上") { sync.resolve(id, conflict: conflict, useLocal: false) }
                            }.buttonStyle(.bordered).disabled(sync.busy)
                        }
                        .padding(.vertical, 4)
                    }
                }
            } header: { Text("状态不同，等待选择") }
            footer: { Text("保留本机将按本机状态更新线上收藏。采用线上只更新本机追番状态，保留具体播放位置。") }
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
                  !sync.journal.suppressed.contains(entry.id) else { return false }
            if sync.journal.base[entry.id] == nil && sync.journal.pending[entry.id] == nil { return true }
            return includeEpisodes && sync.episodes && entry.progress.contains {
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
                }
                Button("上传所选 \(selected.count) 部", systemImage: "square.and.arrow.up") { confirm = true }
                    .disabled(!ready || selected.isEmpty)
                    .confirmationDialog("向 \(profile.nickname) 提交所选 \(selected.count) 部追番？",
                                        isPresented: $confirm, titleVisibility: .visible) {
                        Button("确认提交") {
                            guard ready else { return }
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
                        Toggle(isOn: Binding(get: { selection.contains(entry.id) }, set: { value in
                            if value { selection.insert(entry.id) } else { selection.remove(entry.id) }
                        })) {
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
