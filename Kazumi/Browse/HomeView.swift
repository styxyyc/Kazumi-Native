import KazumiCore
import SwiftUI

struct HomeHighlights: Sendable {
    var recent: [HomeHighlight] = []
    var suggestions: [HomeHighlight] = []
}

private struct HomeRefresh: Equatable {
    let revision: Int
    let edits: Int
    let day: Date
    let recent: Bool
    let suggestions: Bool
    let isPlaying: Bool
}

/// Order the shelves once and avoid filling the first few positions of nearby discovery rows
/// with the same posters. The full list remains available from the section heading.
struct HomeContent {
    let continuing: [LibraryEntry]
    let covers: [Show]
    var rows: [HomeShelf] = []
    var catalog: [HomeShelf: [Show]] = [:]
    var previews: [HomeShelf: [Show]] = [:]
    var captions: [HomeShelf: [Int: String]] = [:]

    var canRotate: Bool { covers.count > 1 || previews.values.contains { $0.count > 1 } }

    init(
        visible: [HomeShelf], feed: DiscoveryItems, library: MediaLibrary, highlights: HomeHighlights,
        batch: Int = 0, day: Date = Date()
    ) {
        let rotation = HomeRotation(batch: batch)
        continuing = visible.contains(.resume) ? library.continuing : []
        covers =
            visible.contains(.showcase)
            ? rotation.featured(
                trends: feed.trends, season: feed.season, ranking: visible.contains(.ranking) ? feed.ranking : [])
            : []
        let collected = library.collected
        let local =
            visible.contains(.local)
            ? library.entries.values.filter { !$0.files.isEmpty }.sorted { $0.updated > $1.updated } : []
        var seen = Set<Int>()
        for row in visible {
            var titles: [Show] = []
            switch row {
            case .resume:
                if !continuing.isEmpty { rows.append(row) }
                seen.formUnion(continuing.prefix(3).map(\.id))
                continue
            case .showcase:
                if !covers.isEmpty { rows.append(row) }
                seen.formUnion(covers.map(\.id))
                continue
            case .recent, .suggestions:
                let items = row == .recent ? highlights.recent : highlights.suggestions
                titles = items.map(\.show)
                captions[row] = Dictionary(
                    items.map { ($0.id, $0.caption) }, uniquingKeysWith: { first, _ in first })
            case .today: titles = feed.today(BroadcastDay.today(day)).unique()
            case .following: titles = collected.filter { $0.shelf == .watching }.map(\.show)
            case .season: titles = feed.season
            case .local:
                titles = local.map(\.show)
                captions[row] = Dictionary(
                    local.map { ($0.id, "\($0.files.count) 集在本机") }, uniquingKeysWith: { a, _ in a })
            case .popular: titles = feed.trends
            case .favorites: titles = collected.filter(\.favorite).map(\.show)
            case .ranking: titles = feed.ranking
            #if os(macOS)
            case .latest:
                guard visible.last != .latest else { continue }
                titles = feed.latest ?? []
            #endif
            }
            if !titles.isEmpty {
                rows.append(row)
                catalog[row] = titles
                if row == .today || row == .season || row == .popular || row == .ranking {
                    previews[row] = rotation.preview(titles, avoiding: seen)
                }
                seen.formUnion((previews[row] ?? titles).prefix(6).map(\.id))
            }
        }
    }
}

