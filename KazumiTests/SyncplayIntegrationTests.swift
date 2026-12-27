#if (targetEnvironment(simulator) || os(macOS))
import Foundation
import Network
import Security
import XCTest
import KazumiCore
@testable import Kazumi

@MainActor
final class SyncplayIntegrationTests: XCTestCase {
    private var server: URL { URL(string: "http://127.0.0.1:18374/")! }

    private func testAuthority() async throws -> Data {
        let probe = URLSession(configuration: .ephemeral)
        defer { probe.invalidateAndCancel() }
        func read(_ path: String) async throws -> Data {
            let request = URLRequest(url: server.appending(path: path), timeoutInterval: 3)
            let (data, response) = try await probe.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MediaError.unexpectedData }
            return data
        }
        let signature = try? await read("ready")
        try XCTSkipUnless(signature == Data("kazumi-local-v1".utf8), "需先运行本机 OfflineFixture.py")
        return try await read("local-ca.der")
    }

    // Only the XCTest bundle knows about the temporary fixture CA. Test trust is restricted
    // to that CA, the TLS server usage and the loopback address, with no keychain changes.
    nonisolated private func localTLS(_ data: Data) -> NWProtocolTLS.Options {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(
            tls.securityProtocolOptions,
            { @Sendable _, ref, done in
                let trust = sec_trust_copy_ref(ref).takeRetainedValue()
                let policy = SecPolicyCreateSSL(true, "127.0.0.1" as CFString)
                guard let certificate = SecCertificateCreateWithData(nil, data as CFData),
                    SecTrustSetPolicies(trust, policy) == errSecSuccess,
                    SecTrustSetAnchorCertificates(trust, [certificate] as CFArray) == errSecSuccess,
                    SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
                    SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess
                else {
                    done(false)
                    return
                }
                done(SecTrustEvaluateWithError(trust, nil))
            }, DispatchQueue(label: "test.syncplay.tls"))
        return tls
    }

    private func waitForHello(_ connection: SyncplayConnection) async throws -> JSONValue {
        try await withThrowingTaskGroup(of: JSONValue.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                try await Task.sleep(for: .seconds(10))
                throw MediaError.message("未收到本机服务器响应")
            }
            group.addTask {
                for try await value in connection.messages where value["Hello"] != .null { return value["Hello"] }
                throw CancellationError()
            }
            return try await group.next() ?? .null
        }
    }

    func testLocalCertificateAndFragmentedUpgrade() async throws {
        let ca = try await testAuthority()
        let room = try SyncplayRoom(host: "127.0.0.1", port: 18376, name: "专用回归", nickname: "本地甲")
        let link = try SyncplayConnection(room: room, tls: localTLS(ca))
        defer { link.cancel() }
        let hello = try await waitForHello(link)
        XCTAssertEqual(hello["room"]["name"].text, room.name)
        XCTAssertEqual(hello["username"].text, room.nickname)
    }

    func testNoPlaintextOrUntrustedFallback() async throws {
        _ = try await testAuthority()
        for port: UInt16 in [18376, 18377] {
            let room = try SyncplayRoom(host: "127.0.0.1", port: port, name: "隔离验证", nickname: "本地乙")
            let link = try SyncplayConnection(room: room)
            defer { link.cancel() }
            do {
                _ = try await waitForHello(link)
                XCTFail("未通过系统验证或已拒绝升级的连接不能入房")
            } catch let error as NWError {
                switch (port, error) {
                case (18376, .tls), (18377, .posix(.EPROTO)): break
                default: XCTFail("意外的连接失败类型 \(port) \(error)")
                }
            }
        }
    }

    private func waitFor(_ label: String, _ condition: () -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(12))
        while !condition() && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(60)) }
        if !condition() { throw MediaError.message(label) }
    }

    func testTwoRealPlayersPauseResumeSeekAndLeave() async throws {
        let ca = try await testAuthority()
        let folder = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let leftModel = AppModel(store: folder.appending(path: "a.json"))
        let rightModel = AppModel(store: folder.appending(path: "b.json"))
        let clip = try XCTUnwrap(Playlist.diagnostic())
        let a = PlaybackSession(queue: clip)
        let b = PlaybackSession(queue: clip)
        a.start(leftModel)
        b.start(rightModel)
        defer { b.stop(); a.stop() }
        try await waitFor("两路 AVPlayer 未就绪") { a.canSynchronize && b.canSynchronize }
        let name = UUID().uuidString
        let left = try SyncplayRoom(host: "127.0.0.1", port: 18376, name: name, nickname: "甲")
        let right = try SyncplayRoom(host: "127.0.0.1", port: 18376, name: name, nickname: "乙")
        a.play(false)
        b.play(false)
        a.seek(to: 9)
        a.engine.speed = 1.5
        a.modal(true)
        a.together.join(left, in: a) { try SyncplayConnection(room: $0, tls: localTLS(ca)) }
        try await waitFor("未保留首位观众的暂停进度") {
            a.together.phase == .joined && a.together.latencyMS != nil && abs(a.engine.position - 9) < 0.25
        }
        a.modal(false)
        XCTAssertEqual(a.engine.speed, 1)
        b.together.join(right, in: b) { try SyncplayConnection(room: $0, tls: localTLS(ca)) }
        try await waitFor("未同步房间名单和起点") {
            a.together.names.count == 2 && b.together.names.count == 2 && abs(b.engine.position - 9) < 0.3
        }
        a.play(true)
        try await waitFor("甲播放时乙未跟随") { a.engine.playing && b.engine.playing && b.engine.position > 9.25 }
        b.fastForward(true)
        XCTAssertEqual(b.engine.speed, 1)
        b.modal(true)
        XCTAssertTrue(b.engine.intendsPlayback)
        b.modal(false)
        b.play(false)
        try await waitFor("乙暂停时甲未跟随") { !a.engine.intendsPlayback && !b.engine.intendsPlayback }
        a.scrubbing(true)
        a.seeking = 23
        a.scrubbing(false)
        try await waitFor("甲拖动后乙未跟随") { abs(b.engine.position - 23) < 0.4 }
        b.jump(-5)
        try await waitFor("乙后退后甲未跟随") { abs(a.engine.position - 18) < 0.5 }
        b.outputDisconnected()
        XCTAssertFalse(b.together.active)
        try await waitFor("退出后成员没有更新") { a.together.names == ["甲"] }
        a.play(true)
        try await waitFor("退出后本机播放异常") { a.engine.playing }
        XCTAssertFalse(b.engine.intendsPlayback)
        a.interruption(began: true, mayResume: false)
        XCTAssertFalse(a.together.active)
        XCTAssertEqual(a.engine.speed, 1.5)
        a.interruption(began: false, mayResume: true)
        XCTAssertFalse(a.engine.intendsPlayback)
        XCTAssertTrue(leftModel.library.history.isEmpty && rightModel.library.history.isEmpty)
    }
}
#endif
