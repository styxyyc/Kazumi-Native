import Foundation
import KazumiCore
import SwiftUI

enum Destination: Hashable {
    #if os(macOS)
    case favorites
    case chart(MacChart)
    #endif
    case show(Show)
    case artwork(Show, Namespace.ID)
    case collection(String, [Show], [Int: String])
    #if os(iOS)
    case gallery(CatalogFeed)
    case charts
    #endif
    case homeLayout
    case history
    case storage
    case group(String)
}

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

enum AppSheet: Identifiable {
    #if os(macOS)
    case folder(MovieFolder)
    case ruleBrowser
    #endif
    case incoming(IncomingBatch)
    case organize(Show)
    case reminder(Show)
    case reminderList
    case settings
    case open
    case sources(PlayRequest)
    case downloads(Playlist)
    case rules
    case backup
    var id: String {
        switch self {
        #if os(macOS)
        case .folder(let folder): "folder-" + folder.id.uuidString
        case .ruleBrowser: "rule-browser"
        #endif
        case .incoming(let batch): "incoming-" + batch.id.uuidString
        case .settings: "settings"
        case .organize(let show): "organize-\(show.id)"
        case .reminder(let show): "reminder-\(show.id)"
        case .reminderList: "reminder-list"
        case .open: "open"
        case .sources(let request): request.id.uuidString
        case .downloads(let queue): "downloads-" + queue.id.uuidString
        case .rules: "rules"
        case .backup: "backup"
        }
    }
}

enum MainTab: String { case home, library, schedule, search }

@MainActor @Observable
final class AppModel {
    var tab: MainTab = .home {
        didSet {
            // A later manual opening should not inherit a shortcut's initial filter.
            if oldValue == .schedule && tab != .schedule { scheduleStartsWatching = false }
        }
    }
    // A zoom transition can keep the home view mounted underneath a detail.
    // Invalidate a pending slide even if the visit ends before its timer fires.
    private(set) var homeVisit = 0
    var homePath: [Destination] = [] {
        didSet {
            if homePath.isEmpty && !oldValue.isEmpty { homeVisit &+= 1 }
        }
    }
    var schedulePath: [Destination] = []
    var libraryPath: [Destination] = []
    private(set) var scheduleGeneration = UUID()
    private(set) var scheduleStartsWatching = false
    var resumeRequest: UUID?
    let shortcuts: ShortcutRequests
    let reminders = ReminderStore.shared
    var sheet: AppSheet?
    var playback: Playlist?
    var notice: String?
    var library = MediaLibrary() { didSet { editVersion &+= 1 } }
    private(set) var editVersion = 0
    let network = CatalogNetwork()
    let discovery: Discovery
    let home = HomePreferences()
    let services = Integrations()
    let tracking: BangumiSync
    let ruleStore: RuleStore
    #if os(macOS)
    let ruleSetup = MacRuleSetup()
    #endif
    let ruleTransport: any RuleTransport
    @ObservationIgnored var resolveTrack: @MainActor (PlayTrack) async throws -> URL = { try await $0.resolve() }
    #if os(macOS)
    // Alternate, isolated libraries need no system download sessions.
    var downloads: DownloadCenter { .shared }
    #else
    let downloads = DownloadCenter.shared
    #endif
    private(set) var sourceLookup: PlaybackLookup?
    var resolving: Bool { sourceLookup != nil }
    private enum PendingPlayback {
        case ready(Playlist)
        case match(PlayRequest)
    }
    @ObservationIgnored private var pending: PendingPlayback?
    private(set) var receivedVideos: [IncomingMovie] = []
    @ObservationIgnored private var lookup: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private let disk: LibraryDisk
    @ObservationIgnored private var storageProblem = false
    var canSyncLibrary: Bool { !storageProblem }
    @ObservationIgnored private var ticket: (InfuseTicket, Show, Int)?
    #if os(iOS)
    @ObservationIgnored var openExternalURL: (URL) async -> Bool = { await UIApplication.shared.open($0) }
    #else
    @ObservationIgnored var openExternalURL: (URL) async -> Bool = { NSWorkspace.shared.open($0) }
    #endif

    init(
        store: URL = LocalFiles.library, shortcuts: ShortcutRequests = .shared,
        rules: RuleStore = RuleStore(), transport: any RuleTransport = RuleConnections.shared,
        discovery: Discovery = Discovery()
    ) {
        self.shortcuts = shortcuts
        tracking = BangumiSync(libraryURL: store)
        self.discovery = discovery
        ruleStore = rules
        ruleTransport = transport
        disk = LibraryDisk(file: store)
        do { library = try LibraryDisk.load(store) } catch {
            storageProblem = true
            notice = "媒体库暂时无法读取，已保留原文件。请确认设备已解锁后重新打开应用。"
        }
        services.accountChanged = { [weak self] account, profile in
            guard let self else { return }
            self.tracking.attach(account, profile: profile, to: self)
        }
        if store == LocalFiles.library { downloads.attach(self) }
    }