private struct HomeRowID: Hashable {
    let row: HomeShelf
    let batch: Int
}

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.wideLayout) private var wideLayout
    @Environment(\.shortLayout) private var shortLayout
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @State private var artworkRefresh: UInt = 0
    @State private var highlights = HomeHighlights()
    #if os(iOS)
    @State private var latest = CatalogPager(.latest)
    @State private var loadedParts: Set<DiscoveryPart>?
    #endif
    @State private var day = Calendar.current.startOfDay(for: Date())

    var body: some View {
        let feed = app.discovery.items
        let visible = app.home.visible
        let favorites =
            visible.contains(.suggestions)
            && app.library.entries.values.contains {
                $0.favorite && !$0.show.isPersonal && $0.shelf != .dropped
            }
        let parts = HomeShelf.catalogParts(for: visible, hasFavorites: favorites)
        let loading = app.discovery.loading(parts)
        let issue = app.discovery.issue(parts)
        let refresh = HomeRefresh(
            revision: app.discovery.revision, edits: app.editVersion, day: day,
            recent: visible.contains(.recent), suggestions: favorites, isPlaying: app.playback != nil)
        let batch = app.home.batch
        let content = HomeContent(
            visible: visible, feed: feed, library: app.library, highlights: highlights, batch: batch, day: day)
        #if os(macOS)
        let showGrid = visible.last == .latest && feed.hasContent(.latest)
        #else
        let showGrid = app.home.latest
        #endif
        let wide = wideLayout || shortLayout
        let inset: CGFloat = wideLayout ? 28 : 20
        let width: CGFloat =
            typeSize >= .accessibility3
            ? 248 : typeSize.isAccessibilitySize ? 190 : (wideLayout ? 157 : 127)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: wideLayout ? 32 : 26) {
                if content.rows.isEmpty && loading && visible.contains(.showcase) {
                    LoadingShowcase().padding(.horizontal, inset)
                } else if loading && content.rows.isEmpty {
                    ProgressView("正在加载番剧").frame(maxWidth: .infinity, minHeight: 165)
                } else if app.discovery.offline && parts.contains(where: feed.hasContent) {
                    Label("当前离线，显示上次更新的内容", systemImage: "wifi.slash")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, inset)
                }
                if let date = feed.oldestStaleDate(parts) {
                    Label(
                        "部分内容来自缓存，最早更新于 \(date.formatted(date: .abbreviated, time: .shortened))",
                        systemImage: "clock"
                    )
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, inset)
                }
                ForEach(content.rows) { row in
                    switch row {
                    case .resume:
                        ContinueShelf(items: content.continuing, inset: inset, wide: wide)
                    case .showcase:
                        Showcase(shows: content.covers, wide: wide)
                            .id(HomeRowID(row: row, batch: batch))
                            .padding(.horizontal, inset)
                    default:
                        PosterShelf(
                            title: row.title, shows: content.catalog[row] ?? [], width: width, inset: inset,
                            captions: content.captions[row] ?? [:], preview: content.previews[row],
                            shelf: row
                        )
                        .id(HomeRowID(row: row, batch: content.previews[row] == nil ? 0 : batch))
                    }
                }
                #if os(macOS)
                if content.rows.isEmpty && !loading && !(visible.contains(.latest) && feed.hasContent(.latest)) {
                    MacLocalWelcome(issue: issue) { Task { await app.discovery.retry(parts) } }
                        .padding(.horizontal, inset)
                } else if issue != nil && !app.discovery.offline && !loading {
                    Button("部分内容未更新，点按重试", systemImage: "arrow.clockwise") {
                        Task { await app.discovery.retry(parts) }
                    }.padding(.horizontal, inset)
                }
                if showGrid {
                    SectionHeading(title: HomeShelf.latest.title, destination: .chart(.latest))
                        .padding(.horizontal, inset)
                }
                #else
                if let issue, !loading, content.rows.isEmpty {
                    LoadProblem(message: issue) { Task { await app.discovery.retry(parts) } }
                        .frame(minHeight: 280)
                } else if content.rows.isEmpty && !loading && !app.home.latest {
                    ContentUnavailableView {
                        Label(visible.isEmpty ? "首页栏目已隐藏" : "这里还没有内容", systemImage: "rectangle.stack")
                    } description: {
                        Text(visible.isEmpty ? "选择想要显示的栏目，随时可以恢复默认布局。" : "可以打开自己的视频，或在自定义首页里添加更多栏目。")
                    } actions: {
                        Button("打开视频", systemImage: "plus") { app.sheet = .open }.buttonStyle(.glass)
                    }
                    .frame(minHeight: 300)
                } else if issue != nil && !app.discovery.offline && !loading {
                    Button("部分内容未更新，点按重试", systemImage: "arrow.clockwise") {
                        Task { await app.discovery.retry(parts) }
                    }.font(.subheadline).padding(.horizontal, inset)
                }
                HStack {
                    if app.home.latest {
                        SectionHeading(title: "最新动画", destination: .gallery(.latest))
                    }
                    NavigationLink(value: Destination.homeLayout) {
                        Label("自定义首页", systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("customizeHome")
                }
                .padding(.horizontal, inset)
                #endif
            }
            .padding(.top, 6)
            .padding(.bottom, showGrid ? 14 : 32)
            if showGrid {
                #if os(macOS)
                MacCatalogGrid(chart: .latest, stream: app.discovery.stream(.latest))
                #else
                CatalogGrid(pager: latest)
                #endif
            }
        }
        .navigationTitle("Kazumi")
        .toolbar {
            #if os(macOS)
            if content.canRotate {
                ToolbarItem(placement: .appAction) {
                    Button("换一批", systemImage: "shuffle") { app.home.rotateIfNeeded(force: true) }
                        .accessibilityIdentifier("rotateHome")
                        .help("更换精选和公开片单")
                }
            }
            #else
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink(value: Destination.charts) {
                    HStack(spacing: 5) {
                        Image(systemName: "trophy")
                        if !typeSize.isAccessibilitySize { Text("排行榜").font(.subheadline.weight(.medium)) }
                    }
                }
                .accessibilityLabel("排行榜")
                .accessibilityIdentifier("homeCharts")
            }
            if content.canRotate {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("换一批", systemImage: "shuffle") { app.home.rotateIfNeeded(force: true) }
                        .accessibilityIdentifier("rotateHome")
                        .help("更换精选和公开片单")
                }
            }
            #endif
            #if os(macOS)
            ToolbarItem(placement: .appAction) {
                NavigationLink(value: Destination.homeLayout) {
                    Label("自定义首页", systemImage: "slider.horizontal.3")
                }
                .help("自定义首页").accessibilityIdentifier("customizeHome")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("刷新", systemImage: "arrow.clockwise") {
                    Task {
                        artworkRefresh &+= 1
                        if content.canRotate { app.home.rotateIfNeeded(force: true) }
                        await app.discovery.load(parts, refresh: true)
                        await updateHighlights(refresh)
                    }
                }
                .help("刷新首页  ⌘R").keyboardShortcut("r").disabled(loading || parts.isEmpty)
                .accessibilityIdentifier("macRefreshHome")
            }
            #else
            AppToolbar()
            #endif
        }
        .environment(\.artworkRefresh, artworkRefresh)
        .refreshable {
            artworkRefresh &+= 1
            if content.canRotate { app.home.rotateIfNeeded(force: true) }
            #if os(iOS)
            async let updated: Void = app.home.latest ? latest.refresh() : ()
            #endif
            await app.discovery.load(parts, refresh: true)
            await updateHighlights(refresh)
            #if os(iOS)
            await updated
            #endif
        }
        #if os(macOS)
        .onAppear { updateDay() }
        .task(id: parts) { await app.discovery.load(parts) }
        #else
        .task(id: parts) {
            // Returning to fresh shelves must preserve their scroll extent.
            // Discovery refreshes only the sections that have actually aged out.
            if loadedParts == nil { updateDay() }
            guard loadedParts != parts || parts.contains(where: { !feed.fresh($0) }) else { return }
            await app.discovery.load(parts)
            if !Task.isCancelled { loadedParts = parts }
        }
        #endif
        .task(id: refresh) { await updateHighlights(refresh) }
        .onChange(of: phase) { _, phase in
            if phase == .active {
                updateDay()
                if app.tab == .home, app.playback == nil { Task { await app.discovery.load(parts) } }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            updateDay()
            if app.tab == .home, app.playback == nil { Task { await app.discovery.load(parts) } }
        }
    }

    private func updateDay() {
        day = Calendar.current.startOfDay(for: Date())
        app.home.rotateIfNeeded()
    }

    private func updateHighlights(_ key: HomeRefresh) async {
        guard !key.isPlaying else { return }
        guard key.recent || key.suggestions, !app.library.entries.isEmpty else {
            highlights = HomeHighlights()
            return
        }
        let updated = await CatalogCache.shared.homeHighlights(
            library: app.library, feed: app.discovery.items,
            recent: key.recent, suggestions: key.suggestions)
        if !Task.isCancelled && key.edits == app.editVersion { highlights = updated }
    }
}

