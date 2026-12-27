import KazumiCore
import SwiftUI
import UniformTypeIdentifiers

/// Keep personal identifiers, progress and files separate from the user's public catalog entry.
struct PersonalMediaEditor: View {
    let show: Show
    @Environment(AppModel.self) private var app
    @State private var name = ""
    @State private var picking = false
    @State private var removing = false
    @State private var busy = false
    @State private var importing = MovieImport()
    @State private var error: String?
    @FocusState private var editing: Bool

    private var entry: LibraryEntry? { app.library.entries[show.id] }

    var body: some View {
        Form {
            if let entry {
                Section {
                    HStack(spacing: 14) {
                        if entry.show.image != nil {
                            Poster(show: entry.show, badge: false).frame(width: 66)
                        }
                        VStack(alignment: .leading, spacing: 7) {
                            Text(entry.show.title).font(.headline).lineLimit(3).accessibilityIdentifier(
                                "personalTitle")
                            Text("\(entry.files.count) 个文件 · \(entry.links.count) 个网址")
                                .font(.subheadline).foregroundStyle(.secondary)
                            if let latest = entry.latest {
                                Text(
                                    "上次观看第 \(latest.episode) 集 · "
                                        + (latest.completed ? "已看完" : MediaTime.string(latest.elapsed))
                                )
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .accessibilityIdentifier("personalProgress")
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(.vertical, 6)
                    HStack {
                        TextField("本地名称", text: $name)
                            .accessibilityIdentifier("personalName")
                            .focused($editing).submitLabel(.done).onSubmit { rename() }
                        if editing && !name.isEmpty {
                            Button("清空名称", systemImage: "xmark.circle.fill") { name = "" }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).tint(.secondary)
                                .accessibilityIdentifier("clearPersonalName")
                        }
                        Button("保存") { rename() }
                            .buttonStyle(.borderless)
                            .disabled(name.trimmed.isEmpty || name.trimmed == entry.show.title)
                            .accessibilityIdentifier("savePersonalName")
                    }
                    Button("追加剧集", systemImage: "plus.rectangle.on.folder") {
                        editing = false
                        picking = true
                    }.accessibilityIdentifier("appendFiles")
                } footer: {
                    Text("将按文件名顺序从第 \(entry.appendNumber) 集开始添加。原文件与已有的播放进度会保留。")
                }
                Section {
                    if let link = entry.match {
                        LabeledContent("已匹配", value: "Bangumi #\(link.subjectID)")
                            .accessibilityIdentifier("personalMatched")
                        LabeledContent("第 1 集对应", value: "第 \(link.startingEpisode) 集")
                    }
                    NavigationLink {
                        CatalogMatcher(entry: entry)
                    } label: {
                        Label(
                            entry.match == nil ? "匹配番剧资料" : "重新匹配",
                            systemImage: "rectangle.and.text.magnifyingglass")
                    }.accessibilityIdentifier("findPersonalMatch")
                    if entry.match != nil {
                        Button("移除匹配", systemImage: "minus.circle", role: .destructive) { removing = true }
                            .accessibilityIdentifier("clearPersonalMatch")
                            .confirmationDialog("移除海报和分集资料？", isPresented: $removing, titleVisibility: .visible) {
                                Button("移除资料并还原名称", role: .destructive) {
                                    change { try await app.organize(show.id) { $0.clearMatch() } }
                                }
                            } message: {
                                Text("恢复名称“\(entry.match?.originalTitle ?? entry.show.title)”。文件、片单和观看进度会保留。")
                            }
                    }
                } header: {
                    Text("海报与分集资料")
                } footer: {
                    Text("使用 Bangumi 的公开资料。仅在这部本地作品中生效，独立于同名的在线条目。")
                }
            } else {
                ContentUnavailableView("找不到这部作品", systemImage: "film")
            }
        }
        .navigationTitle("整理本地媒体")
        .inlineTitle()
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: entry?.show.title, initial: true) { _, title in name = title ?? "" }
        .overlay { if busy { ProgressView("正在保存").padding(24).glassEffect(.regular, in: .rect(cornerRadius: 22)) } }
        .disabled(busy).interactiveDismissDisabled(busy)
        .movieImportProgress(importing)
        .fileImporter(
            isPresented: $picking, allowedContentTypes: IncomingMovie.types, allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                guard let entry, !urls.isEmpty else { return }
                editing = false
                importing.start(urls, in: app, show: entry.show, first: entry.appendNumber)
            case .failure(let failure): error = readableError(failure)
            }
        }
        .statusMessage($error)
    }

    private func rename() {
        guard name.trimmed != entry?.show.title else { editing = false; return }
        let value = name
        change { try await app.organize(show.id) { try $0.rename(value) } }
    }

