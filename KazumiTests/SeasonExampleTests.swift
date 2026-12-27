#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import AVFoundation
import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

/// Runs without a server. Scripts/DemoPackage.py --stage-tests supplies the
/// actual distribution files. A clean checkout uses an equivalent tiny season.
@MainActor final class SeasonExampleTests: XCTestCase {
    private let fm = FileManager.default
    private struct Timeout: Error {}
    private let first = "暮色湖畔 01 · 归鸟.mp4"
    private let second = "暮色湖畔 02 · 末班车.mkv"
    private let words = "暮色湖畔 01 · 归鸟.zh-Hans.srt"
    private let comments = "第 1 集弹幕.json"

    private func wait(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(24))
        while !ready() {
            if ContinuousClock.now > deadline { throw Timeout() }
            try await Task.sleep(for: .milliseconds(80))
        }
    }

    private func prepare(_ folder: URL) async throws -> Bool {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if let bundle = Bundle(for: Self.self).url(forResource: "SeasonExample", withExtension: "plist") {
            let files = try PropertyListDecoder().decode([String: Data].self, from: Data(contentsOf: bundle))
            let names = [first, second, words, comments, "体验说明.txt"]
            XCTAssertEqual(Set(files.keys), Set(names))
            for name in names {
                try XCTUnwrap(files[name]).write(
                    to: folder.appendingPathComponent(name), options: .withoutOverwriting)
            }
            print("Season sample: verified ZIP contents, \(files.count) files")
            return true
        }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        try fm.copyItem(at: source, to: folder.appendingPathComponent(first))
        let movie = try await MatroskaFixture.make(video: source, folder: folder, flacBits: 24)
        try fm.moveItem(at: movie, to: folder.appendingPathComponent(second))
        try "1\n00:00:01,200 --> 00:00:05,100\n一整天了，风终于停了。\n\n".write(
            to: folder.appendingPathComponent(words), atomically: true, encoding: .utf8)
        try #"[{"p":"0.8,5,16777215","m":"傍晚六点，湖边小站"}]"#.write(
            to: folder.appendingPathComponent(comments), atomically: true, encoding: .utf8)
        print("Season sample: locally generated test clips")
        return false
    }

    func testImportResumeAndSwitchAcrossTwoContainers() async throws {
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let source = root.appending(path: "暮色湖畔", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: root) }
        let full = try await prepare(source)
        let state = root.appendingPathComponent("library.json")
        let overlayURL = root.appending(path: "Text", directoryHint: .isDirectory)
        let storage = OverlayFiles(root: overlayURL)
        let show = Show.personal(title: "暮色湖畔")
        let plan = FolderSelection(try await MovieFolder.open(source))
        XCTAssertEqual(plan.movies.map(\.lastPathComponent), [first, second])
        XCTAssertEqual(plan.subtitles.values.map(\.lastPathComponent), [words])
        let app = AppModel(store: state)
        try await app.importFiles(plan.movies, to: show, from: 1, folder: plan, storage: storage)
        let files = try XCTUnwrap(app.library.entries[show.id]?.files)
        let copies = files.values.compactMap { LocalFiles.location($0) }
        defer { for copy in copies { try? fm.removeItem(at: copy) } }
        XCTAssertEqual(copies.map(\.pathExtension), ["mp4", "mp4"])
        app.play(show)
        let session = PlaybackSession(queue: try XCTUnwrap(app.playback), textStorage: storage)
        session.start(app)
        defer { session.stop() }
        try await wait { session.engine.playing && session.overlays.externalSubtitle }
        XCTAssertEqual(session.track.number, 1)
        XCTAssertEqual(session.overlays.subtitle?.cues.count, full ? 5 : 1)
        XCTAssertEqual(session.overlays.subtitle?.cues.first?.text, "一整天了，风终于停了。")
        try await session.overlays.importTrack(
            source.appendingPathComponent(comments),
            kind: .comments, encoding: .automatic, remember: true)
        XCTAssertEqual(session.overlays.bullets?.comments.count, full ? 7 : 1)
        session.play(false)
        session.seek(to: 14)
        try await wait { abs(session.engine.position - 14) < 0.5 }
        session.stop()
        try await wait { ((try? LibraryDisk.load(state).entries[show.id]?.progress[1]?.elapsed) ?? 0) > 13 }
        let restored = AppModel(store: state)
        restored.play(show)
        let resumed = PlaybackSession(
            queue: try XCTUnwrap(restored.playback), textStorage: OverlayFiles(root: overlayURL))
        resumed.start(restored)
        defer { resumed.stop() }
        try await wait { resumed.engine.playing && resumed.engine.position > 13 && resumed.overlays.bullets != nil }
        XCTAssertLessThan(resumed.engine.position, 22)
        XCTAssertTrue(resumed.overlays.externalSubtitle)
        resumed.seek(to: 39)
        try await wait {
            resumed.track.number == 2 && resumed.engine.playing && resumed.engine.audio.count == 2
                && !resumed.engine.subtitles.isEmpty && !resumed.overlays.loading
        }
        XCTAssertTrue(restored.library.entries[show.id]?.progress[1]?.completed == true)
        XCTAssertNil(resumed.overlays.subtitle)
        XCTAssertNil(resumed.overlays.bullets)
        let current = try XCTUnwrap(resumed.engine.player.currentItem)
        let group = try await current.asset.loadMediaSelectionGroup(for: .legible)
        let fullText = try XCTUnwrap(
            group?.options.firstIndex { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) })
        resumed.engine.select(fullText, subtitles: true)
        resumed.engine.select(1, subtitles: false)
        try await wait { resumed.engine.subtitleIndex == fullText && resumed.engine.audioIndex == 1 }
        resumed.seek(to: 19)
        try await wait { resumed.engine.position >= 19.3 && resumed.engine.playing }
        XCTAssertNil(resumed.issue)
        resumed.select(0)
        try await wait {
            resumed.engine.playing && resumed.overlays.externalSubtitle && resumed.overlays.bullets != nil
        }
        XCTAssertEqual(resumed.track.number, 1)
        XCTAssertTrue(plan.movies.allSatisfy { fm.fileExists(atPath: $0.path) })
        XCTAssertTrue(fm.fileExists(atPath: source.appendingPathComponent(words).path))
    }
}
#endif
