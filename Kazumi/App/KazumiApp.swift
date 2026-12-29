import KazumiCore
import SwiftUI

@main
struct KazumiApp: App {
    @UIApplicationDelegateAdaptor(DownloadBridge.self) private var backgroundDownloads

    var body: some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            if LocalFiles.hostsUnitTests {
                Color.clear
            } else {
                KazumiRoot().defaultAppStorage(.kazumi)
            }
            #else
            KazumiRoot()
            #endif
        }
    }
}

private struct KazumiRoot: View {
    #if DEBUG && targetEnvironment(simulator)
    @State private var startedAdaptiveFixture = false
    #endif
    @State private var model: AppModel = {
        #if DEBUG && targetEnvironment(simulator)
        if PlaybackFixture.active { return PlaybackFixture.makeApp() }
        #endif
        return AppModel()
    }()
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("accent") private var accent: Accent = .ocean

    var body: some View {
        Group {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-diagnostics") {
                NavigationStack { PlaybackDiagnostics() }
            } else if PlaybackFixture.active,
                ProcessInfo.processInfo.arguments.contains("-fixtureAdaptivePlayback"),
                !startedAdaptiveFixture
            {
                // On a cold simulator XCTest can attach after the first stall and recovery.
                Button("开始换线测试") { startedAdaptiveFixture = true }
                    .accessibilityIdentifier("startAdaptivePlayback")
            } else {
                AppShell()
            }
            #else
            AppShell()
            #endif
        }
        .environment(model)
        .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
        .environment(\.kazumiTint, accent.color)
        .tint(accent.color)
        .onOpenURL { model.receive($0) }
    }
}

struct AppShell: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.tab) {
            Tab("首页", systemImage: "house", value: MainTab.home) { BrowseStack { HomeView() } }
            Tab("媒体库", systemImage: "square.stack", value: MainTab.library) {
                BrowseStack(tab: .library) { LibraryView() }
            }
            Tab("时间表", systemImage: "calendar", value: MainTab.schedule) {
                BrowseStack(tab: .schedule) {
                    ScheduleView(watchingOnly: app.scheduleStartsWatching).id(app.scheduleGeneration)
                }
            }
            Tab("搜索", systemImage: "magnifyingglass", value: MainTab.search, role: .search) {
                BrowseStack(tab: .search) { SearchView() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewSidebarFooter { LibrarySidebar(app: app) }
        .tabViewSidebarBottomBar { SidebarContinuation(app: app) }
        .tabBarMinimizeBehavior(.never)
        .dropDestination(for: IncomingMovie.self, isEnabled: app.playback == nil && app.sheet == nil) { items, _ in
            app.receiveMovies(items)
        }
        .overlay {
            if let lookup = app.sourceLookup { SourceLookupProgress(lookup: lookup) }
        }
        .safeAreaInset(edge: .top, spacing: 0) { PublicNetworkNotice() }
        .overlay { LaunchTransition() }
        .sheet(item: $app.sheet, onDismiss: app.sheetClosed) { route in
            NavigationStack {
                Group {
                    switch route {
                    case .incoming(let batch): MovieImportOptions(batch: batch)
                    case .settings: SettingsView()
                    case .organize(let show): PersonalMediaEditor(show: show)
                    case .reminder(let show): ReminderEditor(show: show)
                    case .reminderList: ReminderList()
                    case .open: OpenMediaView(choose: app.start)
                    case .sources(let request): SourcePicker(request: request, choose: app.start)
                    case .downloads(let queue): DownloadSelection(queue: queue)
                    case .rules: RuleManager()
                    case .backup: BackupView()
                    }
                }
                .toolbar { CloseButton() }
            }
            .appSheetSizing(route)
            .presentationDragIndicator(.visible)
            .presentationDetents(route.detents)
        }
        .fullScreenCover(item: $app.playback, onDismiss: app.presentReceivedVideos) { queue in
            PlayerView(queue: queue)
        }
        #if DEBUG && targetEnvironment(simulator)
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-UITesting") else { return }
            if PlaybackFixture.active { PlaybackFixture.prepare(app); return }
            if ProcessInfo.processInfo.arguments.contains("-fixtureMatroska"),
                let clip = Bundle.main.url(forResource: "Dusk", withExtension: "mp4")
            {
                do {
                    let movie = try await MatroskaFixture.make(video: clip, folder: LocalFiles.root)
                    app.receive(movie)
                } catch { app.notice = readableError(error) }
                return
            }
            if ProcessInfo.processInfo.arguments.contains("-fixtureOpenDocument"),
                let movie = Bundle.main.url(forResource: "Dusk", withExtension: "mp4")
            {
                app.receive(movie)
            }
            guard let value = UserDefaults.standard.string(forKey: "TestIntent"),
                let action = ShortcutRequests.Action(rawValue: value)
            else { return }
            switch action {
            case .local: _ = try? await LocalMediaIntent().perform()
            case .resume: _ = try? await ResumeViewingIntent().perform()
            case .schedule: _ = try? await TodaysAnimeIntent().perform()
            case .todayWatching: _ = try? await TodaysWatchingIntent().perform()
            }
        }
        #endif
        .task {
            await app.services.restore(); await app.reminders.refresh()
        }
        .onChange(of: app.reminders.opened, initial: true) { _, _ in app.openReminderIfReady() }
        .onChange(of: app.shortcuts.pending?.id, initial: true) { _, _ in app.handleShortcut() }
        .onChange(of: app.sheet?.id) { _, _ in
            app.openReminderIfReady(); app.handleShortcut()
        }
        .onChange(of: app.playback?.id) { _, _ in
            app.openReminderIfReady(); app.handleShortcut()
        }
        .onChange(of: app.resolving) { _, _ in
            app.openReminderIfReady(); app.handleShortcut(); app.presentReceivedVideos()
        }
        .onChange(of: app.notice) { _, _ in
            app.handleShortcut(); app.presentReceivedVideos()
        }
        .onChange(of: phase) { _, phase in
            if phase == .background { app.persist() }
            if phase == .active {
                Task {
                    await app.services.restore(); await app.reminders.refresh()
                }
            }
        }
        .statusMessage($app.notice)
    }
}

