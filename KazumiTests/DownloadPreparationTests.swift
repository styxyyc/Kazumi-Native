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
            $0.files[9] = SavedFile(name: "B.mp4", displayName: "B", bytes: 100, downloaded: true)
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
        XCTAssertEqual(jobs.filter(\.canPause).map(\.number), [2, 3, 7])
        XCTAssertEqual(jobs.filter(\.canResume).map(\.number), [6])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(jobs), as: UTF8.self).contains("temporary"))

        let failed = [1, 2, 3, 4, 6, 8, 9, 50, 50, 75].map {
            DownloadJob(id: UUID(), show: show, number: $0, state: .failed)
        }
        let other = DownloadJob(id: UUID(), show: Show(id: 9124, title: "另一部作品"), number: 7, state: .failed)
        let current = OfflineEpisodes(showID: show.id, library: media, jobs: jobs + failed + [other])
        let invalid = try XCTUnwrap(URL(string: "http://media.example.org/blocked"))
        // Episode 5 failed, but is absent from this road. Episode 50 starts page two.
        let firstPage = (1...25).filter { $0 != 5 }.map { track($0, $0 == 8 ? invalid : nil) }
        XCTAssertNil(current.retrySelection(in: firstPage))
        let tracks = firstPage + [track(50), track(50)] + (51...75).map { track($0) }
        let retry = try XCTUnwrap(current.retrySelection(in: tracks))
        XCTAssertEqual(retry.numbers, [50, 75])
        XCTAssertEqual(retry.firstIndex, 24)
    }

    #if DEBUG && targetEnvironment(simulator)
    func testPauseShowAcrossPreparationAndSystemTransfer() async throws {
        let root = try XCTUnwrap(URL(string: "http://127.0.0.1:18374/"))
        let request = URLRequest(url: root.appending(path: "ready"), timeoutInterval: 2)
        let ready = try? await URLSession.shared.data(for: request).0
        try XCTSkipUnless(ready == Data("kazumi-local-v1".utf8), "需要本机 OfflineFixture 服务")
        let app = AppModel()
        let center = app.downloads
        let other = Show(id: 9124, title: "另一部作品", episodeCount: 1)
        defer {
            for job in app.downloads.jobs where job.show.id == show.id || job.show.id == other.id {
                center.cancel(job.id)
            }
        }
        let gate = Gate()
        var resolutions = [Int]()
        app.resolveTrack = { track in
            resolutions.append(track.number)
            while (2...3).contains(track.number) && !gate.isOpen && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(10))
            }
            return track.url  // A cancelled resolver can still deliver its result.
        }
        func states(_ series: Show) -> [DownloadJob.State] {
            center.jobs.filter { $0.show.id == series.id }.map(\.state)
        }
        func waitFor(_ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(15)
            while !condition() {
                guard ContinuousClock.now < deadline else { throw MediaError.message("下载状态或进度未按预期变化") }
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        for (series, number) in [(show, 1), (show, 2), (show, 3), (show, 4), (other, 1)] {
            let track = PlayTrack(
                number: number, name: "", url: root.appending(path: "Slow.mp4"), rule: nil, provider: "本机样片")
            try center.enqueue(track, show: series)
        }
        try await waitFor { states(show) == [.transferring, .connecting, .connecting, .queued] }
        center.setPaused(true, showID: show.id)
        try await waitFor { states(other) == [.transferring] }
        XCTAssertEqual(states(show), [.paused, .paused, .paused, .paused])
        XCTAssertFalse(resolutions.contains(4))

        let first = try XCTUnwrap(center.job(showID: show.id, number: 1))
        let second = try XCTUnwrap(center.job(showID: other.id, number: 1))
        center.toggle(second.id)
        gate.isOpen = true
        center.setPaused(false, showID: show.id)
        try await waitFor {
            states(show) == [.transferring, .transferring, .transferring, .transferring]
                && (center.job(showID: self.show.id, number: 1)?.fraction ?? 0) > first.fraction
        }
        XCTAssertEqual(states(other), [.paused])
        XCTAssertEqual(resolutions.sorted(), [1, 1, 2, 2, 3, 3, 4])
        center.setPaused(false, showID: other.id)
        XCTAssertEqual(states(other), [.transferring])
    }
    #endif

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
