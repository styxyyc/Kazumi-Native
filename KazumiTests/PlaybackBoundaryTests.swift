import AVFoundation
import SwiftUI
#if os(iOS)
import UIKit
#endif
import XCTest
import KazumiCore
@testable import Kazumi

@MainActor
final class PlaybackBoundaryTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString, isDirectory: true)
    private var path: URL { folder.appendingPathComponent("state.json") }
    private var movie: URL {
        get throws { try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4")) }
    }
    private let show = Show(id: -4567, title: "本地回归", episodeCount: 2)

    func testReservedLibraryWritesAndDeferredPlayback() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var library = MediaLibrary()
        let persistence = LibraryPersistence(file: path, library: &library)
        let older = try persistence.prepare(library)
        library.search("新记录")
        let newer = try persistence.prepare(library)
        try await newer.save()
        try await older.save()
        XCTAssertFalse(persistence.current(older))
        XCTAssertEqual(try LibraryDisk.load(path).searches, ["新记录"])

        let app = AppModel(store: path)
        let track = PlayTrack(number: 2, name: "第二集", url: try movie, rule: nil, provider: "本地")
        let queue = Playlist(request: PlayRequest(show, number: 2), tracks: [track], initial: 0)
        app.sheet = .sources(queue.request)
        app.start(queue)
        XCTAssertNil(app.sheet)
        XCTAssertNil(app.playback)
        app.sheetClosed()
        XCTAssertEqual(app.playback?.id, queue.id)
        app.playback = nil
        app.sheetClosed()
        XCTAssertNil(app.playback)
    }

    func testDroppingSessionRetiresItsEngineWithoutExplicitStop() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = AppModel(store: path)
        weak var commands: RemotePlayback?
        var session: PlaybackSession?
        do {
            let remote = RemotePlayback()
            commands = remote
            session = PlaybackSession(queue: try XCTUnwrap(Playlist.diagnostic()), remote: remote)
        }
        let released = { [weak session] in session == nil }
        let engine = try XCTUnwrap(session?.engine)
        session?.start(app)
        try await waitFor { engine.ready }
        session = nil
        try await waitFor { released() && commands == nil && !engine.output.hasItem }
    }

    private func waitFor(timeout: Double = 12, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end { try await Task.sleep(for: .milliseconds(100)) }
        if !condition() { XCTFail("状态没有在预期时间内到达") }
    }
}
