import KazumiCore
import SwiftUI

enum MacCollection: Hashable {
    case library, history, favorites, group(String)

    var title: String {
        switch self {
        case .library: "媒体库"
        case .history: "观看历史"
        case .favorites: "喜爱"
        case .group(let title): title
        }
    }

    func entries(in library: MediaLibrary) -> [LibraryEntry] {
        switch self {
        case .library:
            library.entries.values.filter { $0.isCollected || !$0.files.isEmpty || !$0.links.isEmpty }
        case .history:
            library.history
        case .favorites:
            library.collected.filter(\.favorite)
        case .group(let name):
            library.collected.filter { $0.groups.contains(name) }
        }
    }
}

private extension LibraryEntry {
    var activityDate: Date { latest?.updated ?? updated }
    var localCount: Int { files.count }
    var lastEpisode: Int { latest?.episode ?? 0 }
    var stateName: String { shelf?.title ?? (show.isPersonal ? "本地" : "—") }
    var activity: String {
        guard let latest else { return "未观看" }
        let number = show.episodeCount == 1 ? "" : "第 \(latest.episode) 集 · "
        return number + (latest.completed ? "已看完" : MediaTime.string(latest.elapsed))
    }
}

/// All sidebar collections have the same keyboard model and table columns.
/// The selection remains keyed by show ID when a playback update changes the order.
struct MacCollectionView: View {
    let collection: MacCollection
    @Environment(AppModel.self) private var app
    @Environment(MacWorkspace.self) private var workspace
    @Environment(\.wideLayout) private var wide
    @AppStorage("macCollectionTable") private var collectionTable = false
    @AppStorage("macHistoryTable") private var historyTable = false
    @State private var shelf: Shelf?
    @State private var tableFitsWidth = false
    @State private var selection: Int?
    @State private var order = [KeyPathComparator(\LibraryEntry.activityDate, order: .reverse)]
    @State private var query = ""
    @State private var clearHistory = false
    @State private var showToClear: Show?
    @State private var creating = false
    @State private var newGroup = ""

    private var style: Binding<Bool> { collection == .history ? $historyTable : $collectionTable }
    private var shelves: [Shelf?] { collection == .library ? [nil] + Shelf.allCases.map { Optional($0) } : [] }
    private var selected: LibraryEntry? { selection.flatMap { app.library.entries[$0] } }

