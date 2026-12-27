import AVFoundation
import KazumiCore
import XCTest

@testable import Kazumi

@MainActor final class MacDownloadTests: XCTestCase {
    func testOfflinePackageStaysInThisApplication() throws {
        let home = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = "Library/Caches/com.apple.nsurlsessiond/Downloads/"
        let bundle = "app.viewer.test"
        let service = URL(filePath: "/other/container/Data/" + folder + bundle)
        let movie = service.appending(path: "Offline.movpkg")
        func path(_ url: URL) -> String? { MacDownloadLocation.path(url, home: home, bundle: bundle) }
        XCTAssertNil(path(movie))
        let storage = home.appending(path: folder + bundle)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        XCTAssertEqual(path(movie), folder + bundle + "/Offline.movpkg")
        XCTAssertEqual(path(storage.appending(path: "Offline.movpkg")), path(movie))
        XCTAssertNil(path(service.deletingLastPathComponent().appending(path: "another.app/Offline.movpkg")))
        XCTAssertNil(path(service.appending(path: "../Offline.movpkg")))
        XCTAssertNil(path(service.appending(path: "Video.mp4")))
        XCTAssertNil(path(service.appending(path: "Nested/Video.movpkg")))
        XCTAssertNil(path(try XCTUnwrap(URL(string: "https://example.org/" + folder + bundle + "/Video.movpkg"))))
    }

    func testSystemDownloadsAndOfflinePlayback() async throws {
        XCTAssertTrue(LocalFiles.root.lastPathComponent.hasPrefix("KazumiUnit-"))
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:18374/"))
        let manifest = base.appending(path: "Master.m3u8")
        let response = try? await URLSession.shared.data(from: manifest)
        try XCTSkipUnless(response?.0.starts(with: Data("#EXTM3U".utf8)) == true, "需要本机 HLS 测试服务")
        let app = AppModel()
        let show = Show.personal(title: "离线播放", count: 2)
        let downloads = app.downloads
        defer {
            for job in downloads.jobs where job.show.id == show.id { downloads.cancel(job.id) }
        }
        for (offset, url) in [base.appending(path: "Dusk.mp4"), manifest].enumerated() {
            let episode = offset + 1
            let track = PlayTrack(number: episode, name: "离线样片", url: url, rule: nil, provider: "本机样片")
            try downloads.enqueue(track, show: show, resolved: url)
            XCTAssertThrowsError(try downloads.enqueue(track, show: show, resolved: url))
            // macOS may defer the background transfer for a few minutes after several runs.
            let deadline = ContinuousClock.now + .seconds(600)
            while let job = downloads.job(showID: show.id, number: episode) {
                if let failure = job.failure { throw MediaError.message(url.lastPathComponent + " " + failure) }
                guard ContinuousClock.now < deadline else {
                    throw MediaError.message(url.lastPathComponent + " 下载超时，状态 " + String(describing: job.state))
                }
                try await Task.sleep(for: .milliseconds(150))
            }
            let copy = try XCTUnwrap(app.library.entries[show.id]?.files[episode])
            let local = try XCTUnwrap(LocalFiles.location(copy))
            XCTAssertTrue(copy.downloaded)
            XCTAssertGreaterThan(copy.bytes, 0)
            XCTAssertEqual(local.pathExtension, episode == 1 ? "mp4" : "movpkg")
            let asset = AVURLAsset(url: local)
            let duration = try await asset.load(.duration)
            XCTAssertEqual(duration.seconds, 40, accuracy: 0.3)
            if episode == 2 { XCTAssertEqual(asset.assetCache?.isPlayableOffline, true) }
            app.play(show, episode: episode)
            let player = PlaybackSession(queue: try XCTUnwrap(app.playback))
            // The silent HLS fixture needs a video sink, as in the Mac playback window.
            let screen = AVPlayerLayer(player: player.engine.player)
            screen.frame = CGRect(x: 0, y: 0, width: 640, height: 360)
            player.start(app)
            defer { player.stop(); app.playback = nil }
            let ready = ContinuousClock.now + .seconds(18)
            while !screen.isReadyForDisplay || !player.engine.playing || player.engine.position < 0.25 {
                if let issue = player.issue { throw MediaError.message(issue) }
                guard ContinuousClock.now < ready else { throw MediaError.message(local.pathExtension + " 离线视频播放超时") }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(player.track.url, local)
            print("Mac offline playback", local.pathExtension, copy.bytes, duration.seconds)
        }
        let items = LocalMedia(app.library).copies.filter { $0.showID == show.id }
        XCTAssertEqual(items.count, 2)
        try await app.removeCopies(items)
        for item in items { XCTAssertNil(LocalFiles.location(item.file)) }
    }
}
