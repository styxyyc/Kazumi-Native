import SwiftUI
import KazumiCore

struct FolderReview: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.kazumiTint) private var tint
    @AppStorage("rememberText") private var remember = true
    @State private var selection: FolderSelection
    @State private var name: String
    @State private var showID: Int?
    @State private var includeText = true
    @State private var importing = MovieImport()
    @State private var issue: String?

    init(folder: MovieFolder, name: String) {
        _selection = State(initialValue: FolderSelection(folder))
        _name = State(initialValue: name.nonEmpty ?? folder.directory.lastPathComponent)
    }

    private var existing: LibraryEntry? { showID.flatMap { app.library.entries[$0] } }
    private var first: Int { existing?.appendNumber ?? selection.start }
    private var count: Int { selection.selected.count }
    private var entries: [MovieFolder.Entry] { selection.folder.entries }

    private func description(hasTracks: Bool, order: FolderSelection.Order) -> String {
        var text = "按文件名顺序连续编号。"
        if selection.keepNumbers {
            var available = Set(existing?.files.keys.map { $0 } ?? [])
            if let sources = existing?.links.keys { available.formUnion(sources) }
            let gaps = order.gaps(including: available)
            if let gap = gaps.first {
                text =
                    gaps.count == 1
                    ? "缺少\(gap.label)，播完第 \(gap.range.lowerBound - 1) 集会停下。"
                    : "有 \(gaps.count) 处缺集，首次缺少\(gap.label)。连播遇到缺集会停下。"
            } else {
                text = "按下方集号导入，只复制选中的文件。"
            }
        }
        if selection.movies.contains(where: { $0.pathExtension.lowercased() == "mkv" }) {
            text += MovieImport.matroskaNote
        }
        guard hasTracks else { return text }
        if !remember { return text + "如需导入字幕，请先在“设置 → 播放”中开启按集保留。" }
        return includeText && entries.contains { $0.subtitles.count > 1 && selection.selected.contains($0.movie) }
            ? text + "多份字幕可点右侧按钮选择。" : text
    }

    var body: some View {
        let available = app.library.entries.values.filter { $0.show.isPersonal }.sorted { $0.updated > $1.updated }
        let order = selection.order(from: first, occupied: Set(existing?.files.keys.map { $0 } ?? []))
        let all = count == entries.count
        let hasTracks = entries.contains { !$0.subtitles.isEmpty }
        Form {
            Section {
                if !available.isEmpty {
                    Picker("添加到", selection: $showID) {
                        Text("新作品").tag(Int?.none)
                        ForEach(available) { entry in Text(entry.show.title).tag(Optional(entry.id)) }
                    }
                    .accessibilityIdentifier("folderDestination")
                }
                if existing == nil {
                    TextField("作品名称", text: $name).accessibilityIdentifier("folderName")
                }
                if order.hasHints {
                    Toggle("保留文件名中的集号", isOn: $selection.keepNumbers)
                        .accessibilityIdentifier("folderKeepNumbers")
                }
                if existing == nil && !selection.keepNumbers {
                    Stepper("从第 \(first) 集开始", value: $selection.start, in: 1...100_000)
                        .accessibilityIdentifier("folderFirst")
                } else if !selection.keepNumbers {
                    LabeledContent("接着添加", value: "从第 \(first) 集开始")
                }
                if hasTracks && remember {
                    Toggle("导入同名字幕", isOn: $includeText)
                        .accessibilityIdentifier("folderSubtitles")
                }
                if let issue = order.issue {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .font(.subheadline).accessibilityIdentifier("folderOrderIssue")
                    if !order.occupied.isEmpty {
                        Button("跳过已有的 \(order.occupied.count) 集") {
                            selection.selected.subtract(order.occupied)
                        }.accessibilityIdentifier("folderSkipExisting")
                    }
                }
            } footer: {
                Text(description(hasTracks: hasTracks, order: order)).accessibilityIdentifier("folderOrderSummary")
            }
            Section {
                ForEach(entries) { entry in
                    movieRow(entry, number: order.numbers[entry.id], occupied: order.occupied.contains(entry.id))
                }
            } header: {
                let layout =
                    typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
                layout {
                    Text("已选 \(count) / \(entries.count)")
                    if !typeSize.isAccessibilitySize { Spacer() }
                    Button(all ? "取消全选" : "全选") {
                        selection.selected = all ? [] : Set(entries.map(\.id))
                    }
                    .accessibilityIdentifier("folderSelectAll")
                    .frame(minHeight: 44)
                }
            }
        }
        .navigationTitle("导入文件夹")
        .inlineTitle()
        .navigationBarBackButtonHidden(importing.running)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaBar(edge: .bottom) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { actions.fixedSize(horizontal: true, vertical: false) }
                VStack(spacing: 10) { actions }
            }
            .controlSize(.large)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .disabled(count == 0 || order.issue != nil || (existing == nil && name.nonEmpty == nil))
            .padding(.vertical, 12).padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .background {
                if typeSize.isAccessibilitySize {
                    Color.groupedPageBackground
                        .overlay(alignment: .top) { Divider() }
                        .ignoresSafeArea(.container, edges: .bottom)
                }
            }
        }
        .movieImportProgress(importing)
        .statusMessage($issue)
    }

    @ViewBuilder private var actions: some View {
        Button("仅入库", systemImage: "square.stack") { start(play: false) }
            #if os(macOS)
            .buttonStyle(.bordered)
            #else
            .buttonStyle(.glass)
            #endif
            .accessibilityIdentifier("folderSave")
        Button("导入并播放", systemImage: "play.fill") { start(play: true) }
            #if os(macOS)
            .buttonStyle(.borderedProminent)
            #else
            .buttonStyle(.glassProminent)
            #endif
            .accessibilityIdentifier("folderPlay")
    }

    private func movieRow(_ entry: MovieFolder.Entry, number: Int?, occupied: Bool) -> some View {
        let selected = selection.selected.contains(entry.movie)
        let track = selection.subtitles[entry.movie]
        let hasTracks = remember && includeText && !entry.subtitles.isEmpty && number != nil
        let label = number.map { "第 \($0) 集" + (occupied ? " · 已有副本" : "") } ?? (selected ? "未识别集号" : "跳过")
        return HStack(spacing: 8) {
            Button {
                selection.toggle(entry.movie)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? tint : Color.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(label)
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(entry.movie.lastPathComponent)
                            .font(.subheadline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            .truncationMode(.middle)
                        if hasTracks {
                            Text(
                                track?.lastPathComponent
                                    ?? (entry.subtitles.count > 1 ? "可选 \(entry.subtitles.count) 份字幕" : "不导入字幕")
                            )
                            .font(.caption).lineLimit(2).truncationMode(.middle).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("folderVideo-" + entry.movie.lastPathComponent)
            if hasTracks {
                Menu {
                    Picker(
                        "字幕",
                        selection: Binding(
                            get: { selection.subtitles[entry.movie] },
                            set: { selection.subtitles[entry.movie] = $0 }
                        )
                    ) {
                        Text("不导入字幕").tag(URL?.none)
                        ForEach(entry.subtitles, id: \.self) { item in
                            Text(item.lastPathComponent).tag(Optional(item))
                        }
                    }
                } label: {
                    Image(systemName: track == nil ? "captions.bubble" : "captions.bubble.fill")
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("选择\(entry.movie.lastPathComponent)的字幕")
                .accessibilityValue(track?.lastPathComponent ?? "未选择")
                .accessibilityIdentifier("folderTrack-" + entry.movie.lastPathComponent)
            }
        }
    }

    private func start(play: Bool) {
        guard !importing.running, count > 0 else { return }
        guard existing != nil || (name.nonEmpty != nil && name.count <= 300) else {
            issue = "请填写不超过 300 个字的作品名称。"
            return
        }
        let show = existing?.show ?? Show.personal(title: name, count: count)
        var plan = selection
        if !includeText || !remember { plan.subtitles = [:] }
        let order = plan.order(from: first, occupied: Set(existing?.files.keys.map { $0 } ?? []))
        if let message = order.issue { issue = message; return }
        guard let number = order.first else { return }
        importing.start(plan.movies, in: app, show: show, first: first, folder: plan) {
            if play, let item = app.library.entries[show.id],
                let list = Playlist.local(item, request: PlayRequest(item.show, number: number))
            {
                app.start(list)
            } else {
                app.sheet = nil
                app.openLibrary(.storage)
            }
        }
    }
}
