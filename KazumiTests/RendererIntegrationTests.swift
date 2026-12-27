#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

private actor ControlledRenderer: RendererTransport {
    private var media: String?
    private var offset = 0.0
    private var state: RendererState = .empty
    private var offline = false
    private var commands = [RendererCommand]()
    private var delay = false

    func setDelay(_ value: Bool) { delay = value }
    func setOffline(_ value: Bool) { offline = value }
    func setVideo(_ value: String?) { media = value }
    func history() -> [RendererCommand] { commands }

    func identify(_ address: RendererAddress) async throws -> NetworkRenderer {
        let xml = """
            <root><device><deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
            <friendlyName>回归电视</friendlyName><serviceList><service>
            <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
            <controlURL>/transport</controlURL></service></serviceList></device></root>
            """
        if delay { try? await Task.sleep(for: .seconds(2)) }
        return try NetworkRenderer(description: Data(xml.utf8), address: address)
    }

    func send(_ command: RendererCommand, to device: NetworkRenderer) async throws -> RendererReply {
        if offline { throw URLError(.cannotConnectToHost) }
        commands.append(command)
        switch command {
        case .setMedia(let url):
            media = url.absoluteString
            offset = 0
            state = .stopped
            if delay { try? await Task.sleep(for: .seconds(2)) }
        case .play: state = .playing
        case .pause: state = .paused
        case .seek(let value): offset = value
        case .stop: state = .stopped
        case .state: return .state(state)
        case .position: return .position(.init(position: offset, duration: 40, uri: media))
        }
        return .ok
    }
}

@MainActor
final class RendererIntegrationTests: XCTestCase {
    private func waitFor(_ reason: String, _ test: () -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(10))
        while !test() && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(70)) }
        guard test() else { throw MediaError.message(reason) }
    }

    func testLoopbackTransportAndFaultResponses() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:18374/ready"))
        let check = try? await session.data(for: URLRequest(url: url, timeoutInterval: 3))
        try XCTSkipUnless(check?.0 == Data("kazumi-local-v1".utf8), "需先运行本机 OfflineFixture.py")
        let client = RendererClient()
        let tv = try await client.identify(.testDevice)
        XCTAssertEqual(tv.name, "客厅电视 · 本机测试")
        let video = try WebAddress.checked("https://fixture-video.example.org/dusk.mp4?part=1&lang=zh")
        for command: RendererCommand in [.setMedia(video), .play, .pause, .seek(14)] {
            let response = try await client.send(command, to: tv)
            XCTAssertEqual(response, .ok)
        }
        let current = try await client.send(.state, to: tv)
        XCTAssertEqual(current, .state(.paused))
        let reply = try await client.send(.position, to: tv)
        guard case .position(let observed) = reply else { return XCTFail("缺少位置") }
        XCTAssertEqual(observed.position, 14)
        XCTAssertEqual(observed.duration, 40)
        XCTAssertTrue(observed.matches(video))
        do {
            _ = try await client.send(.seek(50), to: tv)
            XCTFail("应拒绝超出片长的位置")
        } catch let error as MediaError {
            XCTAssertEqual(error, .message("接收端不支持这个跳转位置。"))
        }
        _ = try await client.send(.stop, to: tv)
        let stopped = try await client.send(.state, to: tv)
        XCTAssertEqual(stopped, .state(.stopped))
    }

    func testMissingIdentityReconnectionAndTVReplacement() async throws {
        let temporary = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let app = AppModel(store: temporary.appending(path: "library.json"))
        let wire = ControlledRenderer()
        let cast = RendererSession(transport: wire)
        let session = PlaybackSession(queue: try XCTUnwrap(.diagnostic()), renderer: cast)
        session.start(app)
        defer { session.stop() }
        try await waitFor("诊断片播放失败") { session.engine.ready }
        XCTAssertNil(session.castURL)
        session.testingRenderer = true
        let source = try XCTUnwrap(session.castURL)
        session.seek(to: 12)
        session.modal(true)
        cast.inspect(.testDevice)
        try await waitFor("设备未就绪") { cast.stage == .ready }
        cast.handoff(source, from: session)
        try await waitFor("投屏失败") { cast.active }
        session.modal(false)
        XCTAssertFalse(session.canSynchronize)
        XCTAssertFalse(session.engine.intendsPlayback)
        XCTAssertEqual(cast.position, 12, accuracy: 0.4)
        session.outputDisconnected()
        session.interruption(began: true, mayResume: false)
        XCTAssertTrue(cast.playing)
        session.play(false)
        try await waitFor("电视未暂停") { !cast.busy && !cast.playing }
        session.seek(to: 26)
        try await waitFor("电视未定位") { !cast.busy && cast.position == 26 }
        await wire.setOffline(true)
        await cast.refresh()
        XCTAssertFalse(cast.unavailable)
        await cast.refresh()
        XCTAssertTrue(cast.unavailable)
        XCTAssertEqual(cast.position, 26)
        await wire.setOffline(false)
        await wire.setVideo(nil)
        await cast.refresh()
        XCTAssertTrue(cast.unavailable)
        XCTAssertTrue(cast.active)
        await wire.setVideo(source.absoluteString)
        await cast.refresh()
        XCTAssertFalse(cast.unavailable)
        await wire.setVideo("https://fixture-video.example.org/replaced.mp4")
        cast.stop(resumeHere: true)
        try await waitFor("换台后仍在控制") { !cast.active }
        XCTAssertFalse(session.engine.intendsPlayback)
        XCTAssertEqual(session.engine.position, 26, accuracy: 0.3)
        XCTAssertTrue(session.notice?.contains("其他内容") == true)
        XCTAssertTrue(session.canSynchronize)
        let commands = await wire.history()
        XCTAssertFalse(commands.contains(.stop))
        XCTAssertTrue(app.library.entries.isEmpty)
    }

    func testCancelledSetupDoesNotIssuePlayOrReattach() async throws {
        let temporary = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let app = AppModel(store: temporary.appending(path: "library.json"))
        let wire = ControlledRenderer()
        let cast = RendererSession(transport: wire)
        let session = PlaybackSession(queue: try XCTUnwrap(.diagnostic()), renderer: cast)
        session.testingRenderer = true
        session.start(app)
        defer { session.stop() }
        try await waitFor("视频未就绪") { session.castURL != nil }
        let source = try XCTUnwrap(session.castURL)
        await wire.setDelay(true)
        cast.inspect(.testDevice)
        try await Task.sleep(for: .milliseconds(100))
        cast.discardSetup()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(cast.stage, .idle)
        XCTAssertNil(cast.device)
        await wire.setDelay(false)
        cast.inspect(.testDevice)
        try await waitFor("第二次检查未完成") { cast.stage == .ready }
        await wire.setDelay(true)
        cast.handoff(source, from: session)
        try await Task.sleep(for: .milliseconds(180))
        session.stop()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(cast.stage, .idle)
        let commands = await wire.history()
        XCTAssertEqual(commands, [.setMedia(source)])
    }
}
#endif