private extension AppSheet {
    var detents: Set<PresentationDetent> {
        if case .reminder = self { return [.medium, .large] }
        return [.large]
    }
}

private extension View {
    @ViewBuilder func appSheetSizing(_ route: AppSheet) -> some View {
        // Keep a single sizing policy as an iPad window crosses size classes.
        // Switching to automatic can leave the shorter sheet in place on return.
        if case .open = route, UIDevice.current.userInterfaceIdiom == .pad {
            presentationSizing(ImportSheetSizing())
        } else {
            self
        }
    }
}

private struct ImportSheetSizing: PresentationSizing {
    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        // Keep the native form width. Reserve one more row and the import bar,
        // letting the system clamp the height to the current window.
        let form = FormPresentationSizing.form.proposedSize(for: root, context: context)
        return .init(width: form.width, height: form.height.map { $0 + 136 })
    }
}

struct BrowseStack<Content: View>: View {
    var tab: MainTab = .home
    @State private var searchPath: [Destination] = []
    @ViewBuilder let content: () -> Content
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        @Bindable var app = app
        let path: Binding<[Destination]> =
            switch tab {
            case .home: $app.homePath
            case .library: $app.libraryPath
            case .schedule: $app.schedulePath
            case .search: $searchPath
            }
        NavigationStack(path: path) {
            content()
                .navigationDestination(for: Destination.self) { place in
                    switch place {
                    case .show(let show): DetailView(show)
                    case .artwork(let show, let origin):
                        if reduceMotion {
                            DetailView(show)
                        } else {
                            DetailView(show)
                                .navigationTransition(.zoom(sourceID: show.id, in: origin))
                        }
                    case .homeLayout: HomeCustomization()
                    case .gallery(let feed): CatalogGallery(feed: feed)
                    case .charts: ChartsView()
                    case .collection(let title, let shows, let captions):
                        ScrollView {
                            PosterWall(shows: shows, subtitle: { captions[$0.id] }).padding(.vertical, 12)
                        }.navigationTitle(title)
                    case .history: HistoryView()
                    case .storage: MediaStorageView()
                    case .group(let title):
                        let list = app.library.collected.filter { $0.groups.contains(title) }.map(\.show)
                        ScrollView {
                            if list.isEmpty {
                                ContentUnavailableView(
                                    "片单里还没有番剧", systemImage: "rectangle.stack", description: Text("长按海报，选择“加入片单”。"))
                            } else {
                                PosterWall(shows: list).padding(.vertical, 12)
                            }
                        }.navigationTitle(title)
                    }
                }
        }
    }
}
