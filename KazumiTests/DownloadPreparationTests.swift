import Foundation
import XCTest
import KazumiCore
@testable import Kazumi

@MainActor
final class DownloadPreparationTests: XCTestCase {
    private final class Gate { var isOpen = false }
    private let show = Show(id: 9123, title: "分集下载测试", episodeCount: 12)

    func testEpisodeLabelsKeepTitlesAndOffsets() throws {
        let url = try XCTUnwrap(URL(string: "https://media.example.org/test.mp4"))
        func title(_ name: String) -> String? {
            PlayTrack(number: 1, name: name, url: url, rule: nil, provider: "测试").episodeTitle
        }
        for bare in ["01", "第 1 集", "第１集", "EP01", "Episode 1", "第01話"] {
            XCTAssertNil(title(bare))
        }
        XCTAssertEqual(title("第 13 集"), "第 13 集")
        XCTAssertEqual(title("第一缕晨光"), "第一缕晨光")
    }

    func testSelectionExcludesFilesActiveJobsAndRepeats() throws {
        let url = try XCTUnwrap(URL(string: "https://media.example.org/a.mp4?temporary=omit"))
        func track(_ n: Int, _ address: URL? = nil) -> PlayTrack {
            .init(number: n, name: "", url: address ?? url, rule: nil, provider: "测试")
        }
        var media = MediaLibrary()
        media.edit(show) {
            $0.files[1] = SavedFile(name: "A.mp4", displayName: "A", bytes: 100, downloaded: false)
        }
        let jobs = [
            DownloadJob(id: UUID(), show: show, number: 2, state: .queued),
            DownloadJob(id: UUID(), show: show, number: 3, state: .transferring),
            DownloadJob(id: UUID(), show: show, number: 4, state: .verifying),
            DownloadJob(id: UUID(), show: show, number: 5, state: .failed),
            DownloadJob(id: UUID(), show: show, number: 6, state: .paused),
            DownloadJob(id: UUID(), show: Show(id: 9124, title: "另一部作品"), number: 7, state: .transferring),
        ]
        let snapshot = OfflineEpisodes(showID: show.id, library: media, jobs: jobs)
        XCTAssertEqual(snapshot.availability(track(1)), .local)
        XCTAssertEqual(snapshot.availability(track(5)), .retry)
        XCTAssertEqual(snapshot.availability(track(7)), .available)
        let inputs = (1...7).map { track($0) } + [track(7), track(8, URL(filePath: "/local.mp4")), track(0)]
        XCTAssertEqual(snapshot.eligible(inputs).map(\.number), [5, 7])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(jobs), as: UTF8.self).contains("temporary"))
    }

    func testResolverLimitAndCancellation() async throws {
        let items = (1...7).map { _ in UUID() }
        let queue = DownloadPreparation()
        var starts: [Int] = []
        var finishes: [Int] = []
        var active = 0
        var peak = 0
        let gate = Gate()
        for (number, id) in items.enumerated() {
            queue.add(id) {
                active += 1
                peak = max(peak, active)
                starts.append(number)
                defer { active -= 1 }
                while !gate.isOpen && !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                if !Task.isCancelled { finishes.append(number) }
            }
        }
        let deadline = Date().addingTimeInterval(5)
        while starts.count < 2 && Date() < deadline { try await Task.sleep(for: .milliseconds(12)) }
        XCTAssertEqual(starts, [0, 1])
        queue.cancel(items[2])
        queue.cancel(items[0])
        while starts.count < 3 && Date() < deadline { try await Task.sleep(for: .milliseconds(12)) }
        XCTAssertEqual(starts, [0, 1, 3])
        gate.isOpen = true
        while finishes.count < 5 && Date() < deadline { try await Task.sleep(for: .milliseconds(12)) }
        XCTAssertEqual(peak, 2)
        XCTAssertEqual(active, 0)
        XCTAssertEqual(finishes.sorted(), [1, 3, 4, 5, 6])
    }

    func testChoosingDownloadsNeverStartsPlayback() throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = AppModel(store: folder.appending(path: "test.json"))
        app.play(show, episode: 1, action: .chooseDownloads)
        guard case .sources(let request) = app.sheet else { return XCTFail("没有进入选源") }
        XCTAssertTrue(request.download)
        app.sheet = nil
        let url = try XCTUnwrap(URL(string: "https://media.example.org/movie.mp4"))
        app.library.edit(show) {
            $0.links[2] = url; $0.links[3] = url
        }
        app.play(show, episode: 1, action: .chooseDownloads)
        guard case .downloads(let queue) = app.sheet else { return XCTFail("没有进入批量下载") }
        XCTAssertEqual(queue.tracks.map(\.number), [2, 3])
        XCTAssertNil(app.playback)
        XCTAssertEqual(queue.request.action, .chooseDownloads)
    }
}
