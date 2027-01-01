import KazumiCore
import SwiftUI

typealias MacChart = CatalogChart

extension CatalogChart {

    var part: DiscoveryPart {
        switch self {
        case .latest: .latest
        case .popular: .trends
        case .ranking: .ranking
        }
    }

    var title: String {
        switch self {
        case .latest: HomeShelf.latest.title
        case .popular: HomeShelf.popular.title
        case .ranking: HomeShelf.ranking.title
        }
    }

    func seed(_ items: DiscoveryItems) -> MacCatalogPage {
        // Legacy snapshots stored no server offsets. Walk their first page
        // once and deduplicate instead of inferring an offset from filtered data.
        let cursor = items.cursors?[part.rawValue]
        switch self {
        case .latest: return .init(shows: items.latest ?? [], next: cursor ?? .newest())
        case .popular: return .init(shows: items.trends, next: cursor ?? .popular(0))
        case .ranking: return .init(shows: items.ranking, next: cursor ?? .ranking(0))
        }
    }
}

/// Subsequent pages stay in memory and never change the original carousel,
/// recommendations, or the size of the offline discovery snapshot.
@MainActor @Observable
final class MacCatalogStream {
    typealias Fetch = @Sendable (MacCatalogCursor) async throws -> MacCatalogPage
    private(set) var shows: [Show] = []
    private(set) var cursor: MacCatalogCursor = .end
    private(set) var loading = false
    private(set) var issue: String?
    @ObservationIgnored private var seen = Set<Int>()
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let fetch: Fetch?

    init(fetch: Fetch? = nil) {
        self.fetch = fetch
    }

    func reset(_ first: MacCatalogPage) {
        cancel()
        shows = first.shows.unique()
        seen = Set(shows.map(\.id))
        cursor = first.next
        issue = nil
    }

    func cancel() {
        generation = UUID()
        work?.cancel()
        work = nil
        loading = false
    }

    func networkChanged() {
        cancel()
        issue = nil
    }

    @discardableResult
    func more() -> Task<Void, Never>? {
        guard !loading, cursor != .end else { return nil }
        let key = generation
        loading = true
        issue = nil
        let job = Task { [weak self, fetch, cursor] in
            defer {
                if let self, self.generation == key {
                    self.loading = false
                    self.work = nil
                }
            }
            var next = cursor
            let api = Bangumi.shared.scoped()
            do {
                // Skip one completely overlapping page after a ranking change.
                // Don't spin against a service that keeps returning the same data.
                for _ in 0..<2 {
                    let page: MacCatalogPage
                    if let fetch {
                        page = try await fetch(next)
                    } else {
                        page = try await api.catalogPage(from: next)
                    }
                    guard api.operation?.current == true else { return }
                    guard let self, !Task.isCancelled, self.generation == key else { return }
                    let lastDate = self.shows.last?.date
                    let additions = page.shows.filter { show in
                        if case .latest = next, let lastDate, show.date > lastDate { return false }
                        return self.seen.insert(show.id).inserted
                    }
                    self.cursor = next == page.next ? .end : page.next
                    self.shows.append(contentsOf: additions)
                    if !additions.isEmpty || self.cursor == .end { return }
                    next = self.cursor
                }
                self?.issue = "暂时没有更多新条目"
            } catch {
                guard let self, !Task.isCancelled, self.generation == key else { return }
                self.issue = "未能载入下一页。" + readableError(error)
            }
        }
        work = job
        return job
    }
}

/// Only the visible rows drive the request window. LazyVGrid may construct
/// offscreen cells well ahead of scrolling, particularly after a resize.
struct MacCatalogGrid: View {
    let chart: MacChart
    let stream: MacCatalogStream
    @Environment(AppModel.self) private var app
    @Environment(\.macBrowserLayout) private var layout
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize
    private var settings = ArtworkNetworkPreferences()
    @State private var visible = Set<Int>()
    @State private var owner = UUID()

