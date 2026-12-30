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

    func testReversedSourceKeepsCatalogTitleAndSeasonProgress() throws {
        let catalog = [Episode(id: 31, number: 1, ordinal: "13"), Episode(id: 32, number: 2, ordinal: "14")]
        let rule = try PlaybackFixture.makeRule()
        let candidate = RuleBinding(ruleID: rule.id, source: "season2", title: show.title, road: 0)
        let reversed = try [14, 13].map { number in
            SourceEpisode(name: "第\(number)集", url: try WebAddress.checked("https://demo.example.org/\(number).mp4"))
        }
        let roads = [SourceRoad(name: "A", episodes: reversed)]
        let request = PlayRequest(show, number: 1, episodes: catalog)
        let choice = try XCTUnwrap(
            SourceLineup.suggestion(for: request.number, catalog: catalog, roads: roads, candidate: candidate))
        XCTAssertEqual(choice.index, 1)
        let queue = try Playlist.provider(request, rule: rule, match: candidate, roads: roads, chooseIndex: choice.index)
        let session = PlaybackSession(queue: queue)
        XCTAssertEqual(session.track.url, reversed[1].url)
        XCTAssertEqual(session.chapter, "第 13 集（本季第 1 集）")
        XCTAssertEqual(session.chapter, catalog[0].captionWithSeason)

        let sourceURL = try WebAddress.checked("https://demo.example.org/7.mp4")
        func sourceTrack(_ name: String) -> PlayTrack {
            PlayTrack(number: 1, name: name, url: sourceURL, rule: rule, provider: rule.name)
        }
        let seventh = sourceTrack("第 7 集")
        XCTAssertEqual(request.episodeCaption(seventh), "第 13 集（本季第 1 集）  来源第 7 集")
        XCTAssertNil(request.episodeTitle(sourceTrack("EP01")))
        XCTAssertEqual(request.episodeTitle(sourceTrack("第 7 集 湖面")), "第 7 集 湖面")
        let titled = PlayRequest(show, episodes: [Episode(id: 31, number: 1, title: "第 7 集", ordinal: "13")])
        XCTAssertEqual(titled.episodeTitle(seventh), "第 7 集")
        let local = PlayTrack(number: 1, name: "第 7 集", url: folder.appending(path: "7.mp4"), rule: nil, provider: "本机")
        XCTAssertEqual(request.episodeTitle(local), "第 7 集")

        let html = """
            <ul><li><a href="/1.mp4">EP1</a></li><li><a href="/2.mp4"></a></li>
            <li><a href="/3.mp4">EP3</a></li></ul>
            """
        let mixed = try rule.parseRoads(Data(html.utf8), source: candidate.source)
        let unnamed = try Playlist.provider(request, rule: rule, match: candidate, roads: mixed, chooseIndex: 1)
        XCTAssertEqual(request.episodeCaption(unnamed.tracks[unnamed.initial]), "第 13 集（本季第 1 集）  未命名条目")

        var entry = LibraryEntry(show: show)
        entry.binding = queue.binding
        entry.record(PlaybackMark(episode: session.track.number, elapsed: 42, duration: 600))
        let restored = try JSONDecoder().decode(LibraryEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(restored.progress[1]?.elapsed, 42)
        XCTAssertNil(restored.progress[13])
        let saved = try XCTUnwrap(restored.binding)
        let next = try Playlist.provider(
            PlayRequest(show, number: 2, episodes: catalog), rule: rule, match: saved, roads: roads)
        let resumed = PlaybackSession(queue: next)
        XCTAssertEqual(resumed.track.number, 2)
        XCTAssertEqual(resumed.track.url, reversed[0].url)
        XCTAssertEqual(resumed.chapter, "第 14 集（本季第 2 集）")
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
