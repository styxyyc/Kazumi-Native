import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

@MainActor final class FolderTests: XCTestCase {
    private let fm = FileManager.default

    private func directory() throws -> URL {
        let url = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func createVideos(in root: URL, names: [String]) throws {
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        for name in names { try fm.copyItem(at: sample, to: root.appendingPathComponent(name)) }
    }

    private func caption(in root: URL, name: String, text: String = "画面字幕") throws {
        try "1\n00:00:00,000 --> 00:00:02,000\n\(text)\n\n".write(
            to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func cleanup(_ app: AppModel, show: Show) {
        for file in app.library.entries[show.id]?.files.values.map({ $0 }) ?? [] {
            if let url = LocalFiles.location(file) { try? fm.removeItem(at: url) }
        }
    }

    func testMatchOnlyDirectRegularFilesAndUnambiguousLanguageSuffixes() async throws {
        let root = try directory()
        defer { try? fm.removeItem(at: root) }
        let nested = root.appending(path: "Extras", directoryHint: .isDirectory)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try createVideos(in: nested, names: ["片头.mp4"])
        try createVideos(in: root, names: ["E2.mp4", "E10.mp4", "E1.mp4", ".隐藏.mp4"])
        try fm.createSymbolicLink(
            at: root.appendingPathComponent("引入.mp4"), withDestinationURL: nested.appendingPathComponent("片头.mp4"))
        for name in ["E2.zh-Hans.srt", "E10.srt", "E1.5.ass", "E1.en.vtt", "e1.cht.SSA", "E11.srt", "片头.ass"] {
            try caption(in: root, name: name)
        }
        let value = try await MovieFolder.open(root)
        XCTAssertEqual(value.entries.map { $0.movie.lastPathComponent }, ["E1.mp4", "E2.mp4", "E10.mp4"])
        XCTAssertEqual(value.entries[0].subtitles.count, 2)
        XCTAssertNil(value.entries[0].suggestion)
        XCTAssertEqual(value.entries[1].suggestion?.lastPathComponent, "E2.zh-Hans.srt")
        XCTAssertEqual(value.entries[2].suggestion?.lastPathComponent, "E10.srt")
        var plan = FolderSelection(value)
        XCTAssertEqual(plan.movies.compactMap { plan.subtitles[$0] }.count, 2)
        plan.toggle(value.entries[1].movie)
        XCTAssertEqual(plan.movies.map(\.lastPathComponent), ["E1.mp4", "E10.mp4"])
        XCTAssertEqual(plan.movies.compactMap { plan.subtitles[$0] }.count, 1)
        plan.toggle(value.entries[1].movie)
        XCTAssertEqual(plan.movies.compactMap { plan.subtitles[$0] }.count, 2)
    }

    func testSelectedEpisodesKeepCaptionsAfterReopening() async throws {
        let root = try directory()
        defer { try? fm.removeItem(at: root) }
        let store = root.appendingPathComponent("library.json")
        let app = AppModel(store: store)
        let show = Show.personal(title: "测试")
        defer { cleanup(app, show: show) }
        let location = root.appending(path: "tracks", directoryHint: .isDirectory)
        let storage = OverlayFiles(root: location)
        try createVideos(in: root, names: ["E2.mp4", "E1.mp4", "E10.mp4"])
        try caption(in: root, name: "E2.srt")
        try caption(in: root, name: "E10.en.srt", text: "Evening")
        let folder = try await MovieFolder.open(root)
        var plan = FolderSelection(folder)
        plan.toggle(folder.entries[0].movie)
        try await app.importFiles(plan.movies, to: show, from: 4, folder: plan, storage: storage)
        XCTAssertEqual(app.library.entries[show.id]?.files.keys.sorted(), [4, 5])
        XCTAssertEqual(app.library.entries[show.id]?.files[5]?.displayName, "E10.mp4")
        let reopened = OverlayFiles(root: location)
        let loaded = try await reopened.load(.init(show: show.id, episode: 5, kind: .subtitle))
        guard case .subtitle(let track) = loaded?.1 else { return XCTFail("未找到第 5 集字幕") }
        XCTAssertEqual(track.cues.first?.text, "Evening")
        XCTAssertTrue(loaded?.0.enabled == true)
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("E10.en.srt").path))
    }

    func testKeepNumbersFromFilenamesAndFillGapsWithoutReplacingLocalCopies() async throws {
        let root = try directory()
        defer { try? fm.removeItem(at: root) }
        let state = root.appendingPathComponent("book.json")
        let app = AppModel(store: state)
        let show = Show.personal(title: "测试")
        defer { cleanup(app, show: show) }
        let storage = OverlayFiles(root: root.appending(path: "words", directoryHint: .isDirectory))
        try createVideos(in: root, names: ["S01E02.mp4", "S01E10.mp4"])
        try caption(in: root, name: "S01E10.srt", text: "第十集字幕")
        var plan = FolderSelection(try await MovieFolder.open(root))
        XCTAssertEqual(plan.order(from: 4).numbers.values.sorted(), [4, 5])
        XCTAssertTrue(plan.order(from: 4).gaps().isEmpty)
        plan.keepNumbers = true
        XCTAssertEqual(plan.order(from: 4).numbers.values.sorted(), [2, 10])
        XCTAssertEqual(plan.order(from: 4).gaps().map(\.range), [3...9])
        XCTAssertEqual(plan.order(from: 4).gaps(including: [3, 6, 7, 9]).map(\.range), [4...5, 8...8])
        XCTAssertTrue(plan.order(from: 4).gaps(including: Set(3...9)).isEmpty)
        try await app.importFiles(plan.movies, to: show, from: 1, folder: plan, storage: storage)
        let initial = try XCTUnwrap(app.library.entries[show.id])
        XCTAssertEqual(initial.nextEpisode, 2)
        XCTAssertEqual(initial.localNumbers, [2, 10])
        let caption = try await storage.load(.init(show: show.id, episode: 10, kind: .subtitle))
        guard case .subtitle(let cue) = caption?.1 else { return XCTFail() }
        XCTAssertEqual(cue.cues.first?.text, "第十集字幕")
        try createVideos(in: root, names: ["S01E04.mp4"])
        var more = FolderSelection(try await MovieFolder.open(root))
        more.keepNumbers = true
        let order = more.order(from: 11, occupied: Set(initial.files.keys))
        XCTAssertNotNil(order.issue)
        XCTAssertTrue(order.gaps().isEmpty)
        XCTAssertEqual(order.occupied.count, 2)
        do {
            try await app.importFiles(more.movies, to: show, from: 11, folder: more, storage: storage)
            XCTFail("重复的集号不得覆盖已有副本")
        } catch is MediaError {}
        more.selected.subtract(order.occupied)
        try await app.importFiles(more.movies, to: show, from: 11, folder: more, storage: storage)
        let saved = try XCTUnwrap(LibraryDisk.load(state).entries[show.id])
        XCTAssertEqual(saved.localNumbers, [2, 4, 10])
        XCTAssertEqual(saved.files[2], initial.files[2])
        XCTAssertEqual(saved.files[10], initial.files[10])
    }

    func testUnnumberedAmbiguousAndMixedSeasonsRequireAnExplicitDecision() async throws {
        let root = try directory()
        defer { try? fm.removeItem(at: root) }
        try createVideos(in: root, names: ["S01E02.mp4", "S02E03.mp4", "S01E02.m4v", "预告.mp4"])
        var plan = FolderSelection(try await MovieFolder.open(root))
        plan.keepNumbers = true
        XCTAssertTrue(plan.order(from: 1).issue?.contains("未识别") == true)
        plan.toggle(root.appendingPathComponent("预告.mp4"))
        XCTAssertTrue(plan.order(from: 1).issue?.contains("季度") == true)
        plan.toggle(root.appendingPathComponent("S02E03.mp4"))
        XCTAssertTrue(plan.order(from: 1).issue?.contains("多个文件") == true)
        plan.keepNumbers = false
        XCTAssertNil(plan.order(from: 42).issue)
        XCTAssertNotNil(plan.order(from: 100_000).issue)
    }

    func testBadSubtitleAndCancellationRollBackVideosAndTracks() async throws {
        let root = try directory()
        defer { try? fm.removeItem(at: root) }
        let app = AppModel(store: root.appendingPathComponent("library.json"))
        let show = Show.personal(title: "测试")
        defer { cleanup(app, show: show) }
        let storage = OverlayFiles(root: root.appending(path: "tracks", directoryHint: .isDirectory))
        let media = try LocalFiles.mediaDirectory()
        let before = Set(try fm.contentsOfDirectory(atPath: media.path))
        try createVideos(in: root, names: ["E1.mp4", "E2.mp4"])
        try caption(in: root, name: "E1.srt")
        try Data("损坏".utf8).write(to: root.appendingPathComponent("E2.srt"))
        let plan = FolderSelection(try await MovieFolder.open(root))
        var copiesStarted = 0
        do {
            try await app.importFiles(
                plan.movies, to: show, from: 1, folder: plan, storage: storage,
                copying: { _, _ in copiesStarted += 1 })
            XCTFail("无效字幕不应成为已保存副本")
        } catch { XCTAssertTrue(readableError(error).contains("E2.srt")) }
        XCTAssertEqual(copiesStarted, 1, "第 2 集字幕损坏时应只开始复制第 1 集")
        let afterFailure = try await storage.usage()
        XCTAssertEqual(afterFailure, 0)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: media.path)), before)
        XCTAssertTrue(app.library.entries.isEmpty)
        try caption(in: root, name: "E2.srt")
        let importing = Task { @MainActor in
            try await app.importFiles(plan.movies, to: show, from: 1, folder: plan, storage: storage) { n in
                if n == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do { try await importing.value; XCTFail("取消后仍完成") } catch is CancellationError {}
        let afterCancel = try await storage.usage()
        XCTAssertEqual(afterCancel, 0)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: media.path)), before)
        XCTAssertTrue(app.library.entries.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("E1.srt").path))
    }

    func testPreexistingSubtitleIsNeverReplaced() async throws {
        let root = try directory()
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("E1.srt")
        let key = OverlayKey(show: -986, episode: 1, kind: .subtitle)
        let storage = OverlayFiles(root: root.appending(path: "tracks", directoryHint: .isDirectory))
        try caption(in: root, name: "E1.srt", text: "原字幕")
        let first = try await storage.prepareSubtitle(file, at: key)
        try caption(in: root, name: "E1.srt", text: "替换")
        let second = try await storage.prepareSubtitle(file, at: key)
        let original = try await storage.importSubtitle(first)
        do {
            _ = try await storage.importSubtitle(second)
            XCTFail("不应覆盖之前的字幕")
        } catch { XCTAssertTrue(readableError(error).contains("已有字幕")) }
        let saved = try await storage.load(key)
        guard case .subtitle(let track) = saved?.1 else { return XCTFail() }
        XCTAssertEqual(saved?.0.id, original)
        XCTAssertEqual(track.cues.first?.text, "原字幕")
    }
}
