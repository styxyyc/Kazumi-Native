import KazumiCore
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var app
    #if os(macOS)
    @Environment(MacWorkspace.self) private var workspace
    #endif
    @Environment(\.wideLayout) private var wideLayout
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let filters = ["全部", "喜爱"] + Shelf.allCases.map(\.title)
    @State private var filter = "全部"
    @State private var newGroup = ""
    @State private var creating = false
    @State private var removing: String?
    @State private var nameSort = false
    @State private var findingTitle = false
    @State private var titleQuery = ""
    @FocusState private var titleFocused: Bool

    var body: some View {
        let inset: CGFloat = wideLayout ? 28 : 20
        let items = app.library.collected
        let personal = app.library.entries.values.filter {
            $0.show.isPersonal && (!$0.files.isEmpty || !$0.links.isEmpty)
        }
        .sorted { $0.updated > $1.updated }.map(\.show)
        let needle = titleQuery.trimmed
        let filtered = items.filter { item in
            guard filter == "全部" || filter == item.shelf?.title || (filter == "喜爱" && item.favorite) else {
                return false
            }
            return needle.isEmpty || item.show.title.localizedStandardContains(needle)
                || item.show.differentTitle?.localizedStandardContains(needle) == true
        }
        let visible =
            nameSort
            ? filtered.sorted { $0.show.title.localizedStandardCompare($1.show.title) == .orderedAscending }
            : filtered
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                let shortcuts =
                    typeSize.isAccessibilitySize && !wideLayout
                    ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                shortcuts {
                    shortcut(
                        "观看历史", symbol: "clock.arrow.circlepath", count: app.library.history.count,
                        destination: .history)
                    shortcut(
                        "本地媒体", symbol: "arrow.down.circle",
                        count: app.library.entries.values.filter { !$0.files.isEmpty || !$0.links.isEmpty }.count,
                        destination: .storage)
                }
                #if os(macOS)
                .frame(maxWidth: .infinity, alignment: .leading)
                #else
                .frame(maxWidth: wideLayout ? 650 : .infinity, alignment: .leading)
                #endif
                .padding(.horizontal, inset)
                if !app.downloads.jobs.isEmpty {
                    NavigationLink(value: Destination.storage) {
                        Label("下载任务 · \(app.downloads.jobs.count)", systemImage: "arrow.down.circle")
                            .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    }.padding(.horizontal, inset)
                }
                if !personal.isEmpty {
                    PosterShelf(
                        title: "我的视频", shows: personal,
                        width: typeSize.isAccessibilitySize ? 230 : wideLayout ? 157 : 127, inset: inset)
                }
                if !app.library.groups.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionHeading(title: "我的片单").padding(.horizontal, inset)
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 12) {
                                ForEach(app.library.groups, id: \.self) { group in
                                    let list = items.filter { $0.groups.contains(group) }
                                    NavigationLink(value: Destination.group(group)) {
                                        HStack(spacing: 13) {
                                            if let cover = list.first {
                                                Poster(show: cover.show, badge: false).frame(width: 43)
                                            } else {
                                                Image(systemName: "rectangle.stack").font(.title2).foregroundStyle(
                                                    .tint
                                                ).frame(width: 43, height: 61)
                                            }
                                            VStack(alignment: .leading, spacing: 7) {
                                                Text(group).font(.headline).lineLimit(1)
                                                Text("\(list.count) 部").font(.caption).foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                        }.padding(12).frame(width: 206).background(
                                            Color.tileBackground, in: .rect(cornerRadius: 19))
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("删除片单", systemImage: "trash", role: .destructive) {
                                            removing = group
                                        }
                                    }
                                }
                            }
                        }.scrollIndicators(.hidden).contentMargins(.horizontal, inset, for: .scrollContent)
                            #if os(macOS)
                        .macPaging(itemWidth: 206, spacing: 12, inset: inset, label: "片单")
                            #endif
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("我的追番").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        if findingTitle {
                            Text("\(visible.count) 部").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                .accessibilityLabel("\(filter)，共 \(visible.count) 部")
                                .accessibilityIdentifier("followedTitleCount")
                        } else if !items.isEmpty {
                            Button {
                                findingTitle = true
                            } label: {
                                Image(systemName: "magnifyingglass").font(.title3)
                                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help("查找追番")
                            .accessibilityLabel("查找追番").accessibilityIdentifier("findFollowedTitle")
                        }
                        Menu {
                            Picker("排序", selection: $nameSort) {
                                Text("最近更新").tag(false)
                                Text("名称").tag(true)
                            }
                            Button("新建片单", systemImage: "folder.badge.plus") { creating = true }
                        } label: {
                            Image(systemName: "ellipsis.circle").font(.title3).dynamicTypeSize(
                                ...DynamicTypeSize.accessibility2
                            )
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        #if os(macOS)
                        .menuStyle(.button).buttonStyle(MacMenuTarget()).menuIndicator(.hidden).fixedSize()
                        #endif
                        .accessibilityLabel("片单与排序").accessibilityIdentifier("libraryOptions")
                    }.padding(.horizontal, inset)
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                ForEach(filters, id: \.self) { value in
                                    Button {
                                        filter = value
                                    } label: {
                                        Text(value).font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 16).padding(.vertical, 7).frame(minHeight: 36)
                                            .foregroundStyle(
                                                value == filter ? Color.pageBackground : .primary
                                            )
                                            .background(
                                                value == filter
                                                    ? Color.primary : Color.tileBackground,
                                                in: Capsule()
                                            )
                                            .frame(minHeight: 44).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                        .accessibilityAddTraits(value == filter ? .isSelected : [])
                                        .id(value)
                                }
                            }
                        }.scrollIndicators(.hidden).contentMargins(.horizontal, inset, for: .scrollContent)
                        .onAppear { proxy.scrollTo(filter, anchor: .center) }
                        .onChange(of: filter) { _, value in
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                proxy.scrollTo(value, anchor: .center)
                            }
                        }
                    }
                    if findingTitle {
                        titleSearch.padding(.horizontal, inset)
                    }
                }
                if visible.isEmpty && !needle.isEmpty {
                    ContentUnavailableView {
                        Label("「\(filter)」中没有匹配的片名", systemImage: "magnifyingglass")
                    } actions: {
                        Button("清除片名") { titleQuery = "" }
                    }
                    .frame(maxWidth: .infinity)
                    #if os(macOS)
                    .columnSwipe($filter, in: filters)
                    #endif
                } else if visible.isEmpty {
                    ContentUnavailableView {
                        Label(items.isEmpty ? "还没有收藏的番剧" : "没有符合条件的番剧", systemImage: "bookmark")
                    } description: {
                        #if os(macOS)
                        Text(items.isEmpty ? "点按海报上的加号加入想看，或右键点按海报加入片单。" : "换一个追番状态看看。")
                        #else
                        Text(items.isEmpty ? "轻点作品上的加号加入想看，或长按海报添加到片单。" : "换一个追番状态看看。")
                        #endif
                    } actions: {
                        if items.isEmpty {
                            Button("浏览番剧") { app.tab = .home }.buttonStyle(.borderedProminent)
                            #if os(macOS)
                            Button("打开视频") { workspace.choosingFiles = true }.disabled(!workspace.canOpen)
                            #else
                            Button("打开视频") { app.sheet = .open }
                            #endif
                        } else {
                            Button("查看全部") { filter = "全部" }
                        }
                    }
                    #if os(macOS)
                    .frame(maxWidth: .infinity)
                    .columnSwipe($filter, in: filters)
                    #endif
                    .padding(.top, 30)
                } else {
                    PosterWall(shows: visible.map(\.show)) { show in
                        let e = app.library.entries[show.id]
                        return e?.latest.map { $0.completed ? "已看第 \($0.episode) 集" : "看到第 \($0.episode) 集" } ?? e?
                            .shelf?.title ?? "已收藏"
                    }
                    #if os(macOS)
                    .columnSwipe($filter, in: filters)
                    #endif
                }
            }.padding(.top, 8).padding(.bottom, 30)
        }
        #if os(iOS)
        .columnSwipe($filter, in: filters)
        #endif
        .navigationTitle("媒体库")
        .onChange(of: findingTitle) { _, active in titleFocused = active }
        #if os(iOS)
        .toolbar { AppToolbar() }
        #endif
        .alert("新建片单", isPresented: $creating) {
            TextField("片单名称", text: $newGroup)
            Button("取消", role: .cancel) { newGroup = "" }
            Button("创建") {
                let name = newGroup.trimmed
                if !name.isEmpty, !app.library.groups.contains(name) {
                    app.library.groups.append(name); app.persist()
                }
                newGroup = ""
            }.disabled(
                newGroup.trimmed.isEmpty || newGroup.count > 50 || app.library.groups.contains(newGroup.trimmed))
        } message: {
            #if os(macOS)
            Text("右键点按海报，选择“加入片单”。")
            #else
            Text("长按海报可将作品放入片单。")
            #endif
        }
        .confirmationDialog(
            "删除片单？作品的追番状态与历史会保留。",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let removing { app.library.removeGroup(removing); app.persist() }
            }
        }
    }

    private var titleSearch: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                TextField("片名或原名", text: $titleQuery)
                    .textFieldStyle(.plain).autocorrectionDisabled().preserveCase()
                    .focused($titleFocused).submitLabel(.done)
                    .onSubmit { titleFocused = false }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("followedTitleQuery")
                if !titleQuery.isEmpty {
                    Button {
                        titleQuery = ""
                        titleFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("清空输入").help("清空输入")
                }
            }
            .padding(.leading, 12)
            .background(Color.tileBackground, in: .rect(cornerRadius: 12))
            Button {
                titleQuery = ""
                findingTitle = false
            } label: {
                Text("取消").fixedSize().frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).accessibilityIdentifier("cancelFollowedTitle")
        }
    }

    private func shortcut(_ title: String, symbol: String, count: Int, destination: Destination) -> some View {
        NavigationLink(value: destination) {
            if typeSize.isAccessibilitySize && !wideLayout {
                HStack(spacing: 10) {
                    Image(systemName: symbol).font(.title3).dynamicTypeSize(...DynamicTypeSize.accessibility2)
                        .foregroundStyle(.tint)
                    Text(title).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Text(String(count)).font(.caption.bold().monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                .padding(17).background(Color.tileBackground, in: .rect(cornerRadius: 21))
            } else {
                VStack(alignment: .leading, spacing: 17) {
                    HStack {
                        Image(systemName: symbol).font(.title2.weight(.medium)).foregroundStyle(.tint)
                        Spacer()
                        Text(String(count)).font(.headline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(title).font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    }
                }.padding(17).background(Color.tileBackground, in: .rect(cornerRadius: 21))
            }
        }.buttonStyle(.plain).accessibilityIdentifier(destination == .history ? "history" : "storage")
    }
}

struct ClearShowProgress: ViewModifier {
    @Binding var show: Show?
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.alert("清除这部作品的观看进度？", item: $show) { selected in
            Button("取消", role: .cancel) {}
            Button("清除进度", role: .destructive) {
                guard let entry = app.library.entries[selected.id], !entry.progress.isEmpty else { return }
                app.edit(entry.show) { $0.progress.removeAll() }
            }
        } message: { selected in
            Text("将清除《\(selected.title)》全部分集的观看进度。收藏和视频文件将保留。")
        }
    }
}

struct HistoryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var clearing = false
    @State private var showToClear: Show?

    var body: some View {
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        List {
            ForEach(app.library.history) { entry in
                if let recent = entry.latest {
                    let action = entry.playbackActionTitle
                    row {
                        NavigationLink(value: Destination.show(entry.show)) {
                            Poster(show: entry.show, badge: false).frame(width: 65)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(entry.show.title).font(.headline).lineLimit(2)
                                Text(
                                    "第 \(recent.episode) 集 · "
                                        + (recent.completed ? "已看完" : MediaTime.string(recent.elapsed))
                                )
                                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                Text(.currentDate, format: Date.AnchoredRelativeFormatStyle(anchor: recent.updated))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }.accessibilityIdentifier("historyDetails-\(entry.id)")
                        Button {
                            app.play(entry.show)
                        } label: {
                            VStack(spacing: 3) {
                                if !typeSize.isAccessibilitySize { Image(systemName: "play.circle.fill").font(.title) }
                                Text(action).font(.caption.weight(.semibold))
                            }
                            .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(.borderless).layoutPriority(1)
                        .accessibilityLabel("\(entry.show.title)，\(action)")
                        .accessibilityIdentifier("historyPlay-\(entry.id)")
                    }
                    .rowActions {
                        Button("清除进度") { showToClear = entry.show }.tint(.red)
                    }
                }
            }
        }
        .overlay { if app.library.history.isEmpty { ContentUnavailableView("暂无观看历史", systemImage: "clock") } }
        .navigationTitle("观看历史")
        .toolbar {
            ToolbarItem(placement: .appAction) {
                Button("清空", systemImage: "trash") { clearing = true }
                    .disabled(app.library.history.isEmpty).help("清空观看历史")
            }
        }
        .modifier(HistoryComparison())
        .modifier(ClearShowProgress(show: $showToClear))
        .confirmationDialog("清除所有观看进度？收藏和视频文件将保留。", isPresented: $clearing, titleVisibility: .visible) {
            Button("清空观看历史", role: .destructive) {
                app.library.clearHistory(); app.persist()
            }
        }
    }
}

struct MediaStorageView: View {
    @Environment(AppModel.self) private var app
    @State private var deletion: MediaCopy?
    @State private var removing = false
    @State private var error: String?

    private struct DownloadGroup: Identifiable {
        let show: Show
        let jobs: [DownloadJob]
        let pausable: Int
        let paused: Int
        var id: Int { show.id }
        var hasControls: Bool { pausable + paused > 1 }
    }

    private var downloadGroups: [DownloadGroup] {
        let jobs = app.downloads.jobs
        var groups = Dictionary(grouping: jobs, by: \.show.id)
        // Emit each show at its first job, keeping the queue order within that show.
        return jobs.compactMap { job in
            guard let group = groups.removeValue(forKey: job.show.id) else { return nil }
            return DownloadGroup(
                show: job.show, jobs: group, pausable: group.count(where: \.canPause),
                paused: group.count(where: \.canResume))
        }
    }

    var body: some View {
        let downloads = downloadGroups
        let entries = app.library.entries.values.filter { !$0.files.isEmpty || !$0.links.isEmpty }.sorted {
            $0.updated > $1.updated
        }
        List {
            if let issue = app.downloads.issue {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            if !downloads.isEmpty {
                Section {
                    ForEach(downloads) { group in
                        if group.jobs.count > 1 { downloadHeader(group) }
                        ForEach(group.jobs) { job in
                            DownloadRow(job: job, grouped: group.jobs.count > 1)
                        }
                    }
                } header: {
                    Text("下载任务")
                } footer: {
                    if downloads.contains(where: \.hasControls) {
                        Text("继续本作时，单独暂停的分集也会继续。暂停后，系统仍可能收到传输途中的数据。")
                    }
                }
            }
            Section {
                Button("打开文件或网址", systemImage: "plus.circle") { app.sheet = .open }
                if entries.contains(where: { !$0.files.isEmpty }) {
                    NavigationLink {
                        StorageManager()
                    } label: {
                        Label("管理空间", systemImage: "internaldrive")
                    }.accessibilityIdentifier("manageStorage")
                }
            } footer: {
                Text("在详情的更多菜单或播放选项中选择“选集下载”，也可以从分集菜单下载单集。移除文件仅删除应用副本，播放进度会保留。")
                if entries.contains(where: { !$0.files.isEmpty && !$0.links.isEmpty }) {
                    Text("“只播本地副本”仅将本作可用的本机文件加入本次队列，按原集号播放，缺集时停止连播。账号、字幕和弹幕等服务仍按原设置运行。")
                }
            }
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-fixtureDownloads"),
                !ProcessInfo.processInfo.arguments.contains("-fixtureSelection")
            {
                DownloadFixtureButtons()
            }
            #endif
            ForEach(entries) { entry in
                Section {
                    let numbers = entry.files.keys.sorted()
                    if !numbers.isEmpty && !entry.links.isEmpty {
                        localCopiesMenu(entry, numbers: numbers)
                    }
                    ForEach(numbers, id: \.self) { number in
                        if let file = entry.files[number] {
                            Button {
                                if let queue = Playlist.local(
                                    entry, request: PlayRequest(entry.show, number: number), selected: .file),
                                    queue.tracks[queue.initial].url.isFileURL
                                {
                                    app.start(queue)
                                } else {
                                    error = "本地副本不可用，请重新导入或下载。"
                                }
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(file.downloaded ? "第 \(number) 集" : file.displayName).foregroundStyle(
                                            .primary
                                        ).lineLimit(1)
                                        Text(entry.localFileDetails(file, episode: number))
                                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                            .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                                    }
                                } icon: {
                                    Image(systemName: file.downloaded ? "arrow.down.circle.fill" : "film")
                                }
                            }
                            .accessibilityIdentifier("localFile-\(entry.id)-\(number)")
                            .rowActions {
                                Button("删除", role: .destructive) {
                                    deletion = MediaCopy(showID: entry.id, episode: number, file: file)
                                }
                            }
                        }
                    }
                    ForEach(entry.links.keys.sorted(), id: \.self) { number in
                        if let link = entry.links[number] {
                            Button {
                                if let queue = Playlist.local(
                                    entry, request: PlayRequest(entry.show, number: number), selected: .link)
                                {
                                    app.start(queue)
                                }
                            } label: {
                                Label("第 \(number) 集  ·  " + (link.host() ?? "播放网址"), systemImage: "link")
                            }
                            .rowActions {
                                Button("移除网址", role: .destructive) {
                                    app.edit(entry.show) { $0.links[number] = nil }
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        NavigationLink(value: Destination.show(entry.show)) {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(entry.show.title).lineLimit(2)
                                Image(systemName: "chevron.right").imageScale(.small)
                            }.frame(minHeight: 44)
                        }.accessibilityIdentifier("localDetail-\(entry.id)")
                        Spacer()
                        if entry.show.isPersonal {
                            Button("整理", systemImage: "pencil") { app.sheet = .organize(entry.show) }
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("organize-\(entry.id)")
                        }
                    }
                    .buttonStyle(.borderless).textCase(nil)
                }
            }
        }
        .navigationTitle("本地媒体")
        .disabled(removing)
        .confirmationDialog(
            "删除应用中的这个视频文件？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
            titleVisibility: .visible, presenting: deletion
        ) { item in
            Button("删除", role: .destructive) {
                removing = true
                Task {
                    defer { removing = false }
                    do { try await app.removeCopies([item]) } catch { self.error = readableError(error) }
                }
            }
        } message: { item in
            Text(item.file.displayName + "。原始文件和观看进度会保留。")
        }
        .statusMessage($error)
    }

    private func localCopiesMenu(_ entry: LibraryEntry, numbers: [Int]) -> some View {
        Menu {
            ForEach(numbers, id: \.self) { number in
                Button("从第 \(number) 集开始") {
                    guard let current = app.library.entries[entry.id],
                        current.files[number] == entry.files[number],
                        let queue = Playlist.localCopies(current, request: PlayRequest(current.show, number: number))
                    else {
                        error = "第 \(number) 集的本地副本不可用，请重新导入或下载。"
                        return
                    }
                    app.start(queue)
                }
            }
        } label: {
            Label("只播本地副本", systemImage: "internaldrive")
        }
        .accessibilityLabel("只播本地副本，\(entry.show.title)")
        .accessibilityHint("选择起播集，本次队列不使用保存的播放网址")
        .accessibilityIdentifier("localCopies-\(entry.id)")
    }

    private func downloadHeader(_ group: DownloadGroup) -> some View {
        let title = VStack(alignment: .leading, spacing: 4) {
            Text(group.show.title).font(.headline).accessibilityAddTraits(.isHeader)
            if group.hasControls {
                Text("可暂停 \(group.pausable) 集 · 已暂停 \(group.paused) 集")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityIdentifier("downloadSummary-\(group.id)")
            }
        }
        let actions = HStack(spacing: 10) {
            if group.pausable > 0 {
                Button("暂停本作") {
                    app.downloads.setPaused(true, showID: group.id)
                }.accessibilityLabel("暂停《\(group.show.title)》的 \(group.pausable) 集")
                    .accessibilityIdentifier("pauseDownloads-\(group.id)")
            }
            if group.paused > 0 {
                Button("继续本作已暂停的 \(group.paused) 集") {
                    app.downloads.setPaused(false, showID: group.id)
                }.accessibilityLabel("继续《\(group.show.title)》全部已暂停的 \(group.paused) 集")
                    .accessibilityIdentifier("resumeDownloads-\(group.id)")
            }
        }.buttonStyle(.bordered)
        return ViewThatFits(in: .horizontal) {
            HStack {
                title
                Spacer()
                if group.hasControls { actions }
            }
            VStack(alignment: .leading, spacing: 8) {
                title
                if group.hasControls { actions }
            }
        }
    }
}

private extension LibraryEntry {
    func localFileDetails(_ file: SavedFile, episode: Int) -> String {
        let label = file.downloaded ? "已下载" : "第 \(episode) 集"
        let size = ByteCountFormatter.string(fromByteCount: file.bytes, countStyle: .file)
        let details = label + "  ·  " + size
        guard let mark = progress[episode] else { return details }
        if mark.completed { return details + "  ·  已看完" }
        guard mark.resume > 0 else { return details }
        return details + "  ·  看到 " + MediaTime.string(mark.resume)
    }
}
