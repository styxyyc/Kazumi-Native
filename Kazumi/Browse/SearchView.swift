import KazumiCore
import SwiftUI

struct SearchView: View {
    @Environment(\.kazumiTint) private var theme
    @Environment(AppModel.self) private var app
    @Environment(\.wideLayout) private var wideLayout
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var catalogOptions = SearchOptions()
    @State private var libraryOptions = SearchOptions()
    @State private var matches: [Show] = []
    @State private var searching = false
    @State private var next: Int?
    @State private var failure: (offset: Int, message: String, reason: NetworkFailure)?
    @State private var limited = false
    @State private var localOnly = false
    @State private var cachedAt: Date?
    @State private var firstPageDate: Date?
    @State private var firstPageExpiry: Date?
    @State private var revision = 0
    @State private var handover = CatalogHandover()
    @State private var submitted = ""
    @State private var showClear = false
    @State private var searchingImage = false
    @State private var scope: Scope = .catalog
    @State private var libraryHits: [LibraryEntry] = []
    @State private var waitingForLibrary = false
    @State private var displayed: SearchKey?
    @State private var request = UUID()
    #if os(macOS)
    @Environment(MacWorkspace.self) private var workspace
    @FocusState private var searchFocused: Bool
    #endif

    private enum Scope: Hashable, CaseIterable { case catalog, library }
    private var criteria: Binding<SearchOptions> { scope == .catalog ? $catalogOptions : $libraryOptions }
    /// Capture the owner when installing the search field. iPadOS can send a final text change
    /// while it dismisses the search controller from the previous scope.
    private var searchText: Binding<String> {
        let owner = scope
        let field = criteria.keyword
        return Binding {
            field.wrappedValue
        } set: { value in
            guard scope == owner else { return }
            field.wrappedValue = value
        }
    }
    private var options: SearchOptions {
        get { criteria.wrappedValue }
        nonmutating set { criteria.wrappedValue = newValue }
    }

