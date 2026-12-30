import KazumiCore
import SwiftUI

struct CatalogGallery: View {
    @State private var pager: CatalogPager

    init(feed: CatalogFeed) { _pager = State(initialValue: CatalogPager(feed)) }

    private var subtitle: String {
        switch pager.feed {
        case .latest: "按首播日期从新到旧"
        case .popular: "近 30 天追番热度"
        case .acclaimed: "Bangumi 综合排名"
        default: ""
        }
    }

    var body: some View {
        ScrollView {
            CatalogGrid(pager: pager)
                .padding(.top, 12)
        }
        .navigationTitle(pager.feed.title)
        .navigationSubtitle(Text(subtitle))
        .refreshable { await pager.refresh() }
    }
}

/// Both walls and charts use the same visibility window. SwiftUI can create
/// off-screen cells ahead of time, so onAppear alone is not a paging signal.
struct CatalogGrid: View {
    let pager: CatalogPager
    var chart = false
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    private var settings = ArtworkNetworkPreferences()
    @State private var visible = Set<Int>()
    @State private var owner = UUID()
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private struct Window: Equatable {
        var last: Int
        var count: Int
        let options: ArtworkOptions
        let epoch: NetworkEpoch
        var active: Bool
        var prefetch: Bool
    }

    private var inset: CGFloat { size == .regular ? 28 : 20 }
    private var columns: [GridItem] {
        if chart {
            if size == .compact || typeSize.isAccessibilitySize {
                return [GridItem(.flexible(), alignment: .top)]
            }
            return [GridItem(.adaptive(minimum: 354), spacing: 28, alignment: .top)]
        }
        return PosterWall.columns(size: size, typeSize: typeSize)
    }

