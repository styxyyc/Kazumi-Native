import KazumiCore
import SwiftUI

struct DetailView: View {
    @Environment(\.kazumiTint) private var theme
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(macOS)
    @Environment(\.macBrowserLayout) private var layout
    #endif
    @State private var show: Show
    @State private var episodes: [Episode] = []
    @State private var numbersOnly = false
    @State private var characters: [Credit] = []
    @State private var staff: [Credit] = []
    @State private var related: [Show] = []
    @State private var loading = true
    @State private var trouble: String?
    @State private var cachedAt: Date?
    @State private var refreshing = false
    @State private var handover = CatalogHandover()
    @State private var expanded = false
    @State private var revision = 0
    @State private var showTiming = false
    @State private var progressRequest: ShowProgressReview.Request?
    @State private var hasScrolled = false
    @State private var showRating = false
    @State private var editStills = false
    @State private var stills: SeasonStills?
    @State private var stillFailure: String?
    @State private var artworkVersion = 0

    private struct ArtworkQuery: Hashable {
        let client: ObjectIdentifier?
        let show: Show
        let link: TMDBSeason?
        let version: Int
    }

    private var artworkQuery: ArtworkQuery {
        ArtworkQuery(
            client: app.services.artwork.map(ObjectIdentifier.init), show: show,
            link: app.services.links[show.id], version: artworkVersion)
    }

    init(_ initial: Show) {
        _show = State(initialValue: initial)
        if !initial.isPersonal, let count = initial.episodeCount, (1...5000).contains(count) {
            _episodes = State(initialValue: Self.ordinals(count))
            _numbersOnly = State(initialValue: true)
        }
    }

    private static func ordinals(_ total: Int) -> [Episode] {
        (1...total).map { Episode(id: -$0, number: $0) }
    }

    private var entry: LibraryEntry? { app.library.entries[show.id] }
    private var current: Int { entry?.nextEpisode ?? 1 }
    private var sourceLabel: String {
        let fallback =
            show.id > 0 && app.ruleStore.automaticMatching && !app.ruleStore.enabled.isEmpty
            ? "自动匹配视频源" : "选择视频源"
        guard let entry else { return fallback }
        let choice = app.preferredSource(entry, episode: current)
        if choice == .file, let file = entry.files[current] { return file.downloaded ? "已下载" : "本地文件" }
        if choice == .link, let url = entry.links[current] { return url.host() ?? "播放网址" }
        if let binding = entry.binding, let rule = app.ruleStore.enabled.first(where: { $0.id == binding.ruleID }) {
            return rule.name + " · 线路 \(binding.road + 1)"
        }
        return fallback
    }
    private var playRequest: PlayRequest { PlayRequest(show, number: current, episodes: episodes) }

    var body: some View {
        ScrollViewReader { scroll in detail(scroll) }
    }

