import KazumiCore
import SwiftUI

/// Only episodes explicitly mapped by Playlist are shown. Mixed trailers,
/// duplicate source numbers and missing episodes stay out of the selection.
struct DownloadSelection: View {
    let queue: Playlist
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int> = []
    @State private var page = 0
    @State private var loaded = false
    @State private var confirm = false
    @State private var issue: String?
    @State private var added = 0
    private let pageSize = 24

    private var inventory: OfflineEpisodes {
        .init(showID: queue.show.id, library: app.library, jobs: app.downloads.jobs)
    }

    private var pageCount: Int { (queue.tracks.count + pageSize - 1) / pageSize }

    private func group(_ index: Int) -> ArraySlice<PlayTrack> {
        let first = index * pageSize
        return queue.tracks[first..<min(first + pageSize, queue.tracks.count)]
    }

    private func title(_ index: Int) -> String {
        guard let first = group(index).first, let last = group(index).last else { return "" }
        return queue.request.episodeRangeLabel(from: first.number, to: last.number)
    }

    var body: some View {
        let current = inventory
        let slice = group(page)
        let available = Set(slice.filter { current.availability($0).canSelect }.map(\.number))
        let all = !available.isEmpty && available.isSubset(of: selected)
        List {
            Section {
                HStack(spacing: 14) {
                    if queue.show.image != nil { Poster(show: queue.show, badge: false).frame(width: 56) }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(queue.show.title).font(.headline)
                        Text(queue.tracks[queue.initial].provider).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if added > 0 {
                    Label("已加入 \(added) 集，可在媒体库的本地媒体中查看。", systemImage: "checkmark.circle.fill")
                        .font(.callout).foregroundStyle(.tint)
                        .accessibilityIdentifier("downloadAdded")
                }
            } footer: {
                Text("仅下载有权保存的视频。已在本机或已加入下载队列的剧集会自动跳过。")
            }

            Section {
                if pageCount > 1 {
                    Picker("集数范围", selection: $page) {
                        ForEach(0..<pageCount, id: \.self) { index in Text(title(index)).tag(index) }
                    }
                }
                if let retry = current.retrySelection(in: queue.tracks) {
                    Button {
                        selected = retry.numbers
                        page = retry.firstIndex / pageSize
                    } label: {
                        Text("只选失败的 \(retry.numbers.count) 集")
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("只选本作当前线路所有页面中下载失败的 \(retry.numbers.count) 集")
                    .accessibilityHint("替换当前选择，跳到首个失败分集所在页。下载仍需确认。")
                    .accessibilityIdentifier("offlineSelectFailed")
                }
                if !available.isEmpty || !selected.isEmpty {
                    HStack {
                        Button(all ? (pageCount > 1 ? "取消本页" : "取消全选") : (pageCount > 1 ? "全选本页" : "全选")) {
                            if all { selected.subtract(available) } else { selected.formUnion(available) }
                        }
                        .disabled(available.isEmpty)
                        .accessibilityIdentifier("offlineSelectAll")
                        Spacer()
                        if !selected.isEmpty && pageCount > 1 {
                            Button("清空") { selected.removeAll() }.accessibilityIdentifier("offlineClear")
                        }
                    }.buttonStyle(.borderless)
                }
                ForEach(slice) { track in
                    row(track, current.availability(track))
                }
            } header: {
                if !selected.isEmpty { Text("已选 \(selected.count) 集") } else { Text("剧集") }
            }
        }
        .navigationTitle("选集下载")
        .inlineTitle()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if added > 0 && selected.isEmpty {
                    Button("完成") { dismiss() }.accessibilityIdentifier("finishDownloads")
                } else {
                    Button("下载") { confirm = true }
                        .disabled(selected.isEmpty)
                        .accessibilityIdentifier("submitDownloads")
                        .confirmationDialog(
                            "下载所选的 \(selected.count) 集？", isPresented: $confirm, titleVisibility: .visible
                        ) {
                            Button("加入下载队列") { submit() }
                            Button("取消", role: .cancel) {}
                        } message: {
                            Text("视频可能较大，请留意存储空间和网络流量。部分来源不支持离线播放。")
                        }
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            page = queue.initial / pageSize
            let first = queue.tracks[queue.initial]
            if inventory.availability(first).canSelect { selected.insert(first.number) }
        }
        .statusMessage($issue)
    }

    private func row(_ track: PlayTrack, _ state: OfflineEpisodes.Availability) -> some View {
        let picked = selected.contains(track.number) && state.canSelect
        return Button {
            if picked { selected.remove(track.number) } else { selected.insert(track.number) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon(state, selected: picked)).font(.title3)
                    .foregroundStyle(picked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 4) {
                    Text(queue.request.episodeLabel(track.number)).foregroundStyle(.primary)
                    if let name = queue.request.episodeTitle(track) {
                        Text(name).lineLimit(2).foregroundStyle(.secondary).font(.caption)
                    }
                }
                Spacer(minLength: 0)
                switch state {
                case .available: EmptyView()
                case .retry: Text("重新下载").font(.caption).foregroundStyle(.secondary)
                case .queued: Text("已在队列").font(.caption).foregroundStyle(.secondary)
                case .local: Text("已在本机").font(.caption).foregroundStyle(.secondary)
                case .unavailable: Text("不可下载").font(.caption).foregroundStyle(.secondary)
                }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!state.canSelect)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier("offlineEpisode-\(track.number)")
    }

    private func icon(_ state: OfflineEpisodes.Availability, selected: Bool) -> String {
        switch state {
        case .local: "checkmark.circle"
        case .queued: "clock"
        case .unavailable: "minus.circle"
        case .available, .retry: selected ? "checkmark.circle.fill" : "circle"
        }
    }

    private func submit() {
        do {
            let tracks = queue.tracks.filter { selected.contains($0.number) }
            added = try app.downloads.enqueueSelection(tracks, show: queue.show)
            selected.removeAll()
        } catch { issue = readableError(error) }
    }
}