    private struct Viewport: Equatable {
        let next: MacPosterGrid.Lookahead?
        let options: ArtworkOptions
        let prefetch: Bool
        let stamp: Date?
        let epoch: NetworkEpoch
    }

    var body: some View {
        let offline = app.discovery.offline
        let grid = MacPosterGrid(layout: layout, accessibility: textSize.isAccessibilitySize)
        let next = !offline && phase == .active ? grid.lookahead(visible: visible, count: stream.shows.count) : nil
        let window = Viewport(
            next: next, options: settings.options, prefetch: app.discovery.canPrefetchCovers,
            stamp: app.discovery.items.updates?[chart.part.rawValue],
            epoch: app.discovery.epoch)
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: grid.minimum), spacing: grid.spacing, alignment: .top)],
            alignment: .leading, spacing: 20
        ) {
            ForEach(stream.shows.enumerated(), id: \.element.id) { index, show in
                PosterTile(show: show, subtitle: chart == .latest ? show.date : show.year)
                    .onScrollVisibilityChange(threshold: 0.08) { isVisible in
                        if isVisible { visible.insert(index) } else { visible.remove(index) }
                    }
            }
        }
        .padding(.horizontal, grid.inset)
        .task(id: window) {
            guard !Task.isCancelled else { return }
            guard let next = window.next else {
                await ArtworkCache.shared.stopPrefetch(owner: owner)
                return
            }
            if next.needsPage && stream.issue == nil && !stream.shows.isEmpty { stream.more() }
            guard window.prefetch, !ProcessInfo.processInfo.isLowPowerModeEnabled else {
                await ArtworkCache.shared.stopPrefetch(owner: owner)
                return
            }
            // Fast trackpad flicks shouldn't fill the queue with intermediate rows.
            try? await Task.sleep(for: .milliseconds(65))
            guard !Task.isCancelled, next.covers.upperBound <= stream.shows.count else { return }
            let urls = stream.shows[next.covers].compactMap(\.posterURL)
            await ArtworkCache.shared.prefetch(
                urls, mode: window.options.mode, permitted: window.options.permitted, owner: owner,
                epoch: window.epoch)
        }
        .onDisappear {
            stream.cancel()
            let old = owner
            Task { await ArtworkCache.shared.stopPrefetch(owner: old) }
        }
        HStack(spacing: 10) {
            if offline {
                Label("已离线，联网后可继续浏览", systemImage: "wifi.slash")
            } else if stream.loading {
                ProgressView().controlSize(.small)
                Text("正在加载更多")
            } else if let issue = stream.issue {
                Text(issue)
                Button("重试") { stream.more() }
            } else if stream.cursor == .end {
                Text("已显示全部")
            } else {
                Button("加载更多") { stream.more() }.buttonStyle(.borderless)
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: 36)
        .padding(.vertical, 16)
        .accessibilityIdentifier("macChartFooter")
    }
}

struct MacChartPage: View {
    let chart: MacChart
    @Environment(AppModel.self) private var app

    var body: some View {
        let discovery = app.discovery
        ScrollView {
            VStack(spacing: 18) {
                if let date = discovery.items.oldestStaleDate([chart.part]) {
                    Label(
                        "缓存内容 · 更新于 \(date.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock"
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
                if let issue = discovery.issue([chart.part]) {
                    Button("更新失败，点按重试", systemImage: "arrow.clockwise") {
                        Task { await discovery.retry([chart.part]) }
                    }.help(issue)
                }
                MacCatalogGrid(chart: chart, stream: discovery.stream(chart))
            }.padding(.vertical, 16)
        }
        .task(id: chart) { await discovery.load([chart.part]) }
        .navigationTitle(chart.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("刷新", systemImage: "arrow.clockwise") {
                    Task { await discovery.load([chart.part], refresh: true) }
                }
                .disabled(discovery.loading([chart.part]))
                .help("刷新" + chart.title + "  ⌘R").keyboardShortcut("r")
            }
        }
    }
}
