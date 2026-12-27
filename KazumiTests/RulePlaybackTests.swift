#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

@MainActor
final class RulePlaybackTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(
        path: UUID().uuidString, directoryHint: .isDirectory)
    private let show = Show(id: 1234567, title: "暮色湖畔", episodeCount: 2)
    private var file: URL { folder.appending(path: "library.json") }

    private func ready(_ session: PlaybackSession) async throws {
        let deadline = Date().addingTimeInterval(12)
        while Date() < deadline, session.issue == nil, !session.engine.ready {
            try await Task.sleep(for: .milliseconds(65))
        }
        XCTAssertNil(session.issue)
        XCTAssertTrue(session.engine.ready)
    }

    func testSlowResolverTimeoutReleasesWorkAndPreservesPausedPosition() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        let original = PlayTrack(number: 1, name: "第 1 集", url: clip, rule: nil, provider: "本机")
        let queue = Playlist(request: PlayRequest(show), tracks: [original], initial: 0)
        let app = AppModel(store: file)
        let session = PlaybackSession(queue: queue, resolutionLimit: .milliseconds(650))
        defer { session.stop() }
        var cancelled = false
        app.resolveTrack = { _ in
            do { try await Task.sleep(for: .seconds(15)) } catch { cancelled = true }
            // Some drivers cannot cancel synchronously. A stale result must never be applied.
            return clip
        }
        session.start(app)
        session.open(0, resume: 14, startPlaying: false)
        let initial = try XCTUnwrap(session.waitingID)
        session.continueWaiting()
        XCTAssertNotEqual(session.waitingID, initial)
        let end = ContinuousClock.now.advanced(by: .seconds(5))
        while (session.issue == nil || !cancelled) && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(55))
        }
        XCTAssertTrue(cancelled)
        XCTAssertTrue(session.issue?.contains("超时") == true)
        XCTAssertNil(session.waitingID)
        XCTAssertNil(session.resolvedURL)
        XCTAssertFalse(session.engine.ready)
        XCTAssertEqual(session.recoveryPosition, 14)
        app.resolveTrack = { _ in clip }
        session.retry()
        try await ready(session)
        XCTAssertEqual(session.engine.position, 14, accuracy: 0.3)
        XCTAssertFalse(session.engine.intendsPlayback)
        XCTAssertNil(session.waitingID)
    }

    func testBindingPlaybackAndFailedReplacementKeepsProgress() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = PlaybackFixture()
        let rule = try PlaybackFixture.makeRule()
        let rules = RuleStore(file: folder.appending(path: "rules.json"))
        try rules.install([rule])
        let app = AppModel(store: file, rules: rules, transport: fixture)
        let list = try await rule.search(show.title, using: fixture)
        let hit = try XCTUnwrap(list.first)
        let roads = try await rule.roads(source: hit.source, using: fixture)
        XCTAssertEqual(roads.count, 2)
        let binding = RuleBinding(ruleID: rule.id, source: hit.source, title: hit.title, road: 0)
        let request = PlayRequest(show)
        let queue = try Playlist.provider(request, rule: rule, match: binding, roads: roads, chooseIndex: 1)
        XCTAssertEqual(queue.tracks.map(\.number), [1, 2])
        XCTAssertEqual(queue.tracks.first?.url.path, "/a/1.mp4")
        XCTAssertEqual(queue.binding?.offset, 0)
        let movie = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        app.resolveTrack = { track in
            guard track.url.path.hasPrefix("/a/") else { throw MediaError.status(503) }
            return try PlaybackFixture.resolve(track)
        }
        let session = PlaybackSession(queue: queue)
        defer { session.stop() }
        session.start(app)
        try await ready(session)
        session.play(false)
        session.engine.seek(19.5)
        session.save()
        XCTAssertEqual(app.library.entries[show.id]?.binding?.road, 0)
        session.switchRoad(1)
        let end = Date().addingTimeInterval(10)
        while session.issue == nil, Date() < end { try await Task.sleep(for: .milliseconds(60)) }
        XCTAssertNotNil(session.issue)
        XCTAssertEqual(session.track.url.path, "/b/1.m3u8")
        XCTAssertEqual(session.chapter, "第 1 集")
        XCTAssertEqual(app.library.entries[show.id]?.binding?.road, 0)
        XCTAssertEqual(app.library.entries[show.id]?.progress[1]?.elapsed ?? 0, 19.5, accuracy: 0.3)
        app.resolveTrack = { _ in movie }
        session.retry()
        try await ready(session)
        XCTAssertFalse(session.engine.intendsPlayback)
        XCTAssertEqual(session.engine.position, 19.5, accuracy: 0.4)
        XCTAssertEqual(app.library.entries[show.id]?.binding?.road, 1)
        session.select(1)
        try await ready(session)
        XCTAssertEqual(session.track.url.path, "/b/2.m3u8")
        session.play(false)
        session.stop()
        let deadline = Date().addingTimeInterval(3)
        var saved: MediaLibrary?
        while Date() < deadline, saved?.entries[show.id]?.binding?.road != 1 {
            try await Task.sleep(for: .milliseconds(70))
            saved = try? LibraryDisk.load(file)
        }
        XCTAssertEqual(saved?.entries[show.id]?.binding?.road, 1)
        let restored = AppModel(store: file, rules: rules, transport: fixture)
        restored.play(show, episode: 1)
        let lookup = Date().addingTimeInterval(5)
        while restored.resolving, Date() < lookup { try await Task.sleep(for: .milliseconds(70)) }
        let resumed = try XCTUnwrap(restored.playback)
        XCTAssertEqual(resumed.binding?.road, 1)
        XCTAssertEqual(resumed.tracks[resumed.initial].url.path, "/b/1.m3u8")
    }
}
#endif
