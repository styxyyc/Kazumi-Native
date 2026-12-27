import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

@MainActor
final class CommentTests: XCTestCase {
    func testCommentCredentialsAreIsolatedAndCanBeRemoved() async throws {
        let name = "app.kazuminative.tests." + UUID().uuidString
        let vault = CredentialVault(service: name)
        let access = try DanmakuAccess(appID: "fixture", secret: UUID().uuidString)
        try await vault.save(access, for: .dandanPlay)
        let services = Integrations(vault: vault, mappingKey: name)
        await services.restore()
        XCTAssertNotNil(services.comments)
        XCTAssertNil(services.artwork)
        XCTAssertNil(services.profile)
        XCTAssertNil(services.webDAV)
        XCTAssertNil(UserDefaults.standard.object(forKey: name))
        try await services.removeComments()
        let read = try await vault.read(DanmakuAccess.self, for: .dandanPlay)
        XCTAssertNil(read)
        XCTAssertNil(services.comments)
        let restored = Integrations(vault: vault, mappingKey: name)
        await restored.restore()
        XCTAssertNil(restored.comments)
    }

    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    func testEmptyResponseKeepsOldTrackAndDoesNotCarryToAnotherEpisode() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try CommentFixture.service()
        let panel = EpisodeText(engine: AppleEngine(), storage: OverlayFiles(root: directory))
        panel.open(show: -250, number: 1, temporary: false, restore: true)
        await panel.waitForChanges()
        try await panel.importComments(service: service, episodeID: 7414, remember: true)
        let saved = try XCTUnwrap(panel.bullets)
        XCTAssertEqual(saved.comments.count, 4)
        for identifier in [8216, 7103] {
            do {
                try await panel.importComments(service: service, episodeID: identifier, remember: true)
                XCTFail("空响应或未授权的弹幕不应替换当前轨道")
            } catch { XCTAssertTrue(error is MediaError) }
            XCTAssertEqual(panel.bullets?.id, saved.id)
        }
        panel.open(show: -250, number: 2, temporary: false, restore: true)
        await panel.waitForChanges()
        XCTAssertNil(panel.bullets)
        panel.open(show: -250, number: 1, temporary: false, restore: true)
        await panel.waitForChanges()
        XCTAssertEqual(panel.bullets?.comments, saved.comments)
    }

    func testSwitchEpisodeWhileCommentsAreInFlight() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let slow = try DandanPlay.fixture { _ in
            try await Task.sleep(for: .milliseconds(180))
            return Data(#"{"comments":[{"p":"1,1,65280","m":"晚到的弹幕"}]}"#.utf8)
        }
        let storage = OverlayFiles(root: directory)
        let panel = EpisodeText(engine: AppleEngine(), storage: storage)
        panel.open(show: -480, number: 1, temporary: false, restore: false)
        let job = Task { try await panel.importComments(service: slow, episodeID: 88, remember: true) }
        let limit = Date().addingTimeInterval(3)
        while !panel.loading && Date() < limit { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(panel.loading)
        panel.open(show: -480, number: 2, temporary: false, restore: false)
        do { try await job.value; XCTFail("切集时应丢弃上一集的响应") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertNil(panel.bullets)
        let bytes = try await storage.usage()
        XCTAssertEqual(bytes, 0)
    }
    #endif
}
