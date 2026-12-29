import KazumiCore
import SwiftUI

private enum LibrarySection: Hashable {
    case home, search, schedule, library, history, local, favorites
    case group(String)
}

struct MacLibraryWindow: View {
    @Bindable var workspace: MacWorkspace
    @Environment(\.openWindow) private var openWindow
    @Environment(\.scenePhase) private var phase
    @State private var removingGroup: String?
    private var app: AppModel { workspace.app }
    private var canNavigate: Bool { removingGroup == nil && workspace.canOpen }

    private func handlePendingActions() {
        guard canNavigate else { return }
        workspace.handlePendingActions()
    }

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 178, ideal: 212, max: 286)
        } detail: {
            GeometryReader { geometry in
                let layout = MacBrowserLayout(geometry.size)
                navigation
                    .environment(\.macBrowserLayout, layout)
                    .environment(\.wideLayout, layout.wide)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .focusedSceneValue(\.kazumiBrowserPath, canNavigate ? workspace.browserPath : nil)
        .overlay { loading }
        .dropDestination(for: IncomingMovie.self, isEnabled: workspace.canOpen) { movies, _ in
            app.receiveMovies(movies)
        }
        .fileImporter(
            isPresented: $workspace.choosingFiles, allowedContentTypes: IncomingMovie.types,
            allowsMultipleSelection: true
        ) { result in
            do { workspace.receive(try result.get()) } catch { app.notice = readableError(error) }
        }
        .fileImporter(isPresented: $workspace.choosingFolder, allowedContentTypes: [.folder]) { result in
            do { workspace.scanning = try result.get() } catch { app.notice = readableError(error) }
        }
        .task(id: workspace.scanning) {
            if let url = workspace.scanning { await workspace.scan(url) }
        }
        .sheet(item: $app.sheet, onDismiss: app.sheetClosed) { route in
            NavigationStack {
                sheet(for: route)
                    .toolbar { CloseButton { app.sheet = nil } }
            }
            .macSheet()
        }
        .statusMessage($app.notice)
        .confirmationDialog(
            "删除片单？作品和观看记录将保留。",
            isPresented: Binding(get: { removingGroup != nil }, set: { if !$0 { removingGroup = nil } }),
            titleVisibility: .visible, presenting: removingGroup
        ) { group in
            Button("删除“" + group + "”", role: .destructive) {
                if selection.wrappedValue == .group(group) { workspace.show(.library) }
                app.library.removeGroup(group)
                app.persist()
            }
        }
        .onChange(of: app.playback?.id, initial: true) { _, _ in
            // A better line in the same session must not raise the player
            // over another window while the viewer is browsing.
            if let queue = app.playback, workspace.player?.queue.id != queue.id {
                workspace.play(queue)
                openWindow(id: "player")
            }
            handlePendingActions()
        }
        .onChange(of: app.reminders.opened) { _, _ in handlePendingActions() }
        .onChange(of: app.shortcuts.pending?.id, initial: true) { _, _ in handlePendingActions() }
        .onChange(of: canNavigate) { _, _ in handlePendingActions() }
        .task(id: phase) {
            guard phase == .active else { return }
            await app.services.restore()
            await app.reminders.refresh()
            await app.tracking.whileActive()
        }
        #if DEBUG
        .task {
            if PlaybackFixture.active, app.playback == nil, app.sheet == nil { PlaybackFixture.prepare(app) }
        }
        #endif
    }

    private var selection: Binding<LibrarySection?> {
        Binding {
            switch app.tab {
            case .home: .home
            case .search: .search
            case .schedule: .schedule
            case .library:
                switch app.libraryPath.first {
                case .history: .history
                case .storage: .local
                case .group(let title): .group(title)
                case .favorites: .favorites
                default: .library
                }
            }
        } set: { value in
            guard let value else { return }
            switch value {
            case .home: workspace.show(.home)
            case .schedule: workspace.show(.schedule)
            case .search: workspace.show(.search)
            case .library: workspace.show(.library)
            case .history: app.openLibrary(.history)
            case .local: app.openLibrary(.storage)
            case .favorites: app.openLibrary(.favorites)
            case .group(let title): app.openLibrary(.group(title))
            }
        }
    }

    private var sidebar: some View {
        List(selection: selection) {
            Section {
                Label("首页", systemImage: "house").tag(LibrarySection.home).accessibilityIdentifier("macHome")
                Label("媒体库", systemImage: "square.stack").tag(LibrarySection.library).accessibilityIdentifier(
                    "macLibrary")
                Label("时间表", systemImage: "calendar").tag(LibrarySection.schedule).accessibilityIdentifier(
                    "macSchedule")
                Label("搜索", systemImage: "magnifyingglass").tag(LibrarySection.search).accessibilityIdentifier(
                    "macSearch")
            }
            Section("快速访问") {
                Label("喜爱", systemImage: "heart").tag(LibrarySection.favorites).accessibilityIdentifier(
                    "macFavorites")
                Label("观看历史", systemImage: "clock.arrow.circlepath").tag(LibrarySection.history)
                    .accessibilityIdentifier("macHistory")
                Label("本地媒体", systemImage: "internaldrive").tag(LibrarySection.local)
                    .badge(app.downloads.jobs.count).accessibilityIdentifier("macLocal")
            }
            if !app.library.groups.isEmpty {
                Section("片单") {
                    ForEach(app.library.groups, id: \.self) { group in
                        Label(group, systemImage: "folder").lineLimit(1).tag(LibrarySection.group(group))
                            .contextMenu {
                                Button("删除片单…", systemImage: "trash", role: .destructive) { removingGroup = group }
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .font(.system(size: 14, weight: .medium))
        .environment(\.defaultMinListRowHeight, 34)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                if app.ruleStore.loadError == nil,
                    app.ruleStore.rules.isEmpty || app.ruleSetup.busy || app.ruleSetup.message != nil
                {
                    MacInstallRulesButton(compact: true)
                }
                Button {
                    app.sheet = .ruleBrowser
                } label: {
                    Label("逐条安装规则", systemImage: "checklist")
                        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .font(.system(size: 13, weight: .medium)).buttonStyle(.plain)
                .disabled(!workspace.canOpen)
                .help("离线安装随附规则，或从当前仓库选择规则")
                .accessibilityIdentifier("macBrowseRules")
                if let session = workspace.player {
                    Button {
                        openWindow(id: "player")
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(session.show.title).lineLimit(1).fontWeight(.medium)
                                Text("显示播放器").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: session.engine.intendsPlayback ? "waveform" : "play.rectangle")
                                .foregroundStyle(.tint)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("macShowPlayer")
                }
                Divider()
                HStack {
                    SettingsLink {
                        Label("设置", systemImage: "gearshape")
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("macSettings")
                    Button {
                        workspace.choosingFolder = true
                    } label: {
                        Label("导入文件夹", systemImage: "folder.badge.plus")
                            .frame(width: 32, height: 32).contentShape(Rectangle())
                    }
                    .labelStyle(.iconOnly).accessibilityIdentifier("macImportFolder")
                    .help("导入文件夹  ⇧⌘O").disabled(!workspace.canOpen)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 14, weight: .medium))
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
    }

    private var navigation: some View {
        NavigationStack(path: workspace.browserPath) {
            Group {
                switch app.tab {
                case .home: HomeView()
                case .library:
                    if let root = workspace.libraryRoot {
                        destination(root)
                    } else {
                        MacCollectionView(collection: .library)
                    }
                case .schedule:
                    ScheduleView(watchingOnly: app.scheduleStartsWatching).id(app.scheduleGeneration)
                case .search: SearchView()
                }
            }
            .navigationDestination(for: Destination.self, destination: destination)
        }
        .id(selection.wrappedValue)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("打开视频…", systemImage: "film") { workspace.choosingFiles = true }
                    Button("导入文件夹…", systemImage: "folder.badge.plus") { workspace.choosingFolder = true }
                    Button("打开网址…", systemImage: "link") { app.sheet = .open }
                    Divider()
                    Button("播放测试片", systemImage: "play.rectangle") { workspace.preview() }
                } label: {
                    Label("打开视频", systemImage: "plus")
                        .labelStyle(.titleAndIcon)
                } primaryAction: {
                    workspace.choosingFiles = true
                }
                .help("打开视频  ⌘O").accessibilityIdentifier("macAdd")
                .disabled(!workspace.canOpen)
            }
        }
    }

    @ViewBuilder private func destination(_ place: Destination) -> some View {
        switch place {
        case .show(let show), .artwork(let show, _): DetailView(show)
        case .homeLayout: HomeCustomization()
        case .history: MacCollectionView(collection: .history)
        case .storage: MediaStorageView()
        case .favorites: MacCollectionView(collection: .favorites)
        case .chart(let chart): MacChartPage(chart: chart)
        case .group(let title): MacCollectionView(collection: .group(title))
        case .collection(let title, let shows, let captions):
            ScrollView { PosterWall(shows: shows, subtitle: { captions[$0.id] }).padding(.vertical, 16) }
                .navigationTitle(title)
        }
    }

    @ViewBuilder private func sheet(for route: AppSheet) -> some View {
        switch route {
        case .folder(let folder): FolderReview(folder: folder, name: "")
        case .incoming(let batch): MovieImportOptions(batch: batch)
        case .settings: SettingsView()
        case .organize(let show): PersonalMediaEditor(show: show)
        case .reminder(let show): ReminderEditor(show: show)
        case .reminderList: ReminderList()
        case .open: OpenMediaView(choose: app.start)
        case .sources(let request): SourcePicker(request: request, choose: app.start)
        case .downloads(let queue): DownloadSelection(queue: queue)
        case .rules: RuleManager()
        case .ruleBrowser: MacRuleBrowser()
        case .backup: BackupView()
        }
    }

    @ViewBuilder private var loading: some View {
        if let lookup = app.sourceLookup {
            SourceLookupProgress(lookup: lookup)
        } else if workspace.scanning != nil {
            ZStack {
                Color.black.opacity(0.2).ignoresSafeArea()
                VStack(spacing: 14) {
                    ProgressView("正在读取文件夹")
                    Button("取消") { workspace.scanning = nil }
                }
                .padding(30).glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
        }
    }
}

extension View {
    func macSheet() -> some View {
        frame(minWidth: 520, idealWidth: 610, minHeight: 400, idealHeight: 562)
            .formStyle(.grouped)
            .presentationSizing(.fitted)
    }
}