    private func detail(_ scroll: ScrollViewProxy) -> some View {
        GeometryReader { geo in
            #if os(macOS)
            let wide = MacBrowserLayout.wideDetail(
                width: geo.size.width, accessibility: typeSize.isAccessibilitySize)
            #else
            let wide = geo.size.width > 760 && !typeSize.isAccessibilitySize
            #endif
            let inset: CGFloat = wide ? 32 : 20
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 25) {
                    header(wide: wide)
                    if let cachedAt {
                        Label(
                            "缓存资料 · 更新于 \(cachedAt.formatted(date: .abbreviated, time: .shortened))",
                            systemImage: "clock"
                        )
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, inset)
                    }
                    if let trouble {
                        HStack(spacing: 14) {
                            Text(trouble).font(.footnote).foregroundStyle(.secondary)
                            Spacer()
                            Button("重试") { revision += 1 }.font(.subheadline)
                        }.padding(.horizontal, inset)
                    }
                    if !show.summary.isEmpty { synopsis(wide: wide).padding(.horizontal, inset) }
                    episodeSection(wide: wide, scroll: scroll).padding(.horizontal, inset)
                    if !characters.isEmpty {
                        credits("角色与配音", list: characters).padding(.horizontal, inset)
                    }
                    if !staff.isEmpty {
                        credits("制作人员", list: staff).padding(.horizontal, inset)
                    }
                    if !related.isEmpty {
                        PosterShelf(title: "关联作品", shows: related, width: wide ? 154 : 126, inset: inset)
                    }
                    if let url = show.webURL ?? entry?.match?.webURL {
                        Link(destination: url) {
                            Label("在 Bangumi 查看", systemImage: "arrow.up.right.square")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }.padding(.horizontal, inset)
                    }
                }.padding(.bottom, 36)
            }
            .onScrollGeometryChange(for: Bool.self) {
                $0.contentOffset.y + $0.contentInsets.top > 310
            } action: { _, value in
                hasScrolled = value
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .inlineTitle()
        .navigationTitle(hasScrolled ? show.title : "")
        #if os(iOS)
        .toolbarBackground(hasScrolled ? .visible : .hidden, for: .navigationBar)
        #endif
        .toolbar {
            ToolbarItem(placement: .appAction) {
                Button(
                    entry?.favorite == true ? "取消喜爱" : "标为喜爱",
                    systemImage: entry?.favorite == true ? "heart.fill" : "heart"
                ) {
                    app.toggleFavorite(show)
                }.tint(Color.primary).accessibilityIdentifier("detailFavorite")
            }
            ToolbarItem(placement: .appAction) {
                Menu {
                    ShowMenu(show: show, includePlay: false)
                    if !show.isPersonal || entry?.binding != nil || entry?.links.isEmpty == false {
                        Button("选集下载", systemImage: "arrow.down.circle") {
                            app.play(show, episode: current, episodes: episodes, action: .chooseDownloads)
                        }.accessibilityIdentifier("detailDownloads")
                    }
                    Button("片头片尾", systemImage: "timer") { showTiming = true }
                    if !show.isPersonal {
                        if show.id > 0, let connection = app.services.davConnectionID {
                            Button("同步本作进度", systemImage: "arrow.triangle.2.circlepath") {
                                progressRequest = .init(id: connection, show: show)
                            }
                            .accessibilityIdentifier("detailSyncProgress")
                        }
                        if app.services.profile != nil {
                            Button("Bangumi 收藏与评分", systemImage: "star") { showRating = true }
                        }
                        if app.services.artwork != nil {
                            Button("分集剧照", systemImage: "photo.stack") { editStills = true }
                        }
                    }
                } label: {
                    Label("更多", systemImage: "ellipsis")
                }
                .tint(Color.primary)
                .accessibilityIdentifier("detailMore")
            }
        }
        .task(id: revision) { await load() }
        .onChange(of: app.discovery.epoch) { _, _ in
            if refreshing || trouble != nil, handover.consume() { revision += 1 }
        }
        .task(id: show.id) { app.tracking.refreshEpisodes(show.id) }
        .onChange(of: show.isPersonal ? entry?.show : nil) { _, value in
            if let value { show = value; revision += 1 }
        }
        .onChange(of: show.isPersonal ? entry?.localNumbers : nil) { _, _ in revision += 1 }
        .onChange(of: entry?.match) { _, _ in revision += 1 }
        .task(id: artworkQuery) {
            stills = nil
            stillFailure = nil
            guard let service = app.services.artwork, !show.isPersonal else { return }
            do {
                let result = try await service.stills(show, link: app.services.links[show.id])
                try Task.checkCancellation()
                stills = result
            } catch { if !Task.isCancelled { stillFailure = readableError(error) } }
        }
        .sheet(item: $progressRequest) { request in
            ShowProgressReview(request: request).privacySensitive()
        }
        .sheet(isPresented: $showRating) { RatingEditor(show: show) }
        .sheet(isPresented: $editStills) {
            SeasonEditor(show: show, current: stills, failure: stillFailure) { artworkVersion += 1 }
        }
        .sheet(isPresented: $showTiming) {
            NavigationStack { TimingEditor(show: show).toolbar { CloseButton() } }
                .presentationDetents([.medium, .large])
        }
    }

    private var primaryButton: some View {
        let request = playRequest
        let episode = request.episode(request.number)
        let resume = (entry?.progress[request.number]?.resume ?? 0) > 0
        let action = resume ? "续播" : "播放"
        let single = show.episodeCount == 1 || (episodes.count == 1 && !loading)
        let omitNumber = single && !resume && episode?.seasonPosition == nil
        let title = omitNumber ? action : action + request.episodeLabel(request.number)
        let compact = if let episode, episode.seasonPosition != nil { action + episode.label } else { title }
        return Button {
            app.play(show, episode: request.number, episodes: episodes)
        } label: {
            ViewThatFits(in: .horizontal) {
                Label(title, systemImage: "play.fill").fixedSize()
                Label(compact, systemImage: "play.fill")
            }
            .lineLimit(1).minimumScaleFactor(0.72)
            .font(.headline).foregroundStyle(Color.pageBackground)
            .padding(.horizontal, typeSize.isAccessibilitySize ? 18 : 15)
            .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 5)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color.primary, in: Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityIdentifier("playPrimary")
    }

    private var shelfButton: some View {
        Menu {
            ShelfControls(show: show)
        } label: {
            Label(entry?.shelf?.title ?? "追番", systemImage: entry?.shelf?.icon ?? "plus")
                .font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, 15).padding(.vertical, 8).frame(minHeight: 50)
        }
        #if os(macOS)
        .menuStyle(.button).buttonStyle(MacMenuTarget(width: 84, height: 50))
        .menuIndicator(.hidden).fixedSize()
        #endif
        .foregroundStyle(.primary)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityIdentifier("detailShelf")
    }

    private var sourcesButton: some View {
        let diameter: CGFloat = typeSize.isAccessibilitySize ? 68 : 50
        return Button {
            app.sheet = .sources(playRequest)
        } label: {
            Image(systemName: "rectangle.stack.badge.play").font(.title3)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .frame(width: diameter, height: diameter).contentShape(Circle())
        }
        #if os(macOS)
        .buttonStyle(.plain).help("选择或更换视频源")
        #endif
        .foregroundStyle(.primary)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("视频源")
        .accessibilityIdentifier("detailSources")
    }

    @ViewBuilder private func header(wide: Bool) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 17) {
                ArtworkBackdrop(show: show, wide: true).frame(height: 236).clipped()
                VStack(alignment: .leading, spacing: 15) {
                    Text(show.title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("detailTitle")
                    if let other = show.differentTitle {
                        Text(other).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    MetadataLine(show: show)
                    primaryButton
                    HStack(spacing: 16) {
                        shelfButton
                        sourcesButton
                    }
                }.padding(.horizontal, 20)
            }
        } else {
            artworkHeader(wide: wide)
        }
    }

    private func artworkHeader(wide: Bool) -> some View {
        ZStack(alignment: .bottomLeading) {
            ArtworkBackdrop(show: show, wide: wide)
                .overlay(.black.opacity(wide ? 0.20 : 0.05))
                .overlay(alignment: .bottom) {
                    let background = Color.pageBackground
                    LinearGradient(
                        stops: [
                            .init(color: background.opacity(0), location: 0),
                            .init(color: background.opacity(0.08), location: 0.15),
                            .init(color: background.opacity(0.74), location: 0.55),
                            .init(color: background, location: 0.94),
                        ], startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: wide ? 136 : 117)
                }
            VStack(alignment: .leading, spacing: wide ? 34 : 40) {
                HStack(alignment: .bottom, spacing: wide ? 25 : 15) {
                    if show.image != nil {
                        Poster(show: show, badge: false)
                            .frame(width: wide ? 150 : 87)
                            .shadow(color: .black.opacity(0.34), radius: 14, y: 8)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        Text(show.title).font(wide ? .largeTitle.bold() : .title2.bold()).lineLimit(3)
                            .minimumScaleFactor(0.8).accessibilityIdentifier("detailTitle")
                        if let other = show.differentTitle {
                            Text(other).font(.subheadline).lineLimit(2).foregroundStyle(.white.opacity(0.82))
                        }
                        MetadataLine(show: show, onDark: true)
                        if wide, let studio = show.studio {
                            Text(studio).font(.subheadline).foregroundStyle(.white.opacity(0.84))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.52), radius: 7, y: 1)
                }
                HStack(spacing: 12) {
                    primaryButton
                    shelfButton
                    sourcesButton
                }
                .frame(maxWidth: wide ? 530 : .infinity)
                .foregroundStyle(.primary)
            }
            .padding(.horizontal, wide ? 32 : 20).padding(.bottom, wide ? 12 : 5)
            #if os(macOS)
            .padding(.top, wide ? 52 : 76)
            #else
            .padding(.top, wide ? 92 : 200)
            #endif
        }
        #if os(macOS)
        .frame(minHeight: layout.detailHeight(wide: wide))
        #else
        .frame(minHeight: wide ? 390 : 415)
        #endif
    }

    @ViewBuilder private func synopsis(wide: Bool) -> some View {
        if !show.summary.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    let layout =
                        wide
                        ? AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 16))
                        : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                    layout {
                        Text(show.summary).lineLimit(expanded ? nil : (wide ? 2 : 3)).font(.subheadline)
                            .lineSpacing(4).multilineTextAlignment(.leading)
                        if show.summary.count > 60 {
                            Text(expanded ? "收起" : "展开简介").foregroundStyle(theme).font(.footnote.bold())
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if expanded {
                    Text(
                        [
                            show.studio, show.date.nonEmpty, show.rank.flatMap { $0 > 0 ? "排名 #\($0)" : nil },
                            show.votes.map { "\($0) 人评分" },
                        ]
                        .compactMap { $0 }.joined(separator: "  ·  ")
                    )
                    .font(.footnote).foregroundStyle(.secondary)
                    if !show.tags.isEmpty {
                        Text(show.tags.prefix(8).joined(separator: "  ·  ")).font(.footnote).foregroundStyle(
                            .secondary)
                    }
                }
            }
        }
    }

    private func episodeSection(wide: Bool, scroll: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let group =
                typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
            group {
                HStack {
                    Text("剧集").font(.title3.bold())
                    if !episodes.isEmpty {
                        Text("\(episodes.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                if !typeSize.isAccessibilitySize { Spacer() }
                Button {
                    app.sheet = .sources(playRequest)
                } label: {
                    HStack(spacing: 5) {
                        Text(sourceLabel).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }.font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                }
                #if os(macOS)
                .buttonStyle(.plain).foregroundStyle(theme).help("选择或更换视频源")
                #endif
                .accessibilityIdentifier("sourceMenu")
            }
            if !episodes.isEmpty {
                if numbersOnly {
                    Text(loading ? "已按条目集数列出，正在加载分集资料。" : "仅按公布的集数列出，实际可播集数以视频源为准。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                EpisodeRows(
                    show: show, episodes: episodes, preferred: current, scroll: scroll,
                    stills: stills?.images ?? [:], wide: wide)
            } else if loading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 100)
            } else {
                Text("暂无正片目录，仍可从视频源选择分集或添加自己的视频。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func credits(_ name: String, list: [Credit]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(name).font(.title3.bold())
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(list.prefix(40)) { item in
                        if let url = item.link {
                            Link(destination: url) {
                                VStack(spacing: 6) {
                                    Artwork(
                                        url: item.avatar, pixels: 260, alignment: .top, symbol: "person.crop.circle"
                                    )
                                    .frame(width: 72, height: 72).clipShape(Circle()).padding(.bottom, 2)
                                    Text(item.name).font(.caption.bold()).lineLimit(1)
                                    Text(item.job).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }.frame(width: 94)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.scrollIndicators(.hidden)
        }
    }

    private func load() async {
        loading = true
        trouble = nil
        cachedAt = nil
        refreshing = true
        let key = revision
        handover = CatalogHandover()
        defer {
            if revision == key {
                refreshing = false
                loading = false
                if !Task.isCancelled, handover.consume() { revision += 1 }
            }
        }
        let id = show.id
        #if DEBUG && targetEnvironment(simulator)
        if PlaybackFixture.usesCatalogPages && show.title.hasPrefix(PlaybackFixture.title + " ") {
            if id == PlaybackFixture.scheduledShow.id {
                episodes = PlaybackFixture.scheduledEpisodes
                numbersOnly = false
            }
            loading = false
            return
        }
        #endif
        if show.isPersonal {
            loading = false
            guard let entry else { episodes = []; return }
            show = entry.show
            episodes = entry.localEpisodes()
            if let catalogID = entry.match?.subjectID {
                let cache = await CatalogCache.shared.detail(catalogID)
                guard !Task.isCancelled, key == revision else { return }
                if let cache {
                    episodes = entry.localEpisodes(catalog: cache.episodes)
                    if CatalogFreshness.state(cache.date, validUntil: cache.validUntil) == .stale {
                        cachedAt = cache.date
                    }
                }
                do {
                    let catalog = try await CatalogCache.shared.episodeMetadata(catalogID)
                    try Task.checkCancellation()
                    guard key == revision, !catalog.isEmpty else { return }
                    cachedAt = nil
                    episodes = entry.localEpisodes(catalog: catalog)
                } catch {
                    if key == revision, cache == nil, !Task.isCancelled { trouble = "分集简介暂时不可用，可以照常播放本地视频。" }
                }
            }
            return
        }
        let cache = CatalogCache.shared
        let ticket = await cache.ticket()
        let cached = await cache.detail(id)
        guard !Task.isCancelled, revision == key else { return }
        if let cached {
            show = cached.show
            if !cached.episodes.isEmpty { episodes = cached.episodes; numbersOnly = false }
            characters = cached.cast ?? []
            staff = cached.staff ?? []
            related = cached.related ?? []
            loading = numbersOnly
            let fresh = CatalogFreshness.state(cached.date, validUntil: cached.validUntil) == .fresh
            let creditsFresh = cached.supplementalState() == .fresh
            if fresh && creditsFresh && revision == 0 && !cached.episodes.isEmpty && cached.cast != nil
                && cached.staff != nil && cached.related != nil
            {
                return
            }
            if !fresh || !creditsFresh { cachedAt = min(cached.date, cached.supplementalDate) }
        }
        let api = Bangumi.shared.scoped()
        if let epoch = api.operation?.epoch { handover = CatalogHandover(epoch) }
        let began = Date()
        enum Part: Sendable {
            case info(Show), episodes([Episode]), cast([Credit]), team([Credit]), related([Show])
            case failed(String, NetworkFailure)
        }
        struct Response: Sendable {
            let part: Part
            let expiry: Date?
        }
        let reads: [(String, @Sendable (Bangumi) async throws -> Part)] = [
            ("作品资料", { .info(try await $0.detail(id)) }),
            ("分集", { .episodes(try await $0.episodes(id)) }),
            ("角色", { .cast(try await $0.credits(id, staff: false)) }),
            ("制作人员", { .team(try await $0.credits(id, staff: true)) }),
            ("关联作品", { .related(try await $0.related(id)) }),
        ]
        var primaryExpiry: Date?
        var creditsExpiry: Date?
        var savedPrimary = false
        var receivedInfo = false
        var receivedEpisodes = false
        var cast: [Credit]?
        var team: [Credit]?
        var links: [Show]?
        await withTaskGroup(of: Response.self) { group in
            var pending = reads[...]
            let width = api.operation?.serial == true ? 1 : reads.count
            while !pending.isEmpty || !group.isEmpty {
                while !pending.isEmpty && (group.isEmpty || width > 1) {
                    let (name, read) = pending.removeFirst()
                    group.addTask {
                        do {
                            let resource = try api.independentResource()
                            let part = try await read(resource)
                            return Response(part: part, expiry: resource.operation?.cacheExpiry)
                        } catch {
                            return Response(part: .failed(name, .classify(error)), expiry: nil)
                        }
                    }
                }
                guard let response = await group.next(), !Task.isCancelled, key == revision,
                    api.operation?.current == true
                else { group.cancelAll(); return }
                if let limit = response.expiry {
                    switch response.part {
                    case .info, .episodes: primaryExpiry = min(primaryExpiry ?? limit, limit)
                    case .cast, .team, .related: creditsExpiry = min(creditsExpiry ?? limit, limit)
                    case .failed: break
                    }
                }
                switch response.part {
                case .info(let info):
                    receivedInfo = true
                    show = info
                    if (numbersOnly || episodes.isEmpty), let count = info.episodeCount, (1...5000).contains(count)
                    {
                        episodes = Self.ordinals(count)
                        numbersOnly = true
                    }
                case .episodes(let list):
                    loading = false
                    if !list.isEmpty {
                        episodes = list
                        numbersOnly = false
                        receivedEpisodes = true
                    }
                case .cast(let list):
                    characters = Array(list.prefix(40))
                    cast = characters
                case .team(let list):
                    staff = Array(list.prefix(40))
                    team = staff
                case .related(let list):
                    related = Array(list.prefix(80))
                    links = related
                case .failed(let name, let reason):
                    if reason.kind != .cancelled && trouble == nil {
                        trouble = name + "未能更新。" + readableError(reason)
                    }
                }
                if receivedInfo && receivedEpisodes && !savedPrimary {
                    // Publish the main record even if a slower supplemental
                    // request fails, or the viewer navigates away meanwhile.
                    savedPrimary = true
                    await cache.store(
                        CachedDetail(show: show, episodes: episodes, date: began, validUntil: primaryExpiry),
                        ticket: ticket)
                }
            }
        }
        guard !Task.isCancelled, key == revision, api.operation?.current == true, receivedInfo, receivedEpisodes
        else { return }
        cachedAt = trouble == nil ? nil : cached?.supplementalDate
        await cache.store(
            CachedDetail(
                show: show, episodes: episodes, date: began, validUntil: primaryExpiry,
                cast: cast, staff: team, related: links, creditsDate: began, creditsExpiry: creditsExpiry),
            ticket: ticket)
    }
}
