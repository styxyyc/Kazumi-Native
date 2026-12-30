import KazumiCore
import SwiftUI

struct SavedEpisodeSource: Equatable {
    let showID: Int
    let binding: RuleBinding
    let rule: SourceRule

    @MainActor init?(showID: Int, app: AppModel) {
        guard showID > 0, let entry = app.library.entries[showID],
            let binding = entry.binding, binding.source.nonEmpty != nil,
            binding.numbering == nil || binding.numbering == .labels,
            app.preferredSource(entry, episode: entry.nextEpisode) == .provider,
            let rule = app.ruleStore.enabled.first(where: { $0.id == binding.ruleID })
        else { return nil }
        self.showID = showID
        self.binding = binding
        self.rule = rule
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
