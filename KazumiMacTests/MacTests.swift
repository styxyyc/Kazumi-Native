import AVFoundation
import KazumiCore
import XCTest

@testable import Kazumi

@MainActor final class MacTests: XCTestCase {
    func testContinuousNumbersKeepSeasonIndexForSources() throws {
        let show = Show(id: 517, title: "暮色湖畔 第二季", episodeCount: 2)
        let first = Episode(id: 31, number: 1, title: "落日", ordinal: "13")
        let second = Episode(id: 32, number: 2, title: "渡口", ordinal: "14")
        let request = PlayRequest(show, number: 1, episodes: [first, second])
        let track = PlayTrack(number: 1, name: "落日", url: URL(filePath: "/sample.mp4"), rule: nil, provider: "本机")
        XCTAssertEqual(request.episodeCaption(track), "第 13 集（本季第 1 集）  落日")
        XCTAssertEqual(request.episodeLabel(2), "第 14 集（本季第 2 集）")
        XCTAssertEqual(first.captionWithSeason, request.episodeCaption(track))
        XCTAssertEqual(request.episodeRangeLabel(from: 1, to: 2), "第 13–14 集（本季第 1–2 集）")
        let next = PlayTrack(number: 2, name: "第 14 集", url: track.url, rule: nil, provider: "本机")
        XCTAssertEqual(request.episodeCaption(next), request.episodeLabel(2))
        let results = EpisodeSection.make([track, next], files: [:], episodes: request.episodes, query: "第 14 集")
        XCTAssertEqual(results.first?.positions, [1])
        let special = Episode(id: 33, number: 2, ordinal: "13.5")
        XCTAssertEqual(PlayRequest(show, episodes: [first, special]).episodeLabel(2), "第 13.5 集（本季第 2 集）")
        XCTAssertEqual(request.title(1), "落日")
        XCTAssertEqual(request.number, 1)
        XCTAssertEqual(track.number, 1)
        XCTAssertEqual(PlayRequest(show, episodes: [second]).episodeLabel(2), request.episodeLabel(2))
        XCTAssertEqual(PlayRequest(show).episodeLabel(1), "第 1 集")
        XCTAssertEqual(PlayRequest(show, episodes: [Episode(id: 99, number: 1)]).episodeLabel(1), "第 1 集")
    }

    func testBundledMovie() async throws {
        let queue = try XCTUnwrap(Playlist.diagnostic())
        XCTAssertTrue(queue.isTest)
        let asset = AVURLAsset(url: queue.tracks[queue.initial].url)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 40, accuracy: 0.1)
    }
}
