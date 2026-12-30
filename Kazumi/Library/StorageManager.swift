import KazumiCore
import SwiftUI

/// Only app-managed copies are listed here. A link, the source file and
/// viewing history are independent of the space used by those copies.
struct StorageManager: View {
    @Environment(AppModel.self) private var app
    @Environment(\.kazumiTint) private var tint
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selection: Set<MediaCopy> = []
    @State private var pending: Set<MediaCopy>?
    @State private var issue: String?
    @State private var removing = false

    nonisolated static func size(_ bytes: Int64, incomplete: Bool) -> String {
        if incomplete && bytes == 0 { return "大小未知" }
        let value = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        return incomplete ? "已知 \(value)（统计不全）" : value
    }

    private static func releaseEstimate(_ estimate: (bytes: Int64, incomplete: Bool)) -> String {
        let label = estimate.incomplete ? "预计释放空间 · " : "预计释放 "
        return label + size(estimate.bytes, incomplete: estimate.incomplete)
    }

    var body: some View {
        let inventory = LocalMedia(app.library)
        let selected = selection.intersection(inventory.copies)
        let all = selected == inventory.copies
        List {
            if inventory.copies.isEmpty {
                ContentUnavailableView(
                    "没有视频副本", systemImage: "internaldrive",
                    description: Text("本机导入和下载的视频会显示在这里。")
                )
                .listRowBackground(Color.clear)
            } else {
                Section {
                    let total = Self.size(inventory.totalBytes, incomplete: inventory.sizeIncomplete)
                    LabeledContent("本机视频", value: "\(inventory.copies.count) 个 · \(total)")
                        .accessibilityIdentifier("storageSize")
                    if !inventory.watched.isEmpty {
                        Button("选择已看完的 \(inventory.watched.count) 集", systemImage: "checkmark.circle") {
                            selection = inventory.watched
                        }
                        .accessibilityIdentifier("selectWatched")
                    }
                } footer: {
                    Text("按占用空间从大到小排列。只移除勾选的应用内副本，保留原文件、播放网址和观看进度。")
                }
                ForEach(inventory.groups) { group in
                    Section {
                        ForEach(group.copies) { item in
                            row(item, selected: selected.contains(item), watched: inventory.watched.contains(item))
                        }
                    } header: {
                        groupHeader(group, selected: selected)
                    }
                }
            }
        }
        .navigationTitle("管理空间")
        .inlineTitle()
        .navigationBarBackButtonHidden(removing)
        .toolbar {
            if !inventory.copies.isEmpty {
                ToolbarItem(placement: .appAction) {
                    Button(all ? "取消全选" : "全选") { selection = all ? [] : inventory.copies }
                        .accessibilityIdentifier("selectEveryCopy")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !selected.isEmpty {
                let estimate = Self.releaseEstimate(inventory.estimatedSize(for: selected))
                ViewThatFits(in: .horizontal) {
                    HStack {
                        summary(selected.count, estimate).fixedSize()
                        Spacer(minLength: 20)
                        removeButton(selected).fixedSize()
                    }
                    VStack(spacing: 10) {
                        summary(selected.count, estimate)
                        removeButton(selected)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(.bar)
                .confirmationDialog(
                    "移除这 \(pending?.count ?? selected.count) 个视频副本？",
                    isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                    titleVisibility: .visible, presenting: pending
                ) { confirmed in
                    Button("移除副本", role: .destructive) { remove(confirmed) }
                    Button("取消", role: .cancel) {}
                } message: { confirmed in
                    Text("\(Self.releaseEstimate(inventory.estimatedSize(for: confirmed)))。如需再次离线观看，请重新下载或导入。")
                }
            }
        }
        .disabled(removing)
        .overlay {
            if removing {
                ProgressView("正在移除副本").padding(24).glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
        }
        .statusMessage($issue)
    }

    private func groupHeader(_ group: LocalMedia.Group, selected: Set<MediaCopy>) -> some View {
        let all = selected.isSuperset(of: group.copies)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(group.show.title).font(.headline).foregroundStyle(.primary)
                Text(Self.size(group.bytes, incomplete: group.sizeIncomplete)).font(.caption).monospacedDigit()
            }
            Spacer(minLength: 0)
            Button(all ? "取消整部" : "选择整部") {
                if all { selection.subtract(group.copies) } else { selection.formUnion(group.copies) }
            }
            .buttonStyle(.borderless)
            .accessibilityLabel((all ? "取消选择" : "选择") + group.show.title + "的全部视频")
            .accessibilityIdentifier("selectShowCopies-\(group.id)")
            .frame(minWidth: 44, minHeight: 44)
        }.textCase(nil)
    }

    private func row(_ copy: MediaCopy, selected: Bool, watched: Bool) -> some View {
        let description = (copy.file.downloaded ? "下载" : "导入") + " · "
            + Self.size(copy.file.bytes, incomplete: copy.file.sizeIncomplete)
        return Button {
            if selected { selection.remove(copy) } else { selection.insert(copy) }
        } label: {
            HStack(spacing: 13) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? tint : Color.secondary).font(.title2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("第 \(copy.episode) 集").font(.body.weight(.medium))
                    if !copy.file.downloaded {
                        Text(copy.file.displayName).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            .truncationMode(.middle)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text(description + (watched ? " · 已看完" : "")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }.padding(.vertical, 3).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("storageCopy-\(copy.showID)-\(copy.episode)")
    }

    private func summary(_ count: Int, _ estimate: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("已选 \(count) 个视频").font(.subheadline.weight(.semibold))
            Text(estimate).font(.footnote).foregroundStyle(.secondary)
        }.monospacedDigit().accessibilityIdentifier("storageSelection")
    }

    private func removeButton(_ selected: Set<MediaCopy>) -> some View {
        Button("移除所选", systemImage: "trash", role: .destructive) { pending = selected }
            .buttonStyle(.glass).controlSize(.large)
            .accessibilityIdentifier("removeSelectedCopies")
    }

    private func remove(_ items: Set<MediaCopy>) {
        guard !removing else { return }
        removing = true
        Task {
            defer { removing = false }
            do { try await app.removeCopies(items); selection = [] } catch { issue = readableError(error) }
        }
    }
}