    private var active: Bool {
        options.keyword.nonEmpty != nil || options.tag != nil || options.year != nil || options.sort != .match
    }
    private var inset: CGFloat { wideLayout ? 28 : 20 }
    private var years: [Int] { Array(stride(from: Season().year + 1, through: 1960, by: -1)) }
    private let genres = [
        "TV", "剧场版", "OVA", "WEB", "奇幻", "科幻", "日常", "恋爱", "搞笑", "治愈", "悬疑", "冒险", "运动", "音乐", "机战",
    ]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                VStack(spacing: 10) {
                    Group {
                        if typeSize.isAccessibilitySize {
                            Menu {
                                scopePicker
                            } label: {
                                Label(scope == .catalog ? "在线番剧" : "我的媒体库", systemImage: "chevron.up.chevron.down")
                                    .font(.subheadline.bold()).frame(minHeight: 44)
                            }
                            .accessibilityLabel("搜索范围")
                            .accessibilityValue(scope == .catalog ? "在线番剧" : "我的媒体库")
                        } else {
                            scopePicker.pickerStyle(.segmented)
                                #if os(macOS)
                            .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                                #endif
                        }
                    }
                    .frame(maxWidth: 480)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, inset)
                    #if os(macOS)
                    .columnSwipe($scope, in: Scope.allCases)
                    #endif
                    filters
                }
                Group {
                    if scope == .library { localResults } else if active { searchResults } else { browse }
                }
                #if os(macOS)
                .columnSwipe($scope, in: Scope.allCases)
                #endif
            }
            .padding(.top, 8).padding(.bottom, 30)
        }
        #if os(iOS)
        .columnSwipe($scope, in: Scope.allCases)
        #endif
        .navigationTitle("搜索")
        .toolbar {
            ToolbarItem(placement: .appAction) {
                Button("以图搜番", systemImage: "text.viewfinder") { searchingImage = true }
                    .accessibilityIdentifier("searchImage")
            }
        }
        .sheet(isPresented: $searchingImage) {
            ScreenshotSearch { text in
                submitted = text
                options = SearchOptions(text)
                revision += 1
                if scope == .catalog { app.addSearch(text) }
            }
        }
        .searchable(
            text: searchText, placement: .appSearch,
            prompt: scope == .library ? "片名、文件名或片单" : "片名、原名或关键词"
        )
        #if os(macOS)
        .searchFocused($searchFocused)
        .task(id: workspace.searchFocus) {
            // The toolbar is reinstalled when returning from a detail page or changing scope.
            await Task.yield()
            if !Task.isCancelled { searchFocused = true }
        }
        #endif
        .id(scope)
        .onSubmit(of: .search) {
            guard scope == .catalog else { return }
            submitted = options.keyword.trimmed
            app.addSearch(submitted)
            if failure != nil { revision += 1 }
        }
        .scrollDismissesKeyboard(.interactively)
        .task(id: key) {
            // A navigation pop preserves all loaded pages while they remain fresh.
            let current = key
            let query = options
            let changed = displayed?.options != query || displayed?.scope != scope
            var expired = false
            if !changed, scope == .catalog, let firstPageDate {
                switch CatalogFreshness.state(firstPageDate, freshFor: 180, validUntil: firstPageExpiry) {
                case .fresh: if displayed == current { return }
                case .stale:
                    cachedAt = firstPageDate
                    // Returning from proxy settings is not a request to retry the failed page.
                    if displayed == current, failure != nil { return }
                case .expired: expired = true
                }
            } else if displayed == current {
                return
            }
            let token = UUID()
            request = token
            if changed || expired {
                next = nil
                matches = []
                limited = false
                localOnly = false
                cachedAt = nil
                firstPageDate = nil
                firstPageExpiry = nil
                displayed = nil
            }
            failure = nil
            if scope == .library {
                searching = false
                waitingForLibrary = libraryHits.isEmpty
                let snapshot = app.library
                let outcome = await Task.detached(priority: .userInitiated) { snapshot.matching(query) }.value
                guard !Task.isCancelled, current == key, token == request else { return }
                libraryHits = outcome
                waitingForLibrary = false
                displayed = current
                return
            }
            guard active else { searching = false; displayed = current; return }
            searching = true
            if submitted != query.keyword.trimmed {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            }
            if matches.isEmpty, let page = await CatalogCache.shared.search(query),
                !Task.isCancelled, current == key, token == request
            {
                matches = page.items
                limited = page.limited == true
                firstPageDate = page.date
                firstPageExpiry = page.validUntil
                next = limited ? nil : page.next
                displayed = current
                let state = CatalogFreshness.state(page.date, freshFor: 180, validUntil: page.validUntil)
                cachedAt = state == .stale ? page.date : nil
                if revision == 0 && state == .fresh {
                    searching = false
                    return
                }
            }
            guard !Task.isCancelled, current == key, token == request else { return }
            await load(current, offset: 0)
        }
        .onChange(of: app.discovery.epoch, initial: true) { _, _ in
            if scope == .catalog, active, searching || failure != nil || localOnly, handover.consume() {
                revision += 1
            }
        }
        .task(id: scope == .catalog && !active) {
            if scope == .catalog && !active { await app.discovery.load([.trends]) }
        }
        .confirmationDialog("清空搜索历史？", isPresented: $showClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                app.library.searches = []
                app.persist()
                Task { await CatalogCache.shared.clear(queriesOnly: true) }
            }
        }
    }
    private struct SearchKey: Equatable {
        let options: SearchOptions
        let revision: Int
        let scope: Scope
        let libraryRevision: Int
    }
    private var key: SearchKey {
        SearchKey(
            options: options, revision: revision, scope: scope,
            libraryRevision: scope == .library ? app.editVersion : 0)
    }

    @ViewBuilder private var localResults: some View {
        if waitingForLibrary {
            ProgressView().frame(maxWidth: .infinity, minHeight: 140)
        } else if libraryHits.isEmpty {
            ContentUnavailableView {
                Label(active ? "媒体库中没有匹配项" : "媒体库里还没有作品", systemImage: "rectangle.stack")
            } description: {
                Text(active ? "试试文件名、原名或片单名。此处只搜索本机记录。" : "打开视频、收藏或开始观看后，可以在这里搜索。")
            } actions: {
                if active {
                    Button("重置筛选和关键词") { options = SearchOptions() }
                } else {
                    Button("打开视频") { app.sheet = .open }.buttonStyle(.borderedProminent)
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                Text("我的媒体库").font(.title3.bold())
                Text("\(libraryHits.count) 部").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Label("仅本机", systemImage: "lock").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, inset)
            PosterWall(shows: libraryHits.map(\.show)) { show in
                let entry = app.library.entries[show.id]
                if let latest = entry?.latest {
                    return latest.completed ? "已看第 \(latest.episode) 集" : "看到第 \(latest.episode) 集"
                }
                if entry?.files.isEmpty == false { return show.isPersonal ? "本地文件" : "已下载" }
                return entry?.shelf?.title ?? show.year
            }
        }
    }

    @ViewBuilder private var browse: some View {
        if !app.library.searches.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("最近搜索").font(.title3.bold())
                    Spacer()
                    Button("清空") { showClear = true }.font(.subheadline)
                }
                ForEach(app.library.searches.prefix(6), id: \.self) { word in
                    HStack {
                        Button {
                            options.keyword = word
                            app.addSearch(word)
                        } label: {
                            HStack(spacing: 13) {
                                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                                Text(word).lineLimit(1)
                                Spacer()
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Button {
                            app.library.searches.removeAll { $0 == word }; app.persist()
                            Task { await CatalogCache.shared.clear(queriesOnly: true) }
                        } label: {
                            Image(systemName: "xmark").font(.caption).foregroundStyle(.secondary)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("移除\(word)")
                    }
                }
            }.padding(.horizontal, inset)
        }
        if !app.discovery.items.trends.isEmpty {
            SectionHeading(title: "大家在看").padding(.horizontal, inset)
            PosterWall(shows: app.discovery.items.trends)
        } else if let problem = app.discovery.issue([.trends]) {
            LoadProblem(message: problem) { Task { await app.discovery.retry([.trends]) } }
        } else if app.discovery.loading([.trends]) {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        } else {
            ContentUnavailableView("暂无热门作品", systemImage: "sparkles", description: Text("可以直接搜索片名。"))
        }
    }

    @ViewBuilder private var searchResults: some View {
        if let cachedAt {
            Text("缓存结果 · 更新于 \(cachedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, inset)
        }
        if limited {
            HStack {
                Text(localOnly ? "精简结果 · 仅匹配本机已有的公开片名" : "精简结果 · 仅按片名匹配")
                Spacer()
                if failure == nil {
                    Button("重新搜索") { revision += 1 }.disabled(searching)
                }
            }.font(.footnote).foregroundStyle(.secondary).padding(.horizontal, inset)
        }
        if !matches.isEmpty {
            PosterWall(shows: matches) { show in
                [show.year, show.format.nonEmpty].compactMap { $0 }.joined(separator: " · ")
            }
            .simultaneousGesture(TapGesture().onEnded { app.addSearch(options.keyword) })
            if let next, failure == nil, !searching {
                Button("加载更多") {
                    let current = key
                    Task { await load(current, offset: next) }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
        }
        if searching {
            ProgressView("正在搜索").frame(maxWidth: .infinity).padding(.top, 50)
        } else if let failure {
            if matches.isEmpty {
                LoadProblem(message: failure.message, retry: retry)
            } else {
                HStack {
                    let prefix = failure.offset == 0 ? "当前显示上次的结果。" : "下一页未加载。"
                    Text(localOnly ? failure.message : prefix + failure.message)
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("重试", action: retry).fixedSize()
                }.padding(.horizontal, inset)
            }
            if !app.discovery.offline, failure.reason.offersProxySettings(for: app.network.route) {
                CatalogProxyRecoveryLink().padding(.horizontal, inset)
            }
        } else if matches.isEmpty {
            ContentUnavailableView {
                Label("没有找到番剧", systemImage: "magnifyingglass")
            } description: {
                Text("试试原名、较短的关键词，或放宽筛选条件。")
            } actions: {
                if options.year != nil || options.tag != nil {
                    Button("重置筛选") { options = SearchOptions(options.keyword) }
                }
            }.padding(.top, 50)
        }
    }

    private var scopePicker: some View {
        Picker("搜索范围", selection: $scope) {
            Text("在线番剧").tag(Scope.catalog)
            Text("我的媒体库").tag(Scope.library)
        }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 9) {
                Menu {
                    Picker("类型", selection: criteria.tag) {
                        Text("不限类型").tag(String?.none)
                        ForEach(genres, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                } label: {
                    filterLabel(options.tag ?? "类型", selected: options.tag != nil)
                }
                Menu {
                    Picker("年份", selection: criteria.year) {
                        Text("不限年份").tag(Int?.none)
                        ForEach(years, id: \.self) { Text(String($0)).tag(Optional($0)) }
                    }
                } label: {
                    filterLabel(options.year.map(String.init) ?? "年份", selected: options.year != nil)
                }
                Menu {
                    Picker("排序", selection: criteria.sort) {
                        ForEach(SortOrder.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                } label: {
                    filterLabel(options.sort.label, selected: options.sort != .match)
                }
                if options.year != nil || options.tag != nil || options.sort != .match {
                    Button("重置") { options = SearchOptions(options.keyword) }.font(.subheadline).padding(
                        .leading, 4)
                }
            }
            #if os(macOS)
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            #endif
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, inset, for: .scrollContent)
    }
    private func filterLabel(_ title: String, selected: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Image(systemName: "chevron.down").font(.caption2.bold())
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(selected ? theme : .primary)
        .padding(.horizontal, 15).padding(.vertical, 7).frame(minHeight: 36)
        .background(selected ? theme.opacity(0.12) : Color.tileBackground, in: Capsule())
        .frame(minHeight: 44).contentShape(Rectangle())
    }

    private func results(
        _ query: SearchOptions, offset: Int, api: Bangumi
    ) async throws -> (items: [Show], next: Int?, limited: Bool) {
        #if DEBUG && targetEnvironment(simulator)
        if PlaybackFixture.usesCatalogPages {
            let items = (1...24).map { Show(id: 700000 + offset + $0, title: "搜索样本 \(offset + $0)") }
            return (items, offset < 48 ? offset + items.count : nil, false)
        }
        #endif
        let page = try await api.search(query, offset: offset)
        return (page.items, page.next, page.limited)
    }

    private func retry() {
        guard let failure, let current = displayed, current == key else { return }
        if failure.offset == 0 {
            revision += 1
        } else {
            Task { await load(current, offset: failure.offset) }
        }
    }

    private func load(_ current: SearchKey, offset: Int) async {
        guard current == key, scope == .catalog, offset == 0 || (!searching && offset == next) else { return }
        let token = UUID()
        request = token
        let query = current.options
        searching = true
        failure = nil
        let api = Bangumi.shared.scoped()
        if let epoch = api.operation?.epoch { handover = CatalogHandover(epoch) }
        defer {
            if current == key, request == token {
                searching = false
                // The request may notice a handover before SwiftUI observes it.
                if !Task.isCancelled, handover.consume() { revision += 1 }
            }
        }
        let began = Date()
        let ticket = await CatalogCache.shared.ticket()
        do {
            let response = try await results(query, offset: offset, api: api)
            try Task.checkCancellation()
            guard current == key, request == token, api.operation?.current == true else { return }
            limited = response.limited
            localOnly = false
            matches = (offset == 0 ? response.items : matches + response.items).unique()
            next = response.next
            if offset == 0 {
                cachedAt = nil
                firstPageDate = began
                firstPageExpiry = api.operation?.cacheExpiry
                let page = CachedSearch(
                    limited: limited, items: matches, next: next, date: began,
                    validUntil: api.operation?.cacheExpiry)
                await CatalogCache.shared.store(page, for: query, ticket: ticket)
                guard !Task.isCancelled, current == key, request == token else { return }
            }
        } catch {
            guard !Task.isCancelled, current == key, request == token else { return }
            let reason = NetworkFailure.classify(error)
            guard api.operation?.current == true, reason.kind != .cancelled else { return }
            if offset == 0, matches.isEmpty, query.simpleTitle, reason.transient || reason.kind == .offline {
                matches = app.discovery.items.matchingTitle(query)
                if !matches.isEmpty {
                    limited = true
                    localOnly = true
                    next = nil
                    cachedAt = nil
                    firstPageDate = nil
                    firstPageExpiry = nil
                }
            }
            if !localOnly || reason.kind != .offline {
                failure = (offset, reason.status == 407 ? reason.localizedDescription : readableError(error), reason)
            }
        }
        displayed = current
    }
}
