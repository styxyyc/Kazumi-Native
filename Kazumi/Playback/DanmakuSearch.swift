import KazumiCore
import SwiftUI

struct DanmakuSearch: View {
    let session: PlaybackSession
    let client: DandanPlay
    let installed: () -> Void
    @State private var text: String
    @State private var searching: Task<Void, Never>?
    @State private var results: DandanPlay.Search?
    @State private var submitted = ""
    @State private var issue: String?
    @FocusState private var focused: Bool

    init(session: PlaybackSession, client: DandanPlay, installed: @escaping () -> Void) {
        self.session = session
        self.client = client
        self.installed = installed
        // Personal media titles often come from filenames. Do not prefill these.
        let privateTitle = session.show.isPersonal || session.queue.isTest
        _text = State(initialValue: privateTitle ? "" : session.show.title)
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    TextField("输入作品名", text: $text)
                        .focused($focused).submitLabel(.search)
                        .autocorrectionDisabled()
                        .preserveCase()
                        .onSubmit(search)
                        .accessibilityIdentifier("commentQuery")
                    if !text.isEmpty {
                        Button {
                            text = ""; focused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("清空片名")
                        .buttonStyle(.borderless)
                    }
                    Button("搜索", action: search)
                        .buttonStyle(.borderless)
                        .disabled(searching != nil || !(2...200).contains(text.trimmed.count))
                        .accessibilityIdentifier("submitCommentQuery")
                }
            } header: {
                Text("为\(session.currentEpisodeLabel)查找弹幕")
            } footer: {
                Text("点搜索后把片名发给弹弹play。选中作品后可以核对具体集数。")
            }
            if searching != nil {
                HStack {
                    ProgressView()
                    Text("正在搜索")
                    Spacer()
                    Button("取消") { searching?.cancel() }
                }
            } else if let issue {
                Section {
                    Text(issue).font(.callout).foregroundStyle(.secondary)
                    Button("重试", action: search)
                }
            } else if let results {
                if results.series.isEmpty {
                    ContentUnavailableView.search(text: submitted)
                } else {
                    Section {
                        ForEach(results.series) { series in
                            NavigationLink {
                                DanmakuEpisodes(
                                    session: session, client: client, series: series, installed: installed)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(series.title)
                                    Text(
                                        [series.format.nonEmpty, "编号 \(series.id)"].compactMap { $0 }.joined(
                                            separator: " · ")
                                    )
                                    .font(.caption).foregroundStyle(.secondary)
                                }.padding(.vertical, 4)
                            }.accessibilityIdentifier("commentSeries-\(series.id)")
                        }
                    } header: {
                        Text("“\(submitted)” 的搜索结果")
                    } footer: {
                        if results.truncated { Text("服务只返回了部分结果。可以输入更完整的片名或季名。") }
                    }
                }
            }
        }
        .navigationTitle("搜索弹幕")
        .inlineTitle()
        .onDisappear { searching?.cancel() }
    }

    private func search() {
        let input = text.trimmed
        guard searching == nil, (2...200).contains(input.count) else { return }
        focused = false
        submitted = input
        issue = nil
        results = nil
        searching = Task {
            defer { searching = nil }
            do {
                let response = try await client.search(input)
                try Task.checkCancellation()
                results = response
            } catch { if !Task.isCancelled { issue = readableError(error) } }
        }
    }
}

private struct DanmakuEpisodes: View {
    let session: PlaybackSession
    let client: DandanPlay
    let series: DandanPlay.Series
    let installed: () -> Void
    @Environment(AppModel.self) private var app
    @AppStorage("rememberText") private var remember = true
    @State private var entries: [DandanPlay.Episode]?
    @State private var query = ""
    @State private var revision = 0
    @State private var failure: String?
    @State private var choice: DandanPlay.Episode?
    @State private var issue: String?
    @State private var transfer: Task<Void, Never>?
    private var keep: Bool { remember && !session.queue.isTest }

    var body: some View {
        Group {
            if let entries {
                if entries.isEmpty {
                    ContentUnavailableView("暂时没有剧集", systemImage: "text.bubble", description: Text("请返回并换一部作品。"))
                } else if entries.count > 8 {
                    list(entries)
                        .searchable(
                            text: $query, placement: .appSearch, prompt: "筛选集数或标题")
                } else {
                    list(entries)
                }
            } else if let failure {
                LoadProblem(message: failure) { revision += 1 }
            } else {
                ProgressView("正在读取集数")
            }
        }
        .navigationTitle(series.title)
        .inlineTitle()
        .task(id: revision) {
            guard entries == nil else { return }
            failure = nil
            do {
                let items = try await client.episodes(for: series.id)
                try Task.checkCancellation()
                entries = items
            } catch { if !Task.isCancelled { failure = readableError(error) } }
        }
        .disabled(transfer != nil)
        .overlay {
            if transfer != nil {
                VStack(spacing: 12) {
                    ProgressView("正在加载弹幕")
                    Button("取消") { transfer?.cancel() }
                }.padding(22).glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
        }
        .onDisappear { transfer?.cancel() }
        .confirmationDialog(
            "为当前\(session.currentEpisodeLabel)加载弹幕？",
            isPresented: Binding(
                get: { choice != nil }, set: { if !$0 { choice = nil } }
            ), titleVisibility: .visible, presenting: choice
        ) { episode in
            Button(session.overlays.bullets == nil ? "加载弹幕" : "替换本集弹幕") { load(episode) }
            Button("取消", role: .cancel) {}
        } message: { episode in
            let action = keep ? "按集保留本机副本。" : "仅用于本次播放。"
            Text("《\(series.title)》 · \(episode.title)\n\(action)")
        }
        .statusMessage($issue)
    }

    private func list(_ entries: [DandanPlay.Episode]) -> some View {
        let suggested = DandanPlay.Episode.suggested(session.track.number, in: entries)
        let key = query.trimmed
        let filtered = entries.filter { row in
            if key.isEmpty { return row.id != suggested?.id }
            return row.number.localizedCaseInsensitiveContains(key)
                || row.title.localizedCaseInsensitiveContains(key)
        }
        return List {
            if let suggested, key.isEmpty {
                Section {
                    row(suggested)
                } header: {
                    Text("集号相同 · 请核对标题")
                }
            }
            if !filtered.isEmpty {
                Section(key.isEmpty && suggested != nil ? "其他剧集" : "剧集") {
                    ForEach(filtered) { item in row(item) }
                }
            } else if !key.isEmpty {
                ContentUnavailableView.search(text: key)
            }
        }
    }

    private func row(_ episode: DandanPlay.Episode) -> some View {
        Button {
            choice = episode
        } label: {
            HStack(spacing: 14) {
                if !episode.number.isEmpty, episode.number != episode.title {
                    Text(episode.number).font(.subheadline.monospacedDigit().weight(.medium))
                        .frame(minWidth: 36).foregroundStyle(.tint)
                }
                Text(episode.title).foregroundStyle(.primary)
                Spacer(minLength: 2)
                Image(systemName: "text.bubble").foregroundStyle(.secondary)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("commentEpisode-\(episode.id)")
    }

    private func load(_ episode: DandanPlay.Episode) {
        guard transfer == nil, app.services.comments === client else { return }
        transfer = Task {
            defer { transfer = nil }
            do {
                try await session.overlays.importComments(service: client, episodeID: episode.id, remember: keep)
                guard !Task.isCancelled else { return }
                installed()
            } catch { if !Task.isCancelled { issue = readableError(error) } }
        }
    }
}
