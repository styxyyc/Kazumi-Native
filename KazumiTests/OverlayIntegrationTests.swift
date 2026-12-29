import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

@MainActor
final class OverlayIntegrationTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appending(
        path: UUID().uuidString, directoryHint: .isDirectory)
    private var area: URL { root.appending(path: "Text", directoryHint: .isDirectory) }
    private var srt: Data { Data("00:00:00.200 --> 00:00:05.000\n远山与湖水\n".utf8) }
    private var json: Data { Data(#"[{"p":"3.4,1,255","m":"归鸟"}]"#.utf8) }
    private var key: OverlayKey { OverlayKey(show: -24, episode: 3, kind: .subtitle) }

    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    func testDialogueReplayAndStaleResults() async throws {
        try await PlaybackLab.withSample { try await $0.dialogueReplay() }
    }
    #endif

    func testOverlayReplacementDelaysAndRemoval() async throws {
        let store = OverlayFiles(root: area)
        defer { try? FileManager.default.removeItem(at: root) }
        let (initial, _) = try await store.install(srt, at: key, encoding: .automatic, remember: true)
        let bytes = try await store.usage()
        XCTAssertGreaterThan(bytes, 0)
        do {
            _ = try await store.install(json, at: key, encoding: .automatic, remember: true)
            XCTFail("无效的字幕覆盖了可用副本")
        } catch {}
        let restored = try await store.load(key)
        XCTAssertEqual(restored?.0, initial)
        var changed = initial
        changed.offset = 2.5
        changed.enabled = false
        try await store.update(changed, at: key)
        let loaded = try await OverlayFiles(root: area).load(key)
        XCTAssertEqual(loaded?.0, changed)
        let (next, _) = try await store.install(srt, at: key, encoding: .automatic, remember: true)
        try await store.remove(key, id: initial.id)
        try await store.update(changed, at: key)
        let remaining = try await store.load(key)
        XCTAssertEqual(remaining?.0, next)
        XCTAssertNotEqual(initial.id, next.id)
        try await store.remove(key, id: next.id)
        let final = try await store.usage()
        XCTAssertEqual(final, 0)
    }

    func testExternalPlayerFailureAndMatchingCallbackOnly() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = AppModel(store: root.appendingPathComponent("library.json"))
        let media = try WebAddress.checked("https://media.example.org/1.mp4")
        let ticket = try InfuseTicket(
            url: media, title: "视频", seconds: 14, subtitle: WebAddress.checked("https://media.example.org/1.srt"))
        let item = Show(id: -567, title: "测试用")
        let response = try XCTUnwrap(
            URL(
                string:
                    "kazumi-native://infuse/success/\(ticket.id.uuidString)?lastPlayedUrl=\(media.absoluteString.queryEncoded)&position=32"
            ))
        app.openExternalURL = { _ in false }
        let missing = await app.launchInfuse(ticket, for: item, episode: 2)
        XCTAssertFalse(missing)
        app.receive(response)
        XCTAssertNil(app.library.entries[item.id])
        app.openExternalURL = { url in
            XCTAssertTrue(url.absoluteString.contains("sub="))
            return true
        }
        let installed = await app.launchInfuse(ticket, for: item, episode: 2)
        XCTAssertTrue(installed)
        app.receive(response)
        XCTAssertEqual(app.library.entries[item.id]?.progress[2]?.elapsed, 32)
        app.receive(
            try XCTUnwrap(
                URL(string: response.absoluteString.replacingOccurrences(of: "position=32", with: "position=88"))))
        XCTAssertEqual(app.library.entries[item.id]?.progress[2]?.elapsed, 32)
    }

    func testTrackIsolationAndTemporaryPlayback() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OverlayFiles(root: area)
        let engine = AppleEngine()
        let panel = EpisodeText(engine: engine, storage: store)
        let captions = root.appendingPathComponent("CC.srt")
        let bullets = root.appendingPathComponent("List.json")
        try srt.write(to: captions)
        try json.write(to: bullets)
        panel.open(show: -24, number: 3, temporary: false, restore: true)
        await panel.waitForChanges()
        try await panel.importTrack(captions, kind: .subtitle, encoding: .automatic, remember: true)
        try await panel.importTrack(bullets, kind: .comments, encoding: .automatic, remember: true)
        XCTAssertTrue(engine.externalCaptions)
        XCTAssertEqual(panel.subtitle?.text(at: 2), "远山与湖水")
        XCTAssertEqual(panel.bullets?.comments.first?.text, "归鸟")
        panel.subtitleOffset = -2.5
        panel.bulletOffset = 4.5
        panel.externalSubtitle = false
        panel.open(show: -24, number: 4, temporary: false, restore: true)
        await panel.waitForChanges()
        XCTAssertNil(panel.subtitle)
        XCTAssertNil(panel.bullets)
        XCTAssertEqual(panel.subtitleOffset, 0)
        XCTAssertFalse(engine.externalCaptions)
        // A late result from episode 3 must not appear in episode 4.
        panel.open(show: -24, number: 3, temporary: false, restore: true)
        panel.open(show: -24, number: 4, temporary: false, restore: true)
        await panel.waitForChanges()
        XCTAssertNil(panel.subtitle)
        let second = EpisodeText(engine: engine, storage: OverlayFiles(root: area))
        second.open(show: -24, number: 3, temporary: false, restore: true)
        await second.waitForChanges()
        XCTAssertEqual(second.subtitle?.text(at: 1), "远山与湖水")
        XCTAssertEqual(second.subtitleOffset, -2.5)
        XCTAssertEqual(second.bulletOffset, 4.5)
        XCTAssertFalse(second.externalSubtitle)
        try await second.remove(.subtitle)
        XCTAssertNil(second.subtitle)
        XCTAssertNotNil(second.bullets)
        XCTAssertTrue(FileManager.default.fileExists(atPath: captions.path))
        try await store.removeAll()
        panel.open(show: -24, number: 3, temporary: true, restore: true)
        try await panel.importTrack(captions, kind: .subtitle, encoding: .automatic, remember: true)
        XCTAssertNotNil(panel.subtitle)
        let amount = try await store.usage()
        XCTAssertEqual(amount, 0)
        panel.end()
        XCTAssertFalse(engine.externalCaptions)
    }
}