    var body: some View {
        let entries = pager.entries
        let window = Window(
            last: visible.max() ?? -1, count: entries.count, options: settings.options, epoch: app.discovery.epoch,
            active: phase == .active,
            prefetch: !lowPower && app.discovery.canPrefetchCovers)
        if let cachedAt = pager.cachedAt {
            Label("缓存内容 · 更新于 \(cachedAt.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, inset)
        }
        LazyVGrid(columns: columns, alignment: .leading, spacing: chart ? 0 : 20) {
            ForEach(entries.enumerated(), id: \.element.id) { index, entry in
                Group {
                    if chart {
                        ChartRow(entry: entry, rank: index + 1, feed: pager.feed)
                    } else {
                        PosterTile(show: entry.show, subtitle: caption(entry))
                    }
                }
                .onScrollVisibilityChange(threshold: 0.05) { onScreen in
                    if onScreen { visible.insert(index) } else { visible.remove(index) }
                }
            }
        }
        .scrollTargetLayout(isEnabled: chart)
        .padding(.horizontal, inset)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .task { await pager.open() }
        .onChange(of: app.discovery.epoch) { _, _ in
            if !app.discovery.offline { Task { await pager.recover() } }
        }
        .task(id: window) {
            guard window.active, window.last >= 0, window.last < entries.count else {
                await ArtworkCache.shared.stopPrefetch(owner: owner)
                return
            }
            let ahead = min(24, max(chart ? 6 : 9, visible.count))
            let start = window.last + 1
            let nearEnd = start + max(ahead, size == .regular ? 22 : 14) >= entries.count
            // Drop intermediate windows from a fast swipe. The next page is
            // requested before its covers are needed, not on hitting the footer.
            do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
            if window.prefetch {
                let urls = entries.dropFirst(start).prefix(ahead).compactMap { $0.show.posterURL }
                await ArtworkCache.shared.prefetch(
                    urls, mode: window.options.mode, permitted: window.options.permitted, owner: owner,
                    epoch: window.epoch)
            } else {
                await ArtworkCache.shared.stopPrefetch(owner: owner)
            }
            if nearEnd && !Task.isCancelled { await pager.more() }
        }
        .onDisappear {
            let token = owner
            Task { await ArtworkCache.shared.stopPrefetch(owner: token) }
        }
        footer.padding(.horizontal, inset).padding(.vertical, 22)
    }

    private func caption(_ entry: CatalogEntry) -> String? {
        switch pager.feed {
        case .latest: entry.show.date
        case .acclaimed: entry.show.rank.map { "排名 \($0)" }
        case .popular: entry.activity.map { "\($0) 人追番" }
        default: nil
        }
    }

    @ViewBuilder private var footer: some View {
        if let failure = pager.failure {
            if pager.entries.isEmpty {
                LoadProblem(message: failure) { Task { await pager.retry() } }
                    .frame(minHeight: 240)
            } else {
                VStack(spacing: 10) {
                    Text(failure).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("重试", systemImage: "arrow.clockwise") { Task { await pager.retry() } }
                        .buttonStyle(.bordered)
                }.frame(maxWidth: .infinity)
            }
        } else if pager.loading || pager.updated == nil {
            ProgressView(pager.entries.isEmpty ? "正在加载" : "正在加载更多")
                .frame(maxWidth: .infinity, minHeight: pager.entries.isEmpty ? 152 : 44)
        } else if pager.entries.isEmpty {
            ContentUnavailableView("暂无作品", systemImage: "film.stack", description: Text("可以下拉刷新，或切换其他榜单。"))
        } else if pager.next != nil {
            Button("加载更多") { Task { await pager.more() } }
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("loadCatalogPage")
        } else {
            Text("共 \(pager.entries.count) 部").font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }
}

struct ChartsView: View {
    private enum Period: String, CaseIterable, Identifiable {
        case day = "日榜", week = "周榜", month = "月榜", year = "年榜", all = "总榜"
        var id: Self { self }
        var feed: CatalogFeed {
            switch self {
            case .day: .daily
            case .week: .weekly
            case .month: .popular
            case .year: .annual
            case .all: .acclaimed
            }
        }
        var summary: String {
            switch self {
            case .day: "今日放送 · 按在看人数"
            case .week: "本周放送 · 按在看人数"
            case .month: "近 30 天 · 追番热度"
            case .year: "今年已首播 · 按综合排名"
            case .all: "全部年份 · 按综合排名"
            }
        }
    }

    @State private var period = Period.day
    @State private var positions: [Period: CatalogEntry.ID] = [:]
    @State private var pages = Dictionary(uniqueKeysWithValues: Period.allCases.map { ($0, CatalogPager($0.feed)) })
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let inset: CGFloat = size == .regular ? 28 : 20
        VStack(spacing: 0) {
            Group {
                if typeSize.isAccessibilitySize {
                    Picker("排行周期", selection: $period) { periods }.pickerStyle(.menu)
                } else {
                    Picker("排行周期", selection: $period) { periods }.pickerStyle(.segmented)
                }
            }
            .padding(.horizontal, inset).padding(.vertical, 10)
            if let pager = pages[period] {
                ScrollView {
                    HStack {
                        Text(period.summary)
                        Spacer(minLength: 4)
                        Text("Bangumi")
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal, inset).padding(.vertical, 10)
                    CatalogGrid(pager: pager, chart: true)
                }
                .scrollPosition(id: position(for: period, pager: pager), anchor: .top)
                .columnSwipe($period, in: Period.allCases)
                .id(period)
                .refreshable { await pager.refresh() }
            }
        }
        .navigationTitle("排行榜").navigationBarTitleDisplayMode(.inline)
    }

    private func position(for key: Period, pager: CatalogPager) -> Binding<CatalogEntry.ID?> {
        Binding {
            positions[key]
        } set: { id in
            guard period == key else { return }
            // A nil target keeps the period summary visible when returning to the top.
            positions[key] = id == pager.entries.first?.id ? nil : id
        }
    }

    private var periods: some View {
        ForEach(Period.allCases) { value in Text(value.rawValue).tag(value) }
    }
}

private struct ChartRow: View {
    let entry: CatalogEntry
    let rank: Int
    let feed: CatalogFeed
    @Environment(\.dynamicTypeSize) private var typeSize

    private var status: String {
        if let count = entry.activity { return feed == .popular ? "\(count) 人追番" : "\(count) 人在看" }
        return entry.show.votes.map { "\($0) 人评分" } ?? "暂无评分人数"
    }

    var body: some View {
        let show = entry.show
        let accessible = typeSize.isAccessibilitySize
        NavigationLink(value: Destination.show(show)) {
            HStack(spacing: 12) {
                Text(rank.formatted(.number.grouping(.never)))
                    .font(.system(.title3, design: .rounded, weight: .bold).monospacedDigit())
                    .foregroundStyle(rank <= 3 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .minimumScaleFactor(0.55).lineLimit(1).frame(width: accessible ? 56 : 36)
                Poster(show: show, badge: false).frame(width: accessible ? 66 : 78)
                VStack(alignment: .leading, spacing: 6) {
                    Text(show.title).font(.headline).lineLimit(accessible ? 4 : 2)
                    if let original = show.differentTitle, !accessible {
                        Text(original).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    HStack(spacing: 7) {
                        if let score = show.scoreLabel {
                            Label(score, systemImage: "star.fill")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                        Text(status).foregroundStyle(.secondary)
                    }
                    .font(.caption).lineLimit(accessible ? 3 : 1).minimumScaleFactor(0.85)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    Divider().padding(.leading, 48)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第 \(rank) 名，\(show.title)，\(status)")
        .accessibilityIdentifier("rank-\(rank)")
        .contextMenu { ShowMenu(show: show) }
    }
}