    private func change(_ action: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        editing = false
        Task {
            defer { busy = false }
            do { try await action() } catch { self.error = readableError(error) }
        }
    }
}

private struct CatalogMatcher: View {
    let entry: LibraryEntry
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var keyword = ""
    @State private var submitted: String?
    @State private var revision = 0
    @State private var results: [Show] = []
    @State private var selected: Show?
    @State private var searching = false
    @State private var failure: String?
    @FocusState private var editing: Bool

    var body: some View {
        List {
            Section {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("输入番剧名称", text: $keyword)
                        .preserveCase().autocorrectionDisabled()
                        .submitLabel(.search).onSubmit { submit() }
                        .accessibilityIdentifier("matchQuery").focused($editing)
                    Button("搜索") { submit() }.buttonStyle(.borderless).disabled(keyword.trimmed.isEmpty)
                }
            } footer: {
                Text("只有提交时才会向 Bangumi 发送关键词。不会上传本地视频、文件名或观看历史。")
            }
            if searching {
                ProgressView("查找中").frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else if let failure {
                Text(failure).foregroundStyle(.secondary)
            } else if submitted != nil, results.isEmpty {
                Text("没有找到匹配的动画，试试其他译名。").foregroundStyle(.secondary)
            }
            ForEach(results) { candidate in
                Button {
                    selected = candidate
                } label: {
                    HStack(spacing: 14) {
                        Poster(show: candidate, badge: false).frame(width: 56)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(candidate.title).font(.headline).foregroundStyle(.primary).lineLimit(2)
                            if let alt = candidate.differentTitle {
                                Text(alt).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            MetadataLine(show: candidate)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("matchResult-\(candidate.id)")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("匹配番剧资料")
        .inlineTitle()
        .task(id: revision) {
            guard let submitted else { return }
            do {
                let page = try await Bangumi.shared.search(SearchOptions(submitted))
                try Task.checkCancellation()
                results = page.items
            } catch { if !Task.isCancelled { failure = readableError(error) } }
            if !Task.isCancelled { searching = false }
        }
        .onChange(of: keyword) { _, _ in
            if submitted != nil, keyword.trimmed != submitted {
                submitted = nil; revision += 1; results = []; failure = nil; searching = false
            }
        }
        .sheet(item: $selected) { candidate in
            MatchConfirmation(entry: entry, candidate: candidate) {
                selected = nil
                dismiss()
            }
        }
    }
    private func submit() {
        guard let value = keyword.nonEmpty else { return }
        editing = false
        if value == submitted, searching { return }
        failure = nil
        results = []
        submitted = value
        revision += 1
        searching = true
    }
}

private struct MatchConfirmation: View {
    let entry: LibraryEntry
    let candidate: Show
    let finished: () -> Void
    @Environment(AppModel.self) private var app
    @State private var first = 1
    @State private var busy = false
    @State private var failure: String?
    private var limit: Int { min(100_000, max(1, candidate.episodeCount ?? 100_000)) }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 16) {
                        Poster(show: candidate, badge: false).frame(width: 80)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(candidate.title).font(.title3.bold())
                            MetadataLine(show: candidate)
                            Text(verbatim: "Bangumi #\(candidate.id)").font(.footnote).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 6)
                }
                Section {
                    Stepper(value: $first, in: 1...limit) {
                        Text("本地第 1 集对应第 \(first) 集").monospacedDigit()
                    }.accessibilityIdentifier("matchStart")
                } footer: {
                    Text("会为“\(entry.show.title)”更新名称、海报和分集资料。超出目录的分集继续显示文件名。可随时移除匹配。")
                }
                Button {
                    confirm()
                } label: {
                    HStack {
                        Spacer()
                        if busy { ProgressView() } else { Text("确认匹配").bold() }
                        Spacer()
                    }
                }.disabled(busy).accessibilityIdentifier("applyMatch")
            }
            .navigationTitle("核对分集").inlineTitle()
            .toolbar { if !busy { CloseButton() } }
            .disabled(busy)
            .statusMessage($failure).interactiveDismissDisabled(busy)
            .onAppear {
                if let link = entry.match, link.subjectID == candidate.id {
                    first = min(limit, link.startingEpisode)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task(id: candidate.id) {
            // Fetch by public identifier while the user checks the episode offset.
            _ = try? await CatalogCache.shared.episodeMetadata(candidate.id, known: candidate)
        }
    }

    private func confirm() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                // Search results sometimes omit the synopsis and studio. Keep the preview usable offline.
                let richer = try? await Bangumi.shared.detail(candidate.id)
                try Task.checkCancellation()
                let subject = richer.flatMap { $0.id == candidate.id ? $0 : nil } ?? candidate
                try await app.organize(entry.id) { try $0.associate(subject, startingEpisode: first) }
                finished()
            } catch { failure = readableError(error) }
        }
    }
}