struct PosterShelf: View {
    let title: String
    let shows: [Show]
    var width: CGFloat = 130
    var inset: CGFloat = 20
    var captions: [Int: String] = [:]
    var preview: [Show]?
    var shelf: HomeShelf?

    private var destination: Destination {
        #if os(macOS)
        if shelf == .popular { return .chart(.popular) }
        if shelf == .ranking { return .chart(.ranking) }
        if shelf == .latest { return .chart(.latest) }
        #else
        if shelf == .popular { return .gallery(.popular) }
        if shelf == .ranking { return .gallery(.acclaimed) }
        #endif
        return .collection(title, shows, captions)
    }

    var body: some View {
        if !shows.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeading(title: title, destination: destination).padding(.horizontal, inset)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 13) {
                        ForEach((preview ?? shows).prefix(20)) { show in
                            PosterTile(show: show, subtitle: captions[show.id], inShelf: true).frame(width: width)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .contentMargins(.horizontal, inset, for: .scrollContent)
                #if os(macOS)
                .macPaging(itemWidth: width, spacing: 13, inset: inset, label: title)
                #endif
            }
        }
    }
}

struct ContinueShelf: View {
    let items: [LibraryEntry]
    let inset: CGFloat
    let wide: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var showToClear: Show?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(title: "继续观看", destination: .history).padding(.horizontal, inset)
            if let entry = items.first, items.count == 1, !textSize.isAccessibilitySize {
                only(entry).padding(.horizontal, inset)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items.prefix(20)) { entry in
                            let action = entry.playbackActionTitle
                            let episode = entry.nextEpisode
                            let mark = entry.progress[episode]
                            NavigationLink(value: Destination.show(entry.show)) {
                                VStack(alignment: .leading, spacing: 8) {
                                    ZStack(alignment: .bottomLeading) {
                                        if let file = entry.files[episode] {
                                            EpisodeStill(
                                                file: file, remote: entry.show.image ?? entry.show.thumbnail)
                                        } else {
                                            Artwork(url: entry.show.image ?? entry.show.thumbnail, pixels: 720)
                                        }
                                        LinearGradient(
                                            colors: [.clear, .black.opacity(0.7)], startPoint: .center,
                                            endPoint: .bottom)
                                        VStack(spacing: 9) {
                                            HStack {
                                                Color.clear.frame(width: 32, height: 32)
                                                Spacer()
                                                if !textSize.isAccessibilitySize {
                                                    Text(action).font(.caption.bold()).lineLimit(1)
                                                }
                                            }.foregroundStyle(.white)
                                            ProgressView(value: mark?.fraction ?? 0)
                                        }.padding(13)
                                    }
                                    .frame(height: wide ? 155 : 126)
                                    .clipShape(.rect(cornerRadius: 16))
                                    Text(entry.show.title).lineLimit(1).font(.subheadline.weight(.semibold))
                                    if textSize.isAccessibilitySize {
                                        Text(action).font(.caption.bold()).fixedSize(horizontal: false, vertical: true)
                                    }
                                    if let remaining = mark, remaining.duration > 0 {
                                        Text("还剩 " + MediaTime.string(remaining.duration - remaining.elapsed)).font(
                                            .caption
                                        ).foregroundStyle(.secondary)
                                    }
                                }
                                .frame(width: wide ? 276 : 222, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("打开作品详情")
                            .accessibilityIdentifier("continue-\(entry.id)")
                            .contextMenu { controls(entry) }
                            .overlay(alignment: .topLeading) {
                                resume(entry, action: action).offset(x: 5, y: (wide ? 155 : 126) - 65)
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, inset, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
                #if os(macOS)
                .macPaging(itemWidth: wide ? 276 : 222, spacing: 14, inset: inset, label: "继续观看")
                #endif
            }
        }
        .modifier(ClearShowProgress(show: $showToClear))
    }

    private func resume(_ entry: LibraryEntry, action: String, single: Bool = false) -> some View {
        Button {
            app.play(entry.show)
        } label: {
            Group {
                if single {
                    Image(systemName: "play.fill")
                        .font(.headline).foregroundStyle(.white)
                        .frame(width: 39, height: 39).glassEffect(.regular, in: .circle)
                        .environment(\.colorScheme, .dark)
                } else {
                    Image(systemName: "play.circle.fill").font(.system(size: 30))
                        .foregroundStyle(.white).symbolRenderingMode(.hierarchical)
                }
            }.frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.show.title)，\(action)")
        .help(action)
        .accessibilityIdentifier("resume-\(entry.id)")
    }

    private func only(_ entry: LibraryEntry) -> some View {
        let episode = entry.nextEpisode
        let action = entry.playbackActionTitle
        let mark = entry.progress[episode]
        return HStack(spacing: 0) {
            NavigationLink(value: Destination.show(entry.show)) {
                HStack(spacing: wide ? 20 : 13) {
                    ZStack {
                        if let file = entry.files[episode] {
                            EpisodeStill(file: file, remote: entry.show.image ?? entry.show.thumbnail)
                        } else {
                            Artwork(url: entry.show.image ?? entry.show.thumbnail, pixels: 680)
                        }
                        Color.black.opacity(0.16)
                    }
                    .frame(width: wide ? 204 : 128, height: wide ? 115 : 79)
                    .clipShape(.rect(cornerRadius: 15))
                    VStack(alignment: .leading, spacing: 8) {
                        Text(entry.show.title).font(.headline).lineLimit(2)
                        let time = mark.flatMap {
                            $0.duration > 0 ? "还剩 " + MediaTime.string($0.duration - $0.elapsed) : nil
                        }
                        Text(time.map { "\(action) · \($0)" } ?? action)
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .lineLimit(2).minimumScaleFactor(0.85)
                        if let mark, mark.fraction > 0 { ProgressView(value: mark.fraction) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("打开作品详情")
            .accessibilityIdentifier("continue-\(entry.id)")
            .contextMenu { controls(entry) }
            .overlay(alignment: .leading) {
                resume(entry, action: action, single: true).frame(width: wide ? 204 : 128)
            }
            NavigationLink(value: Destination.show(entry.show)) {
                Image(systemName: "chevron.right").font(.subheadline.bold())
                    .foregroundStyle(.secondary).frame(width: 44, height: 68).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("查看\(entry.show.title)详情")
        }
        .padding(.leading, 9).padding(.vertical, 9)
        .background(Color.tileBackground, in: .rect(cornerRadius: 23))
        .frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func controls(_ entry: LibraryEntry) -> some View {
        NavigationLink("番剧详情", value: Destination.show(entry.show))
        ShowMenu(show: entry.show, includePlay: false)
        Button("清除本作进度", systemImage: "trash", role: .destructive) {
            showToClear = entry.show
        }
    }
}

struct PosterWall: View {
    let shows: [Show]
    var subtitle: ((Show) -> String?)?
    #if os(macOS)
    @Environment(\.wideLayout) private var wideLayout
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let minWidth: CGFloat = typeSize.isAccessibilitySize ? 190 : wideLayout ? 142 : 111
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: minWidth), spacing: 13, alignment: .top)], alignment: .leading,
            spacing: 20
        ) {
            ForEach(shows) { show in
                PosterTile(show: show, subtitle: subtitle?(show))
            }
        }
        .padding(.horizontal, wideLayout ? 28 : 20)
    }
    #else
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.dynamicTypeSize) private var typeSize
    static func columns(size: UserInterfaceSizeClass?, typeSize: DynamicTypeSize) -> [GridItem] {
        let minWidth: CGFloat = typeSize.isAccessibilitySize ? 190 : size == .regular ? 142 : 103
        return [GridItem(.adaptive(minimum: minWidth), spacing: 13, alignment: .top)]
    }

    var body: some View {
        LazyVGrid(columns: Self.columns(size: size, typeSize: typeSize), alignment: .leading, spacing: 20) {
            ForEach(shows) { show in
                PosterTile(show: show, subtitle: subtitle?(show))
            }
        }
        .padding(.horizontal, size == .regular ? 28 : 20)
    }
    #endif
}

private struct LoadingShowcase: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 26).fill(.quaternary).frame(height: 365)
            .overlay { ProgressView("正在加载番剧") }
    }
}