    func edit(_ show: Show, episode: Episode? = nil, _ change: (inout LibraryEntry) -> Void) {
        let before = tracking.enabled ? library.entries[show.id] : nil
        library.edit(show, operation: change)
        persist()
        if !storageProblem, tracking.enabled {
            tracking.changed(show.id, before: before, after: library.entries[show.id], episode: episode)
        }
    }
    func persist() {
        #if os(macOS)
        if storageProblem { unwritableChanges = true }
        #endif
        guard !storageProblem else { notice = "媒体库读取异常，已暂停写入以保护原文件。"; return }
        revision += 1
        let value = library, number = revision
        Task {
            do { try await disk.save(value, revision: number) } catch { notice = "媒体库保存失败。\(readableError(error))" }
        }
    }
    #if os(macOS)
    @ObservationIgnored private var unwritableChanges = false

    /// A desktop quit may arrive while the last periodic save is still queued.
    /// Wait for the actor and never replace an unreadable library with an empty one.
    func flushLibrary() async throws {
        guard !unwritableChanges else { throw MediaError.message("无法读取原媒体库，已保留原文件。本次修改尚未保存。") }
        guard !storageProblem, revision > 0 else { return }
        while true {
            revision += 1
            let number = revision
            try await disk.save(library, revision: number)
            if number == revision { return }
        }
    }
    #endif
    /// Stage the new library on disk before displaying success. If a download completes concurrently,
    /// its association wins and the preview must be refreshed before another merge.
    func applyComparison(_ plan: LibraryComparison, selected: Set<Int>) async throws {
        guard !storageProblem else { throw MediaError.message("媒体库无法保存，请先恢复数据。") }
        let merged = try plan.resolving(current: library, preferRemote: selected)
        try await replaceLibrary(merged)
    }

    func organize(_ id: Int, changes: (inout LibraryEntry) throws -> Void) async throws {
        guard var item = library.entries[id], item.show.isPersonal else {
            throw MediaError.message("找不到本机的这部作品。")
        }
        try changes(&item)
        var next = library
        next.entries[id] = item
        try await replaceLibrary(next)
    }

    func replaceLibrary(_ merged: MediaLibrary) async throws {
        guard !storageProblem else { throw MediaError.message("媒体库无法保存，请先恢复数据。") }
        revision += 1
        let number = revision
        try await disk.save(merged, revision: number)
        guard number == revision else {
            persist()
            throw MediaError.message("本机资料刚刚发生变化，请重新核对后保存。")
        }
        library = merged
    }
    func addSearch(_ keyword: String) {
        library.search(keyword)
        persist()
    }
    func setShelf(_ show: Show, _ shelf: Shelf?) { edit(show) { $0.shelf = shelf } }

    func openLibrary(_ destination: Destination? = nil) {
        tab = .library
        libraryPath = destination.map { [$0] } ?? []
    }

    func openReminderIfReady() {
        guard let show = reminders.opened, playback == nil, sheet == nil, pending == nil, !resolving else { return }
        reminders.opened = nil
        let target =
            library.entries[show.id]?.show ?? discovery.items.days.lazy.flatMap(\.shows).first { $0.id == show.id }
            ?? show
        tab = .schedule
        schedulePath = [.show(target)]
    }

    func handleShortcut() {
        guard let request = shortcuts.pending, sheet == nil, pending == nil, !resolving, notice == nil else {
            return
        }
        if playback != nil {
            guard request.action == .resume else { return }
            shortcuts.pending = nil
            resumeRequest = request.id
            return
        }
        shortcuts.pending = nil
        switch request.action {
        case .local:
            openLibrary(.storage)
        case .schedule, .todayWatching:
            tab = .schedule
            schedulePath = []
            scheduleStartsWatching = request.action == .todayWatching
            scheduleGeneration = request.id
        case .resume:
            if let current = library.continuing.first {
                play(current.show)
            } else {
                tab = .library
                libraryPath = library.history.isEmpty ? [] : [.history]
                notice = "“继续观看”列表暂时为空。"
            }
        }
    }
    func toggleFavorite(_ show: Show) { edit(show) { $0.favorite.toggle() } }

    func preferredSource(_ item: LibraryEntry, episode: Int) -> SourceChoice? {
        item.preferredSource(
            episode,
            fileAvailable: item.files[episode].flatMap(LocalFiles.location) != nil,
            providerEnabled: ruleStore.enabled.contains { $0.id == item.binding?.ruleID })
    }

