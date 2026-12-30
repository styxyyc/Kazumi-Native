import KazumiCore
import SwiftUI

struct SavedEpisodeSource: Equatable {
    let showID: Int
    let binding: RuleBinding
    let rule: SourceRule

    @MainActor init?(showID: Int, app: AppModel) {
        guard showID > 0, let entry = app.library.entries[showID] else { return nil }
        self.init(entry: entry, app: app)
        guard app.preferredSource(entry, episode: entry.nextEpisode) == .provider else { return nil }
    }

    @MainActor fileprivate init?(entry: LibraryEntry, app: AppModel) {
        guard let binding = entry.binding, binding.source.nonEmpty != nil,
            binding.numbering == nil || binding.numbering == .labels,
            let rule = app.ruleStore.enabled.first(where: { $0.id == binding.ruleID })
        else { return nil }
        showID = entry.id
        self.binding = binding
        self.rule = rule
    }
}

struct FollowedEpisodeCheck: Identifiable, Equatable {
    let show: Show
    let number: Int
    let source: SavedEpisodeSource
    let latest: PlaybackMark?
    var id: Int { show.id }

    @MainActor init?(entry: LibraryEntry, app: AppModel) {
        guard entry.id > 0, entry.shelf == .watching,
            entry.progress.values.contains(where: { $0.completed || $0.elapsed > 0 }),
            let source = SavedEpisodeSource(entry: entry, app: app)
        else { return nil }
        let number = entry.nextEpisode
        // Treat recorded copies as present so browsing the shelf doesn't check files on disk.
        guard (1...100_000).contains(number), entry.progress[number]?.completed != true,
            entry.preferredSource(number, fileAvailable: true, providerEnabled: true) == .provider
        else { return nil }
        show = entry.show
        self.number = number
        self.source = source
        latest = entry.latest
    }

    @MainActor fileprivate func validate(in app: AppModel, epoch: NetworkEpoch) throws {
        try Task.checkCancellation()
        let network = CatalogRouting.shared.snapshot
        guard network.epoch == epoch, let entry = app.library.entries[id],
            FollowedEpisodeCheck(entry: entry, app: app) == self
        else { throw CancellationError() }
        guard !app.discovery.offline, network.path?.status != .unsatisfied else {
            throw NetworkFailure(.offline)
        }
        guard network.route != .invalid else { throw NetworkFailure(.policy, proxy: true) }
    }

    @MainActor func listedPlayback(in app: AppModel) async throws -> FollowedPlayback? {
        let epoch = CatalogRouting.shared.snapshot.epoch
        try validate(in: app, epoch: epoch)
        let catalog = await CatalogCache.shared.detail(id)?.episodes ?? []
        try validate(in: app, epoch: epoch)
        if source.binding.requiresExplicitNumbers == true {
            let matches = catalog.filter { $0.number == number }
            guard matches.count == 1, let target = matches.first, target.id > 0,
                let ordinal = Int(target.ordinal), (1...100_000).contains(ordinal)
            else { throw MediaError.message("本机目录无法确认待看集，请打开详情核对。") }
        }

        let result: Result<[SourceRoad]?, Error>
        do {
            let listing = try await SourceLineup.listedEpisodes(
                showID: id, binding: source.binding, catalog: catalog, checking: number,
                enabled: app.ruleStore.enabled, using: app.ruleTransport)
            result = .success(listing.numbers.contains(number) ? listing.roads : nil)
        } catch { result = .failure(error) }
        try validate(in: app, epoch: epoch)
        guard let roads = try result.get() else { return nil }
        return FollowedPlayback(check: self, epoch: epoch, catalog: catalog, roads: roads)
    }
}

/// The page holds only the checked response. Build tracks once, when the user taps play.
struct FollowedPlayback {
    fileprivate let check: FollowedEpisodeCheck
    fileprivate let epoch: NetworkEpoch
    fileprivate let catalog: [Episode]
    fileprivate let roads: [SourceRoad]

    @MainActor func start(in app: AppModel) -> Bool {
        do {
            try check.validate(in: app, epoch: epoch)
            let request = PlayRequest(check.show, number: check.number, episodes: catalog)
            let queue = try Playlist.provider(
                request, rule: check.source.rule, match: check.source.binding, roads: roads)
            app.cancelLookup()
            app.start(queue)
            return true
        } catch {
            return false
        }
    }
}

struct SavedSourceListing<Today: View>: View {
    let source: SavedEpisodeSource
    let episodes: [Episode]
    let current: Int
    let locate: (Int) -> Void
    @ViewBuilder let today: () -> Today
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.kazumiTint) private var theme
    @State private var status: Status = .idle

    private enum Status {
        case idle
        case checking(SavedEpisodeSource)
        case listed(road: Int, numbers: Set<Int>)
        case failed(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let actions = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
            actions {
                today()
                if case .checking(let request) = status {
                    ProgressView("查询分集中").controlSize(.small).frame(minHeight: 44)
                        .task { await check(request) }
                } else {
                    Button {
                        status = .checking(source)
                    } label: {
                        ViewThatFits(in: .horizontal) {
                            Text("检查上次来源「\(source.rule.name)」的分集").fixedSize()
                            Text("检查上次来源").fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .foregroundStyle(theme)
                    .accessibilityLabel("检查上次来源，向「\(source.rule.name)」查询分集")
                    .accessibilityHint("只查分集列表，不验证播放")
                    .accessibilityIdentifier("checkSavedSource")
                }
            }
            switch status {
            case .listed(let road, let numbers):
                summary(road: road, numbers: numbers)
            case .failed(let message):
                Text(message).foregroundStyle(Color.primary)
            default: EmptyView()
            }
        }
        .font(.footnote.weight(.medium)).buttonStyle(.plain)
        .onChange(of: source) { _, _ in status = .idle }
        .onDisappear { status = .idle }
    }

    private func name(_ episode: Episode) -> String {
        // A count-only placeholder has no catalog number of its own.
        episode.id > 0 ? episode.labelWithSeason : "本季第 \(episode.number) 集"
    }

    @ViewBuilder private func summary(road: Int, numbers: Set<Int>) -> some View {
        let episode = episodes.first { $0.number == current }
        let listed = episode != nil && numbers.contains(current)
        let target = listed ? episode : episodes.last { numbers.contains($0.number) }
        if !listed {
            let label = episode.map { name($0) } ?? "本季第 \(current) 集"
            Text("线路 \(road + 1) · \(label)未确认列出").foregroundStyle(Color.primary)
                .accessibilityIdentifier("savedSourceCurrent")
        }
        if let target {
            let title = (listed ? "线路 \(road + 1) · " : "") + "来源列出 · " + name(target)
            Button { locate(target.number) } label: {
                Label(title, systemImage: "scope")
                    .multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
            }
            .foregroundStyle(theme)
            .accessibilityHint("定位到分集，未验证能否播放")
            .accessibilityIdentifier("locateListedEpisode")
        }
    }

    private func check(_ request: SavedEpisodeSource) async {
        guard !Task.isCancelled, request == SavedEpisodeSource(showID: request.showID, app: app) else { return }
        let result: Status
        do {
            let listing = try await SourceLineup.listedEpisodes(
                showID: request.showID, binding: request.binding, catalog: episodes,
                enabled: app.ruleStore.enabled, using: app.ruleTransport)
            result = .listed(road: listing.road, numbers: Set(listing.numbers))
        } catch { result = .failed(readableError(error)) }
        guard !Task.isCancelled, request == SavedEpisodeSource(showID: request.showID, app: app) else { return }
        status = result
    }
}