    var body: some View {
        let all = collection.entries(in: app.library)
        let items = filtered(all)
        // In the library, the content belongs to the shelf filter. Only the
        // toolbar switches layouts there. A wider table always scrolls first.
        let swipeLayout = collection != .library && (!style.wrappedValue || items.isEmpty || tableFitsWidth)
        Group {
            if style.wrappedValue {
                VStack(spacing: 0) {
                    if !all.isEmpty {
                        filters(count: items.count)
                            .padding(.horizontal, 22).padding(.vertical, 12)
                        Divider()
                    }
                    if items.isEmpty {
                        empty(filtered: !all.isEmpty)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .columnSwipe($shelf, in: all.isEmpty ? [] : shelves)
                    } else {
                        table(items)
                            .onScrollGeometryChange(for: Bool.self) { geometry in
                                let width = geometry.contentSize.width
                                let insets = geometry.contentInsets
                                let available = geometry.containerSize.width - insets.leading - insets.trailing
                                return width > 0 && width <= available
                            } action: { _, fits in
                                tableFitsWidth = fits
                            }
                            .columnSwipe($shelf, in: tableFitsWidth ? shelves : [])
                    }
                }
            } else {
                switch collection {
                case .library: LibraryView()
                case .history: HistoryView()
                case .favorites, .group:
                    if all.isEmpty {
                        empty(filtered: false).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            PosterWall(shows: all.map(\.show)).padding(.vertical, 16)
                        }
                    }
                }
            }
        }
        .columnSwipe(style, in: swipeLayout ? [false, true] : [])
        .navigationTitle(collection.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Picker("视图", selection: style) {
                    Label("浏览", systemImage: collection == .history ? "list.bullet.rectangle" : "square.grid.2x2")
                        .accessibilityLabel(collection == .history ? "历史列表" : "海报视图").tag(false)
                    Label("表格", systemImage: "list.bullet").accessibilityLabel("表格视图").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().help("切换浏览与表格").fixedSize()
                .accessibilityIdentifier("macCollectionLayout")
                .columnSwipe(style, in: [false, true])
            }
            if style.wrappedValue && collection == .history {
                ToolbarItem(placement: .primaryAction) {
                    Button("清空观看历史", systemImage: "trash") { clearHistory = true }
                        .disabled(all.isEmpty).help("清空观看历史")
                }
            } else if style.wrappedValue {
                ToolbarItem(placement: .primaryAction) {
                    Button("新建片单", systemImage: "folder.badge.plus") { creating = true }
                        .help("新建片单").accessibilityIdentifier("macNewGroup")
                }
            }
        }
        .modifier(HistoryComparison(enabled: style.wrappedValue && collection == .history))
        .modifier(ClearShowProgress(show: $showToClear))
        .onChange(of: items.map(\.id)) { _, ids in
            if let selection, !ids.contains(selection) { self.selection = nil }
        }
        .alert("新建片单", isPresented: $creating) {
            TextField("片单名称", text: $newGroup)
            Button("取消", role: .cancel) { newGroup = "" }
            Button("创建") {
                let name = newGroup.trimmed
                guard canCreate else { return }
                app.library.groups.append(name)
                app.persist()
                newGroup = ""
                app.openLibrary(.group(name))
            }.disabled(!canCreate)
        } message: {
            Text("右键点按海报或表格中的作品，选择“加入片单”。")
        }
        .confirmationDialog(
            "清除所有观看进度？收藏和视频文件将保留。", isPresented: $clearHistory,
            titleVisibility: .visible
        ) {
            Button("清空观看历史", role: .destructive) {
                app.library.clearHistory(); app.persist()
            }
        }
    }

    private var canCreate: Bool {
        let name = newGroup.trimmed
        return !name.isEmpty && name.count <= 50 && !app.library.groups.contains(name)
    }

    private func filtered(_ entries: [LibraryEntry]) -> [LibraryEntry] {
        let needle = query.trimmed
        return entries.filter { entry in
            guard shelf == nil || shelf == entry.shelf else { return false }
            return needle.isEmpty || entry.show.title.localizedStandardContains(needle)
                || entry.show.differentTitle?.localizedStandardContains(needle) == true
                || entry.files.values.contains { $0.displayName.localizedStandardContains(needle) }
        }.sorted(using: order)
    }

    private func filters(count: Int) -> some View {
        HStack(spacing: 12) {
            if collection == .library {
                Picker("追番状态", selection: $shelf) {
                    Text("全部").tag(Shelf?.none)
                    ForEach(Shelf.allCases) { value in Text(value.title).tag(Optional(value)) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .accessibilityIdentifier("macCollectionFilter")
                .columnSwipe($shelf, in: shelves)
            }
            if wide || collection != .library {
                Text("\(count) 部").foregroundStyle(.secondary).font(.callout.monospacedDigit())
            }
            Spacer(minLength: 2)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("筛选作品", text: $query).textFieldStyle(.plain)
                    .accessibilityIdentifier("macCollectionSearch")
                if !query.isEmpty {
                    Button("清除筛选", systemImage: "xmark.circle.fill") { query = "" }
                        .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 9).frame(minWidth: 97, idealWidth: 165, maxWidth: 218, minHeight: 26)
            .background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 8))
        }
    }

    private func table(_ items: [LibraryEntry]) -> some View {
        Table(items, selection: $selection, sortOrder: $order) {
            TableColumn("作品", value: \.show.title) { item in
                HStack(spacing: 10) {
                    Group {
                        if let file = item.previewFile, item.show.posterURL == nil {
                            EpisodeStill(file: file)
                        } else {
                            Artwork(url: item.show.posterURL, pixels: 150, alignment: .top)
                        }
                    }
                    .frame(width: 32, height: 43).clipShape(.rect(cornerRadius: 5))
                    Text(item.show.title).fontWeight(.medium).lineLimit(1).help(item.show.title)
                }.padding(.vertical, 4)
            }.width(min: 130, ideal: 260)
            if wide {
                TableColumn("状态", value: \.stateName).width(min: 54, ideal: 72, max: 112)
            }
            TableColumn("观看进度", value: \.lastEpisode) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.activity).monospacedDigit().lineLimit(1)
                    if let mark = item.latest {
                        if mark.completed || mark.episode != item.nextEpisode {
                            Text(item.playbackActionTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        } else if mark.fraction > 0 {
                            ProgressView(value: mark.fraction).controlSize(.small).frame(maxWidth: 108)
                        }
                    }
                }
            }.width(min: 100, ideal: 133, max: 200)
            if wide {
                TableColumn("本地", value: \.localCount) { item in
                    Text(item.files.isEmpty ? "—" : "\(item.files.count) 集")
                }.width(min: 48, ideal: 65, max: 90)
            }
            TableColumn("最近观看", value: \.activityDate) { item in
                if let mark = item.latest {
                    Text(.currentDate, format: Date.AnchoredRelativeFormatStyle(anchor: mark.updated))
                        .foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text("—").foregroundStyle(.tertiary)
                }
            }.width(min: 74, ideal: 103, max: 155)
            TableColumn("") { item in
                let action = item.playbackActionTitle
                Button(action, systemImage: "play.circle.fill") { app.play(item.show) }
                    .font(.title2).labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help(action)
                    .accessibilityLabel("\(item.show.title)，\(action)")
                    .accessibilityIdentifier("macPlay-\(item.id)")
            }.width(34)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .contextMenu(forSelectionType: Int.self) { ids in
            if let id = ids.first, let item = app.library.entries[id] {
                Button("查看详情", systemImage: "info.circle") { details(item) }
                Button(item.playbackActionTitle, systemImage: "play.fill") { app.play(item.show) }
                ShowMenu(show: item.show, includePlay: false)
                if collection == .history {
                    Divider()
                    Button("清除本作进度", systemImage: "trash", role: .destructive) {
                        showToClear = item.show
                    }
                }
            }
        } primaryAction: { ids in
            if let id = ids.first, let item = app.library.entries[id] { details(item) }
        }
        .onKeyPress(.return) {
            guard let selected else { return .ignored }
            details(selected)
            return .handled
        }
    }

    private func details(_ item: LibraryEntry) {
        switch app.tab {
        case .library: app.libraryPath.append(.show(item.show))
        case .home: workspace.homePath.append(.show(item.show))
        case .schedule: app.schedulePath.append(.show(item.show))
        case .search: workspace.searchPath.append(.show(item.show))
        }
    }

    private func empty(filtered: Bool) -> some View {
        let title =
            switch collection {
            case .library: "媒体库里还没有作品"
            case .history: "暂无观看历史"
            case .favorites: "还没有喜爱的番剧"
            case .group: "片单里还没有作品"
            }
        return ContentUnavailableView {
            Label(filtered ? "未找到符合条件的作品" : title, systemImage: filtered ? "magnifyingglass" : "rectangle.stack")
        } description: {
            Text(filtered ? "试试其他关键词或追番状态。" : "拖入视频，或右键点按海报添加喜爱和片单。")
        } actions: {
            if filtered {
                Button("清除筛选") {
                    shelf = nil; query = ""
                }
            } else {
                Button("打开视频…") { workspace.choosingFiles = true }.buttonStyle(.borderedProminent)
                Button("浏览番剧") { workspace.show(.home) }
            }
        }
    }
}