    func play(
        _ show: Show, episode: Int? = nil, episodes: [Episode] = [], restart: Bool = false,
        action: PlayRequest.Action = .play
    ) {
        cancelLookup()
        let item = library.entries[show.id] ?? LibraryEntry(show: show)
        var request = PlayRequest(show, number: episode ?? item.nextEpisode, episodes: episodes, action: action)
        if action != .play && network.route != .system {
            notice = PlaybackNetwork.downloadBoundary
            return
        }
        if action == .download && item.files[request.number] != nil {
            notice = "本集已有本地副本，请在媒体库中查看。"
            return
        }
        request.restart = restart
        if action != .chooseDownloads, preferredSource(item, episode: request.number) != .provider,
            let queue = Playlist.local(item, request: request)
        {
            start(queue)
            return
        }
        let search = PlaybackLookup(
            request: request, binding: item.binding, store: ruleStore, transport: ruleTransport,
            lastSuccessful: ruleStore.lastSuccessfulID ?? library.lastPlayedRuleID)
        guard search.hasNext else {
            if action == .chooseDownloads, !item.links.isEmpty {
                let number =
                    item.links[request.number] != nil ? request.number : (item.links.keys.min() ?? request.number)
                let saved = PlayRequest(show, number: number, episodes: episodes, action: action)
                if let queue = Playlist.local(item, request: saved, selected: .link) {
                    start(queue)
                    return
                }
            }
            sheet = .sources(request)
            return
        }
        sourceLookup = search
        let started = ContinuousClock.now
        lookup = Task { [weak self] in
            let list = try? await search.next()
            guard let self, !Task.isCancelled, self.sourceLookup === search else { return }
            self.sourceLookup = nil
            self.lookup = nil
            if action == .play {
                self.network.recordLookup(since: started, playlist: list?.id, failure: search.lastFailure)
            }
            if let list {
                self.start(list)
            } else {
                self.sheet = .sources(search.manualRequest)
            }
        }
    }

    func cancelLookup() { lookup?.cancel(); lookup = nil; sourceLookup = nil }

    func chooseSourceInstead() {
        guard let search = sourceLookup else { return }
        cancelLookup()
        sheet = .sources(search.manualRequest)
    }

    func playAfterSetup(_ request: PlayRequest) {
        guard case .sources(let presented) = sheet, presented.id == request.id,
            request.action == .play, request.show.id > 0, ruleStore.automaticMatching, !ruleStore.enabled.isEmpty
        else { return }
        pending = .match(request)
        sheet = nil
    }

    func start(_ queue: Playlist) {
        if queue.request.action == .chooseDownloads {
            sheet = .downloads(queue)
            return
        }
        if queue.request.action == .download {
            sheet = nil
            do {
                try downloads.enqueue(queue.tracks[queue.initial], show: queue.show)
            } catch { notice = readableError(error) }
            return
        }
        if sheet != nil {
            pending = .ready(queue)
            sheet = nil
        } else {
            playback = queue
        }
    }
    func sheetClosed() {
        let action = pending
        pending = nil
        switch action {
        case .ready(let queue): playback = queue
        case .match(let request):
            play(request.show, episode: request.number, episodes: request.episodes, restart: request.restart)
        case nil: presentReceivedVideos()
        }
    }

    func receiveMovies(_ files: [IncomingMovie]) {
        guard !files.isEmpty else { return }
        receivedVideos.append(contentsOf: files)
        presentReceivedVideos()
    }

    func presentReceivedVideos() {
        #if os(iOS)
        guard playback == nil else { return }
        #endif
        guard sheet == nil, pending == nil, !resolving, notice == nil, !receivedVideos.isEmpty
        else { return }
        sheet = .incoming(IncomingBatch(receivedVideos))
        receivedVideos.removeAll()
    }

