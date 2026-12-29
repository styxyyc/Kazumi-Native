import AppKit
import AVFoundation
import KazumiCore
import XCTest

@testable import Kazumi

@MainActor final class MacWorkflowTests: XCTestCase {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private var path: URL { folder.appending(path: "library.json") }

    private func prepare() throws -> [URL] {
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let movies = ["湖畔 E2", "湖畔 E10"].map { folder.appending(path: $0 + ".mp4") }
        for file in movies { try FileManager.default.copyItem(at: sample, to: file) }
        try "1\n00:00:00,500 --> 00:00:32,000\n傍晚的湖面\n"
            .write(to: folder.appending(path: "湖畔 E2.zh-Hans.srt"), atomically: true, encoding: .utf8)
        return movies
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw MediaError.message("等待 Mac 工作区状态超时") }
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    func testFinderBatchesFilesEvenWhenAnotherSheetIsOpen() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try prepare()
        let workspace = MacWorkspace(app: AppModel(store: path))
        let app = workspace.app
        app.sheet = .open
        for url in urls.reversed() { workspace.open(url) }
        try await wait { app.receivedVideos.count == 2 }
        XCTAssertEqual(app.sheet?.id, "open")
        app.sheet = nil
        app.sheetClosed()
        guard case .incoming(let batch) = app.sheet else { return XCTFail("未显示 Finder 的多文件预览") }
        XCTAssertEqual(batch.movies.map(\.url), urls)
        app.sheet = nil
        app.sheetClosed()
        XCTAssertTrue(app.library.entries.isEmpty)
        XCTAssertTrue(workspace.canOpen)
        workspace.receive(urls + [path])
        XCTAssertNotNil(app.notice)
        XCTAssertNil(app.sheet)
        XCTAssertTrue(app.receivedVideos.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
    }

    func testFolderPlaybackQuitReopenAndRemoveCopies() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let originals = try prepare()
        let sampleBytes = try Data(contentsOf: originals[0])
        let first = MacWorkspace(app: AppModel(store: path))
        first.scanning = folder
        await first.scan(folder)
        guard case .folder(let found) = first.app.sheet else { return XCTFail("文件夹扫描失败") }
        XCTAssertNil(first.scanning)
        let selection = FolderSelection(found)
        XCTAssertEqual(selection.movies.map(\.lastPathComponent), originals.map(\.lastPathComponent))
        XCTAssertEqual(selection.subtitles.count, 1)
        let show = Show.personal(title: "湖畔", count: 2)
        try await first.app.importFiles(selection.movies, to: show, from: 1, folder: selection)
        let copies = LocalMedia(first.app.library).copies
        XCTAssertEqual(copies.count, 2)
        first.app.play(show, episode: 1)
        XCTAssertNil(first.app.playback)
        first.app.sheetClosed()
        let queue = try XCTUnwrap(first.app.playback)
        first.play(queue)
        defer { first.closePlayer() }
        let player = try XCTUnwrap(first.player)
        first.play(queue)
        XCTAssertTrue(first.player === player)
        try await wait { player.engine.playing && player.overlays.subtitle != nil }
        XCTAssertTrue(player.overlays.externalSubtitle)
        XCTAssertThrowsError(try first.app.ensureNotPlaying(copies.map(\.file)))
        player.play(false)
        player.seek(to: 11.5)
        player.select(1)
        try await wait { player.track.number == 2 && player.engine.playing && !player.overlays.loading }
        XCTAssertNil(player.overlays.subtitle)
        player.play(false)
        player.seek(to: 17)
        first.closePlayer()
        try await first.app.flushLibrary()
        XCTAssertNil(first.app.playback)
        XCTAssertNil(first.player)
        let reopened = MacWorkspace(app: AppModel(store: path))
        let saved = try XCTUnwrap(reopened.app.library.entries[show.id])
        XCTAssertEqual(saved.nextEpisode, 2)
        XCTAssertEqual(try XCTUnwrap(saved.progress[1]).elapsed, 11.5, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(saved.progress[2]).elapsed, 17, accuracy: 0.5)
        reopened.app.play(show)
        reopened.play(try XCTUnwrap(reopened.app.playback))
        defer { reopened.closePlayer() }
        let resumed = try XCTUnwrap(reopened.player)
        try await wait { resumed.engine.playing && resumed.engine.position >= 16.9 }
        resumed.play(false)
        XCTAssertEqual(resumed.track.number, 2)
        XCTAssertEqual(resumed.engine.position, 17, accuracy: 1)
        reopened.closePlayer()
        try await reopened.app.removeCopies(copies)
        for copy in copies { XCTAssertNil(LocalFiles.location(copy.file)) }
        for file in originals { XCTAssertEqual(try Data(contentsOf: file), sampleBytes) }
        try await reopened.app.flushLibrary()
        XCTAssertNotNil(try LibraryDisk.load(path).entries[show.id]?.progress[2])
    }

    func testCancelledFolderScanAndDiagnosticDoNotModifyLibrary() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try prepare()
        let workspace = MacWorkspace(app: AppModel(store: path))
        await workspace.scan(folder)
        XCTAssertNil(workspace.app.sheet)
        workspace.preview()
        workspace.play(try XCTUnwrap(workspace.app.playback))
        defer { workspace.closePlayer() }
        let player = try XCTUnwrap(workspace.player)
        try await wait { player.engine.playing }
        player.seek(to: 15)
        workspace.closePlayer()
        try await workspace.app.flushLibrary()
        XCTAssertTrue(workspace.app.library.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
    }

    func testSliderKeepsPlaybackKeysUntilFocusLeaves() {
        let slider = MacInputContext(
            playerIsKey: true, firstResponder: NSSlider(frame: .zero), modal: false, voiceOver: false)
        for key in [MacPlayerKey.back, .forward, .quieter, .louder, .toggle, .mute, .fullScreen, .escape] {
            XCTAssertEqual(slider.route(key, modified: false, repeating: false), .passThrough)
        }
        XCTAssertFalse(slider.allowsShortcuts)
        let picture = MacInputContext(playerIsKey: true, firstResponder: nil, modal: false, voiceOver: false)
        XCTAssertEqual(picture.route(.toggle, modified: false, repeating: false), .perform(.toggle))
        let sheet = MacInputContext(playerIsKey: true, firstResponder: nil, modal: true, voiceOver: false)
        XCTAssertEqual(sheet.route(.toggle, modified: false, repeating: false), .passThrough)
    }

    func testPlayerWindowPolicyAndKeyMap() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.collectionBehavior = [.auxiliary, .fullScreenAuxiliary, .participatesInCycle]
        let workspace = MacWorkspace(app: AppModel(store: path))
        workspace.connectPlayerWindow(window)
        XCTAssertTrue(workspace.videoWindow === window)
        XCTAssertTrue(window.collectionBehavior.contains([.fullScreenPrimary, .participatesInCycle]))
        XCTAssertFalse(window.collectionBehavior.contains(.fullScreenAuxiliary))
        let action = MacVideoSurface.Surface.key
        XCTAssertEqual(action(49, " "), .toggle)
        XCTAssertEqual(action(53, nil), .escape)
        XCTAssertEqual(action(123, nil), .back)
        XCTAssertEqual(action(124, nil), .forward)
        XCTAssertEqual(action(125, nil), .quieter)
        XCTAssertEqual(action(126, nil), .louder)
        XCTAssertEqual(action(3, "F"), .fullScreen)
        XCTAssertEqual(action(46, "m"), .mute)
        XCTAssertNil(action(36, "\r"))
    }
}
