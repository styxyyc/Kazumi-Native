import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

@MainActor
final class IncomingMovieTests: XCTestCase {
    private var sample: URL {
        get throws { try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4")) }
    }

    func testReceivedMoviesAreDeferredAndStagedTemporarily() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try sample
        let originalBytes = try Data(contentsOf: file)
        var movie: IncomingMovie? = try await Task.detached { try IncomingMovie.stage(file) }.value
        let copy = try XCTUnwrap(movie?.url)
        XCTAssertNotEqual(copy, file)
        XCTAssertEqual(try Data(contentsOf: copy), originalBytes)
        movie = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(try Data(contentsOf: file), originalBytes)
        let app = AppModel(store: folder.appending(path: "library.json"))
        app.sheet = .settings
        app.receive(file)
        XCTAssertEqual(app.sheet?.id, "settings")
        XCTAssertEqual(app.receivedVideos.count, 1)
        app.sheet = nil
        app.playback = Playlist.diagnostic()
        app.presentReceivedVideos()
        #if os(iOS)
        XCTAssertNil(app.sheet)
        app.playback = nil
        app.presentReceivedVideos()
        #else
        // The Mac library can present its own import sheet while a separate player is open.
        XCTAssertNotNil(app.playback)
        #endif
        guard case .incoming(let batch) = app.sheet else { return XCTFail("没有出现视频导入确认页") }
        XCTAssertEqual(batch.movies.first?.url, file)
        XCTAssertTrue(app.receivedVideos.isEmpty)
        XCTAssertTrue(app.library.entries.isEmpty)
        XCTAssertThrowsError(try IncomingMovie(opening: URL(string: "https://media.example.org/a.mp4")!))
        XCTAssertThrowsError(try IncomingMovie(opening: folder.appendingPathComponent("unrelated.txt")))
    }

    func testNaturalOrderAndInvalidBatchRollback() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = AppModel(store: folder.appending(path: "library.json"))
        let show = Show(id: -1057, title: "剧集", episodeCount: 2)
        defer {
            for file in app.library.entries[show.id]?.files.values.map({ $0 }) ?? [] {
                if let location = LocalFiles.location(file) { try? fm.removeItem(at: location) }
            }
            try? fm.removeItem(at: folder)
        }
        let second = folder.appendingPathComponent("Episode2.mp4")
        let tenth = folder.appendingPathComponent("Episode10.mp4")
        try fm.copyItem(at: sample, to: second)
        try fm.copyItem(at: sample, to: tenth)
        let invalid = folder.appendingPathComponent("Video.mp4", isDirectory: true)
        try fm.createDirectory(at: invalid, withIntermediateDirectories: true)
        do {
            try await app.importFiles([second, invalid], to: show, from: 1)
            XCTFail("导入中途失败时不应部分入库")
        } catch { XCTAssertTrue(app.library.entries.isEmpty) }
        let batch = IncomingBatch(try [IncomingMovie(opening: tenth), IncomingMovie(opening: second)])
        XCTAssertEqual(batch.movies.first?.url, second)
        var counts: [Int] = []
        try await app.importFiles(batch.movies.map(\.url), to: show, from: 1) { counts.append($0) }
        XCTAssertEqual(counts, [1, 2])
        XCTAssertEqual(app.library.entries[show.id]?.files[1]?.displayName, "Episode2.mp4")
        XCTAssertEqual(app.library.entries[show.id]?.files[2]?.displayName, "Episode10.mp4")
        XCTAssertTrue(fm.fileExists(atPath: second.path))
        XCTAssertTrue(fm.fileExists(atPath: tenth.path))
    }

    func testCancellationKeepsOriginalAndPreviousAssociation() async throws {
        let library = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = library.appending(path: "library.json")
        let app = AppModel(store: store)
        let show = Show(id: -83_234, title: "测试导入", episodeCount: 2)
        let fm = FileManager.default
        defer {
            for file in app.library.entries[show.id]?.files.values.map({ $0 }) ?? [] {
                if let url = LocalFiles.location(file) { try? fm.removeItem(at: url) }
            }
            try? fm.removeItem(at: library)
        }
        let original = try sample
        let bytes = try Data(contentsOf: original)
        try await app.importFiles([original], to: show, from: 1)
        let previous = try XCTUnwrap(app.library.entries[show.id]?.files[1])
        let saved = try Data(contentsOf: store)
        let before = Set(try fm.contentsOfDirectory(atPath: LocalFiles.media.path))
        let replacement = Task { @MainActor in
            try await app.importFiles([original, original], to: show, from: 1, replacing: [1: previous]) { number in
                if number == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            try await replacement.value
            XCTFail("取消后不应保存未完成的批次")
        } catch is CancellationError {}
        XCTAssertEqual(app.library.entries[show.id]?.files[1], previous)
        XCTAssertNil(app.library.entries[show.id]?.files[2])
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        XCTAssertEqual(try Data(contentsOf: store), saved)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: LocalFiles.media.path)), before)

        let importState = MovieImport()
        var called = false
        importState.start([original], in: app, show: show, first: 2) { called = true }
        XCTAssertTrue(importState.running)
        importState.cancel()
        XCTAssertTrue(importState.cancelling)
        let end = Date().addingTimeInterval(5)
        while importState.running, Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(importState.running)
        XCTAssertNil(importState.issue)
        XCTAssertFalse(called)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: LocalFiles.media.path)), before)
    }
}