    func attachFiles(_ files: [Int: SavedFile], to show: Show, replacing: [Int: SavedFile] = [:]) async throws {
        guard !storageProblem else { throw MediaError.message("媒体库无法保存，请先恢复数据。") }
        let previous = library.entries[show.id]
        guard !files.isEmpty, files.keys.allSatisfy({ (1...100_000).contains($0) }) else {
            throw MediaError.message("无效的分集编号。")
        }
        guard files.keys.allSatisfy({ previous?.files[$0] == replacing[$0] }) else {
            throw MediaError.message("这集已有关联文件，请先在本地媒体中核对。")
        }
        let replaced = files.compactMap { number, next -> SavedFile? in
            guard let old = previous?.files[number], old.storageKey != next.storageKey else { return nil }
            return old
        }
        try ensureNotPlaying(replaced)
        library.edit(show) { entry in
            if entry.show.isPersonal {
                entry.show.episodeCount = max(entry.show.episodeCount ?? 0, files.keys.max() ?? 0)
            }
            for (n, file) in files {
                entry.files[n] = file
                entry.remember(.file, episode: n)
            }
        }
        revision += 1
        let number = revision
        do {
            try await disk.save(library, revision: number)
        } catch {
            if revision == number {
                library.entries[show.id] = previous
            } else {
                library.edit(show) { item in
                    for (n, file) in files where item.files[n] == file {
                        item.files[n] = previous?.files[n]
                        item.sourceChoices?[n] = previous?.sourceChoices?[n]
                    }
                }
                persist()
            }
            throw error
        }
        for old in library.unreferencedFiles(replaced) {
            if let location = LocalFiles.location(old) {
                try? FileManager.default.removeItem(at: location)
                await MovieFrames.shared.remove(old)
            }
        }
    }

    func importFiles(
        _ urls: [URL], to show: Show, from start: Int, replacing: [Int: SavedFile] = [:],
        folder: FolderSelection? = nil, storage: OverlayFiles = .shared,
        confirmTracks: LocalFiles.ConfirmTracks? = nil,
        progress: ((Int) -> Void)? = nil, copying: ((_ copy: Progress, _ matroska: Bool) -> Void)? = nil,
        preparing: (@MainActor @Sendable (Double) -> Void)? = nil
    ) async throws {
        guard !urls.isEmpty else { throw MediaError.message("请选择要导入的视频。") }
        let order: FolderSelection.Order?
        if let folder {
            guard Set(urls) == folder.selected, urls.count == folder.selected.count else {
                throw MediaError.message("所选的视频有变化，请重新确认。")
            }
            let taken = Set(library.entries[show.id]?.files.keys.map { $0 } ?? [])
            let result = folder.order(from: start, occupied: taken)
            if let issue = result.issue { throw MediaError.message(issue) }
            guard result.numbers.count == urls.count else { throw MediaError.unexpectedData }
            order = result
        } else if (1...100_000).contains(start), urls.count <= 100_001 - start {
            order = nil
        } else {
            throw MediaError.message("无法导入这些集数。")
        }
        var added: [Int: SavedFile] = [:]
        var tracks: [OverlayKey: UUID] = [:]
        // Child file URLs depend on the folder picker's access for the entire operation.
        defer { withExtendedLifetime(folder) {} }
        do {
            for (index, url) in urls.sorted(by: MovieFolder.before).enumerated() {
                try Task.checkCancellation()
                let number = order?.numbers[url] ?? (start + index)
                var subtitle: OverlayFiles.PreparedSubtitle?
                if let caption = folder?.subtitles[url] {
                    let key = OverlayKey(show: show.id, episode: number, kind: .subtitle)
                    subtitle = try await storage.prepareSubtitle(caption, at: key)
                    try Task.checkCancellation()
                }
                let copy = Progress(totalUnitCount: -1)
                copying?(copy, url.pathExtension.lowercased() == "mkv")
                added[number] = try await LocalFiles.importMovie(
                    url, confirmTracks: confirmTracks, copyProgress: copy,
                    progress: { value in await preparing?(value) })
                if let subtitle {
                    tracks[subtitle.key] = try await storage.importSubtitle(subtitle)
                }
                progress?(index + 1)
            }
            try Task.checkCancellation()
            try await attachFiles(added, to: show, replacing: replacing)
        } catch {
            for (key, id) in tracks { try? await storage.remove(key, id: id) }
            for file in added.values {
                if let url = LocalFiles.location(file) { try? FileManager.default.removeItem(at: url) }
            }
            throw error
        }
    }

    func launchInfuse(_ info: InfuseTicket, for show: Show, episode: Int) async -> Bool {
        ticket = (info, show, episode)
        if await openExternalURL(info.link) { return true }
        if ticket?.0.id == info.id { ticket = nil }
        return false
    }

    func receive(_ url: URL) {
        if url.isFileURL {
            do { receiveMovies([try IncomingMovie(opening: url)]) } catch { notice = readableError(error) }
            return
        }
        guard let (token, show, episode) = ticket, let result = token.callback(url) else { return }
        ticket = nil
        switch result {
        case .closed(let seconds):
            let previous = library.entries[show.id]?.progress[episode]
            edit(show) {
                $0.record(.init(episode: episode, elapsed: Double(seconds), duration: previous?.duration ?? 0))
            }
        case .failed: notice = "Infuse 没有成功播放。可以用内置播放器重试。"
        }
    }
}
