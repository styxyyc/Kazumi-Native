import Foundation
import KazumiCore
import SwiftUI

struct PlayRequest: Identifiable {
    enum Action { case play, download, chooseDownloads }
    let id = UUID()
    let show: Show
    let number: Int
    var episodes: [Episode]
    var explanation: String?
    var suggestions: [PlaybackLookup.Suggestion] = []
    var action: Action
    var download: Bool { action != .play }
    var restart = false

    init(
        _ show: Show, number: Int = 1, episodes: [Episode] = [], explanation: String? = nil, action: Action = .play
    ) {
        self.show = show; self.number = number; self.episodes = episodes; self.explanation = explanation;
        self.action = action
    }
    func episode(_ index: Int) -> Episode? {
        guard index > 0, !episodes.isEmpty else { return nil }
        if index <= episodes.count, episodes[index - 1].number == index { return episodes[index - 1] }
        return episodes.first { $0.number == index }
    }

    func title(_ n: Int) -> String { episode(n)?.title.nonEmpty ?? "" }
}

struct PlayTrack: Identifiable, Hashable, Sendable {
    let number: Int
    let name: String
    let url: URL
    let rule: SourceRule?
    let provider: String
    var id: Int { number }
    var episodeLabel: String { "第 \(number) 集" }
    var episodeTitle: String? {
        SourceEpisode.bareNumber(in: name) == number ? nil : name.nonEmpty
    }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.number == rhs.number && lhs.url == rhs.url }
    func hash(into hasher: inout Hasher) { hasher.combine(url); hasher.combine(number) }

    @MainActor func resolve() async throws -> URL {
        guard !url.isFileURL else { return url }
        guard WebAddress.allowed(url) else { throw MediaError.badAddress }
        guard let rule, rule.useWebView, !PageResolver.direct(url) else { return url }
        return try await PageResolver().resolve(url, userAgent: rule.userAgent, referer: rule.referrer, rule: rule)
    }
}

struct Playlist: Identifiable {
    let id = UUID()
    let request: PlayRequest
    let tracks: [PlayTrack]
    let initial: Int
    var binding: RuleBinding?
    var roads: [SourceRoad] = []
    var lookup: PlaybackLookup?
    // A restored binding or a completed lookup is not a new user selection.
    var manualRuleSelection = false
    var isTest = false
    var show: Show { request.show }

    static func localCopies(_ entry: LibraryEntry, request: PlayRequest) -> Playlist? {
        guard entry.id == request.show.id, entry.files[request.number] != nil else { return nil }
        // Filter the value passed to the existing queue builder, never the stored library.
        var copies = entry
        copies.links = [:]
        return local(copies, request: request, selected: .file)
    }

    static func local(_ item: LibraryEntry, request: PlayRequest, selected: SourceChoice? = nil) -> Playlist? {
        let keys = Set(item.files.keys).union(item.links.keys).sorted()
        let tracks = keys.compactMap { n -> PlayTrack? in
            let file = item.files[n]
            let deviceURL = file.flatMap(LocalFiles.location)
            let preference = n == request.number ? selected : nil
            let source =
                preference ?? item.preferredSource(n, fileAvailable: deviceURL != nil, providerEnabled: false)
            guard let url = source == .file ? deviceURL : item.links[n] else { return nil }
            let label = url.isFileURL ? (file?.downloaded == true ? "已下载" : "本地文件") : (url.host() ?? "播放网址")
            let title = request.title(n).nonEmpty ?? (url.isFileURL ? file?.episodeTitle(for: n) : nil) ?? ""
            return PlayTrack(number: n, name: title, url: url, rule: nil, provider: label)
        }
        guard let index = tracks.firstIndex(where: { $0.number == request.number }) else { return nil }
        return Playlist(request: request, tracks: tracks, initial: index)
    }

    static func provider(
        _ request: PlayRequest, rule: SourceRule, match: RuleBinding, roads: [SourceRoad], chooseIndex: Int? = nil
    ) throws -> Playlist {
        let lineup = try SourceLineup(
            roads: roads, binding: match, episode: request.number, catalog: request.episodes,
            selecting: chooseIndex)
        let road = roads[lineup.binding.road]
        let tracks = lineup.episodes.map { item in
            PlayTrack(
                number: item.number, name: request.title(item.number).nonEmpty ?? item.source.selectionTitle,
                url: item.source.url, rule: rule, provider: rule.name + " · " + road.name)
        }
        return Playlist(
            request: request, tracks: tracks, initial: lineup.initial, binding: lineup.binding, roads: roads,
            manualRuleSelection: chooseIndex != nil && !request.download)
    }

    func hasSingleMatch(for track: PlayTrack, rule: SourceRule) -> Bool {
        // A manual choice for the opening episode cannot settle a later numbering conflict.
        let checkCatalog = binding?.requiresExplicitNumbers == true || track.number != request.number
        guard let binding, binding.ruleID == rule.id, binding.numbering == .labels, binding.offset == 0,
            let match = AutomaticSourceMatch.binding(
                ruleID: rule.id, hit: RuleHit(title: binding.title, source: binding.source),
                roads: roads, episode: track.number, catalog: checkCatalog ? request.episodes : []),
            match.road == binding.road, let row = roads[match.road].index(for: track.number),
            roads[match.road].episodes[row].url == track.url
        else { return false }
        return !roads.indices.contains { $0 != match.road && roads[$0].index(for: track.number) != nil }
    }

    static func diagnostic() -> Playlist? {
        guard let url = Bundle.main.url(forResource: "Dusk", withExtension: "mp4") else { return nil }
        let show = Show(id: -1, title: "暮色湖畔", format: "MP4", episodeCount: 1)
        let track = PlayTrack(number: 1, name: "原创静音测试片", url: url, rule: nil, provider: "播放测试")
        return Playlist(request: PlayRequest(show), tracks: [track], initial: 0, isTest: true)
    }
}
