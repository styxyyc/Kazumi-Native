import AppKit
import KazumiCore
import SwiftUI
import UserNotifications

/// The library and the player can both be visible, but they share one writer
/// and only one session may publish media commands or play audio.
@MainActor @Observable
final class MacWorkspace {
    let app: AppModel
    let icon = MacIconSelection()
    var didLaunch = false
    private(set) var player: PlaybackSession?
    var choosingFiles = false
    var choosingFolder = false
    var scanning: URL?
    var homePath: [Destination] = []
    var searchPath: [Destination] = []
    var searchFocus = UUID()
    @ObservationIgnored private var pendingMovies: [IncomingMovie] = []
    @ObservationIgnored private var batchTask: Task<Void, Never>?
    @ObservationIgnored weak var videoWindow: NSWindow?

    init(app: AppModel = AppModel()) { self.app = app }

    var canOpen: Bool {
        app.sheet == nil && app.notice == nil && !app.resolving && !choosingFiles && !choosingFolder && scanning == nil
    }

    // History, favorites, local media and individual lists are sidebar roots.
    // Pop only the detail routes above the selected root.
    var libraryRoot: Destination? {
        switch app.libraryPath.first {
        case .history, .favorites, .group, .storage: app.libraryPath.first
        default: nil
        }
    }

    var browserPath: Binding<[Destination]> {
        let tab = app.tab
        let root = tab == .library ? libraryRoot : nil
        return Binding { [weak self] in
            guard let self, app.tab == tab else { return [] }
            switch tab {
            case .home: return homePath
            case .search: return searchPath
            case .schedule: return app.schedulePath
            case .library:
                guard libraryRoot == root else { return [] }
                return Array(app.libraryPath.dropFirst(root == nil ? 0 : 1))
            }
        } set: { [weak self] next in
            // SwiftUI may finish an old pop after a sidebar change.
            guard let self, app.tab == tab else { return }
            switch tab {
            case .home: homePath = next
            case .search: searchPath = next
            case .schedule: app.schedulePath = next
            case .library:
                guard libraryRoot == root else { return }
                app.libraryPath = (root.map { [$0] } ?? []) + next
            }
        }
    }

    func goBack(in focused: Binding<[Destination]>?) {
        guard canOpen, let focused, !focused.wrappedValue.isEmpty else { return }
        focused.wrappedValue.removeLast()
    }

    func show(_ tab: MainTab) {
        switch tab {
        case .home: homePath = []
        case .library: app.libraryPath = []
        case .schedule: app.schedulePath = []
        case .search: searchPath = []; searchFocus = UUID()
        }
        app.tab = tab
    }

    func preview() {
        guard let queue = Playlist.diagnostic() else { app.notice = "未找到测试片。"; return }
        app.start(queue)
    }

    func receive(_ urls: [URL]) {
        do {
            let movies = try urls.map { try IncomingMovie(opening: $0) }
            app.receiveMovies(movies)
        } catch { app.notice = readableError(error) }
    }

    // Finder can send each file in a selection as a separate open event.
    // Keep the security scopes alive and offer one naturally sorted preview.
    func open(_ url: URL) {
        guard url.isFileURL else { app.receive(url); return }
        do { pendingMovies.append(try IncomingMovie(opening: url)) } catch {
            app.notice = readableError(error)
            return
        }
        batchTask?.cancel()
        batchTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self else { return }
            let movies = pendingMovies
            pendingMovies = []
            app.receiveMovies(movies)
        }
    }

    func scan(_ url: URL) async {
        defer { if scanning == url { scanning = nil } }
        do {
            let folder = try await MovieFolder.open(url)
            guard !Task.isCancelled, scanning == url, app.sheet == nil else { return }
            app.sheet = .folder(folder)
        } catch { if !Task.isCancelled { app.notice = readableError(error) } }
    }

    func play(_ queue: Playlist) {
        guard player?.queue.id != queue.id else { return }
        player?.stop()
        let next = PlaybackSession(queue: queue)
        player = next
        next.onClose = { [weak self] in self?.videoWindow?.performClose(nil) }
        next.start(app)
    }

    // A secondary SwiftUI Window may be classified as an auxiliary window
    // after installation. A movie needs its own full-screen Space.
    func connectPlayerWindow(_ window: NSWindow) {
        videoWindow = window
        var behavior = window.collectionBehavior
        behavior.subtract([.fullScreenAuxiliary, .fullScreenNone, .auxiliary, .canJoinAllApplications])
        behavior.formUnion([.primary, .fullScreenPrimary])
        if window.collectionBehavior != behavior { window.collectionBehavior = behavior }
    }

    func toggleFullScreen() {
        guard let videoWindow, videoWindow.attachedSheet == nil else { return }
        // SwiftUI can update the window role when its Space changes.
        connectPlayerWindow(videoWindow)
        videoWindow.toggleFullScreen(nil)
    }

    func closePlayer() {
        guard let player else { return }
        player.stop()
        self.player = nil
        videoWindow = nil
        if app.playback?.id == player.queue.id { app.playback = nil }
        app.presentReceivedVideos()
    }

    func handlePendingActions() {
        app.openReminderIfReady()
        app.handleShortcut()
        app.presentReceivedVideos()
    }
}

@MainActor
final class MacDelegate: NSObject, NSApplicationDelegate {
    weak var workspace: MacWorkspace?
    private let quit = MacQuitCoordinator()

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if LocalFiles.hostsUnitTests {
            NSApp.setActivationPolicy(.accessory)
            return
        }
        #endif
        UNUserNotificationCenter.current().delegate = ReminderDelegate.shared
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let workspace else { return .terminateNow }
        quit.request {
            workspace.player?.save()
            try await workspace.app.flushLibrary()
        } quitOnFailure: { error in
            let alert = NSAlert()
            alert.messageText = "未能保存最新观看进度"
            alert.informativeText = readableError(error)
            alert.addButton(withTitle: "取消退出")
            alert.addButton(withTitle: "仍然退出")
            return alert.runModal() == .alertSecondButtonReturn
        } reply: { allowed in
            sender.reply(toApplicationShouldTerminate: allowed)
        }
        return .terminateLater
    }
}
