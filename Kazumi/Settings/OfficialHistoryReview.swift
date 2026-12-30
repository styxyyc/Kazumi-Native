import KazumiCore
import SwiftUI

struct OfficialHistoryReview: View {
    enum File: Identifiable {
        case local(URL, UUID)
        case webDAV(UUID)

        init(url: URL) { self = .local(url, UUID()) }

        var id: UUID {
            switch self {
            case .local(_, let id), .webDAV(let id): id
            }
        }

        @MainActor func isCurrent(in app: AppModel) -> Bool {
            if case .webDAV(let id) = self { return id == app.services.davConnectionID }
            return true
        }

        @MainActor func read(in app: AppModel) async throws -> OfficialHistorySnapshot {
            try Task.checkCancellation()
            switch self {
            case .local(let url, _):
                return try await Self.readLocal(url)
            case .webDAV:
                guard isCurrent(in: app), let store = app.services.webDAV else { throw CancellationError() }
                return try await store.readOfficialHistory()
            }
        }

        @concurrent private static func readLocal(_ url: URL) async throws -> OfficialHistorySnapshot {
            guard url.isFileURL else { throw MediaError.badAddress }
            let data = try LocalFiles.read(url, limit: 32 << 20)
            try Task.checkCancellation()
            return try OfficialHistorySnapshot(data: data)
        }
    }

    let file: File
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    @State private var snapshot: OfficialHistorySnapshot?
    @State private var issue: String?
    @State private var query = ""

    var body: some View {
        NavigationStack {
            Group {
                if let snapshot {
                    records(snapshot)
                } else if let issue {
                    ContentUnavailableView("无法读取快照", systemImage: "doc.badge.ellipsis", description: Text(issue))
                } else {
                    ProgressView("正在读取观看位置").task {
                        do {
                            let parsed = try await file.read(in: app)
                            try Task.checkCancellation()
                            if file.isCurrent(in: app) { snapshot = parsed }
                        } catch {
                            if !Task.isCancelled, file.isCurrent(in: app) { issue = readableError(error) }
                        }
                    }
                }
            }
            .navigationTitle("选择观看位置").inlineTitle()
            .toolbar { CloseButton() }
        }
        #if os(macOS)
        .macSheet()
        #endif
    }

    private func records(_ snapshot: OfficialHistorySnapshot) -> some View {
        let keyword = query.trimmed
        let matches = keyword.isEmpty ? snapshot.entries : snapshot.entries.filter {
            $0.show.title.localizedStandardContains(keyword)
                || $0.show.original.localizedStandardContains(keyword)
        }
        return List {
            Section {
                if matches.isEmpty {
                    Text(keyword.isEmpty ? "快照中没有可导入的观看位置" : "没有符合片名的记录")
                }
                ForEach(matches) { entry in
                    NavigationLink {
                        HistoryPositionEditor(entry: entry, file: file) { show in
                            dismiss()
                            switch app.sheet {
                            case .settings?, .backup?: app.sheet = nil
                            default: break
                            }
                            #if os(macOS)
                            openWindow(id: "library")
                            #endif
                            app.openLibrary(.show(show))
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.show.title).font(.headline)
                            Text(entry.sourceName.nonEmpty ?? "来源未注明")
                            if let title = entry.sourceTitle.nonEmpty { Text(title) }
                            Text("\(MediaTime.string(entry.elapsed)) · \(entry.updated.formatted(date: .numeric, time: .shortened))")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }.font(.subheadline)
                    }
                    .accessibilityIdentifier("officialPosition-\(entry.id)")
                }
            } header: {
                Text("快照中可选 \(snapshot.entries.count) 条 · 已忽略 \(snapshot.skippedCount) 条")
            }
        }
        .searchable(text: $query, prompt: "搜索片名")
    }
}

private struct HistoryPositionEditor: View {
    let entry: OfficialHistorySnapshot.Entry
    let file: OfficialHistoryReview.File
    let open: (Show) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var confirming = false
    @State private var saving = false
    @State private var saved: Show?
    @State private var issue: String?
    @FocusState private var typing: Bool

    private var local: LibraryEntry? { app.library.entries[entry.show.id] }
    private var position: String { MediaTime.string(entry.elapsed) }
    private var number: Int? {
        guard let value = Int(input.trimmed), (1...100_000).contains(value) else { return nil }
        if let total = local?.show.episodeCount, total > 0, value > total { return nil }
        return value
    }

    var body: some View {
        Form {
            Section("官方快照") {
                Text(entry.show.title).font(.headline)
                LabeledContent("来源", value: entry.sourceName.nonEmpty ?? "未注明")
                LabeledContent("上次分集名", value: entry.sourceTitle.nonEmpty ?? "未注明")
                LabeledContent("来源列表位置", value: String(entry.sourcePosition))
                LabeledContent("观看位置", value: position)
                LabeledContent("观看时间", value: entry.updated.formatted(date: .numeric, time: .standard))
            }
            if let saved {
                Section {
                    Label("已保存到本机第 \(input.trimmed) 集", systemImage: "checkmark.circle")
                    Button("查看本机作品") { open(saved) }
                    Button("继续选择其他记录") { dismiss() }
                }
            } else {
                target
            }
        }
        .navigationTitle("核对观看位置").inlineTitle()
        .scrollDismissesKeyboard(.interactively)
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if typing {
                    Spacer()
                    Button("完成") { typing = false }
                }
            }
        }
        #endif
        .navigationBarBackButtonHidden(saving)
        .interactiveDismissDisabled(saving)
        .disabled(saving)
        .statusMessage($issue)
    }

    private var target: some View {
        Section {
            if let show = local?.show, show.title != entry.show.title {
                LabeledContent("本机片名", value: show.title)
            }
            if let total = local?.show.episodeCount, total > 0 {
                LabeledContent("本机总集数", value: String(total))
            }
            TextField("本季实际集号", text: $input)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .focused($typing)
                .accessibilityIdentifier("officialTargetEpisode")
            if let number {
                if let mark = local?.progress[number] {
                    Text("本机第 \(number) 集 · \(mark.completed ? "已看完" : MediaTime.string(mark.elapsed))")
                    Text(mark.updated.formatted(date: .numeric, time: .standard)).foregroundStyle(.secondary)
                } else {
                    Text("本机第 \(number) 集暂无观看记录")
                }
                if let mark = local?.progress[number], mark.completed || mark.updated >= entry.updated {
                    Text("本机已看完或记录时间不早于快照，将保留本机进度。")
                } else {
                    Button("保存观看位置…") {
                        typing = false
                        confirming = true
                    }
                    .accessibilityIdentifier("saveOfficialPosition")
                    .confirmationDialog("保存到本机？", isPresented: $confirming, titleVisibility: .visible) {
                        Button("确认保存") { save(number) }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("《\(local?.show.title ?? entry.show.title)》本季第 \(number) 集 · \(position)。只保存这一集的观看位置。")
                    }
                }
            } else if !input.trimmed.isEmpty {
                Text("请输入有效的本季集号。").foregroundStyle(.secondary)
            }
        } header: {
            Text("来源列表位置不一定是本季集号，请核对后填写。")
        } footer: {
            Text("只保存观看位置，不会将本集标为已看完。")
        }
    }

    private func save(_ episode: Int) {
        guard !saving, saved == nil, episode == number else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                guard file.isCurrent(in: app) else { return }
                let next = try entry.applying(to: app.library, episode: episode)
                try await app.replaceLibrary(next)
                saved = next.entries[entry.show.id]?.show ?? entry.show
            } catch { issue = readableError(error) }
        }
    }
}
