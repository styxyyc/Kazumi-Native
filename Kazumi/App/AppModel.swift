import Foundation
import KazumiCore
import SwiftUI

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
    private let router = PlaybackRouter()
    var sheet: AppSheet? {
        get { router.sheet }
        set { router.sheet = newValue }
    }
    var playback: Playlist? {
        get { router.playback }
        set { router.playback = newValue }
    }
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
    let ruleSetup = RuleSetup()
    // Alternate, isolated libraries need no system download sessions.
    var downloads: DownloadCenter { .shared }
    #else
    let downloads = DownloadCenter.shared
    #endif
    let ruleTransport: any RuleTransport
    @ObservationIgnored var resolveTrack: @MainActor (PlayTrack) async throws -> URL = { try await $0.resolve() }
    var sourceLookup: PlaybackLookup? { router.sourceLookup }
    var resolving: Bool { sourceLookup != nil }
    private(set) var receivedVideos: [IncomingMovie] = []
    private let persistence: LibraryPersistence
    private var storageProblem: Bool { persistence.blocked }
    var canSyncLibrary: Bool { !storageProblem }
    private let external = ExternalPlaybackLink()
    @ObservationIgnored var openExternalURL: (URL) async -> Bool = ExternalPlaybackLink.open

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
        var loaded = MediaLibrary()
        persistence = LibraryPersistence(file: store, library: &loaded)
        if !storageProblem {
            library = loaded
        } else {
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
        persistence.enqueue(library) { [weak self] in self?.notice = $0 }
    }

    #if os(macOS)
    func flushLibrary() async throws {
        try await persistence.flush { library }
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
        let write = try persistence.prepare(merged)
        try await write.save()
        guard persistence.current(write) else {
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
        guard let show = reminders.opened, playback == nil, sheet == nil, !router.hasPending, !resolving else { return }
        reminders.opened = nil
        let target =
            library.entries[show.id]?.show ?? discovery.items.days.lazy.flatMap(\.shows).first { $0.id == show.id }
            ?? show
        tab = .schedule
        schedulePath = [.show(target)]
    }

    func handleShortcut() {
        guard let request = shortcuts.pending, sheet == nil, !router.hasPending, !resolving, notice == nil else {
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
        let item = library.entries[show.id] ?? LibraryEntry(show: show)
        router.play(
            item: item, show: show, episode: episode, episodes: episodes, restart: restart, action: action,
            route: network.route, ruleStore: ruleStore, ruleTransport: ruleTransport,
            lastRule: library.lastPlayedRuleID, preferredSource: preferredSource,
            report: { notice = $0 }, record: { [weak self] start, id, failure in
                self?.network.recordLookup(since: start, playlist: id, failure: failure)
            }, start: { [weak self] queue in self?.start(queue) })
    }

    func updatePlayingQueue(_ queue: Playlist, replacing id: UUID) {
        router.updatePlayingQueue(queue, replacing: id)
    }

    func cancelLookup() { router.cancelLookup() }
    func chooseSourceInstead() { router.chooseSourceInstead() }

    func playAfterSetup(_ request: PlayRequest) {
        guard case .sources(let presented) = sheet, presented.id == request.id,
            request.action == .play, request.show.id > 0, ruleStore.automaticMatching, !ruleStore.enabled.isEmpty
        else { return }
        router.deferMatch(request)
    }

    func start(_ queue: Playlist) {
        guard router.route(queue) == .enqueue else { return }
        do {
            try downloads.enqueue(queue.tracks[queue.initial], show: queue.show)
        } catch { notice = readableError(error) }
    }

    func sheetClosed() {
        switch router.sheetClosed() {
        case .presented: break
        case .match(let request):
            play(request.show, episode: request.number, episodes: request.episodes, restart: request.restart)
        case .idle: presentReceivedVideos()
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
        guard sheet == nil, !router.hasPending, !resolving, notice == nil, !receivedVideos.isEmpty
        else { return }
        sheet = .incoming(IncomingBatch(receivedVideos))
        receivedVideos.removeAll()
    }

    func attachFiles(_ files: [Int: SavedFile], to show: Show, replacing: [Int: SavedFile] = [:]) async throws {
        guard !storageProblem else { throw MediaError.message("媒体库无法保存，请先恢复数据。") }
        try await MovieAttachment.commit(
            files, to: show, replacing: replacing, persistence: persistence,
            current: { library }, publish: { library = $0 }, check: ensureNotPlaying, persist: persist)
    }

    func importFiles(
        _ urls: [URL], to show: Show, from start: Int, replacing: [Int: SavedFile] = [:],
        folder: FolderSelection? = nil, storage: OverlayFiles = .shared,
        confirmTracks: LocalFiles.ConfirmTracks? = nil,
        progress: ((Int) -> Void)? = nil, copying: ((_ copy: Progress, _ matroska: Bool) -> Void)? = nil,
        preparing: (@MainActor @Sendable (Double) -> Void)? = nil
    ) async throws {
        try await MovieImportTransaction.run(
            urls, to: show, from: start, occupied: Set(library.entries[show.id]?.files.keys.map { $0 } ?? []),
            folder: folder, storage: storage, confirmTracks: confirmTracks, progress: progress,
            copying: copying, preparing: preparing
        ) { added in
            try await attachFiles(added, to: show, replacing: replacing)
        }
    }

    func launchInfuse(_ info: InfuseTicket, for show: Show, episode: Int) async -> Bool {
        await external.launchInfuse(info, for: show, episode: episode, openExternalURL: openExternalURL)
    }

    func receive(_ url: URL) {
        if url.isFileURL {
            do { receiveMovies([try IncomingMovie(opening: url)]) } catch { notice = readableError(error) }
            return
        }
        external.receive(url, library: library, edit: { show, change in edit(show, change) }, report: { notice = $0 })
    }
}
