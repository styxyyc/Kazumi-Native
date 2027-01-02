#if DEBUG
import Foundation
@testable import KazumiCore
@testable import Kazumi

private actor EmbyControlServer {
    var events: [String] = []
    let mode: String
    let routing: CatalogRouting

    init(_ mode: String, routing: CatalogRouting) {
        self.mode = mode
        self.routing = routing
    }

    func reply(_ request: URLRequest) throws -> HLSResponse {
        guard request.url?.host() == "fixture.local", request.url?.port == 8920,
              request.value(forHTTPHeaderField: "X-Emby-Token") == "fixture"
        else { throw EmbyFailure.denied }
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
        if request.url?.lastPathComponent == "Stopped" {
            guard let id = body?["PlaySessionId"] as? String,
                  body?["PositionTicks"] as? Int == 170_000_000 else { throw EmbyFailure.incompatible }
            events.append("stop-" + id)
            if mode == "switch" { routing.observe(.init(status: .unsatisfied, interfaces: [])) }
            return HLSResponse(data: Data(), status: mode == "failure" ? 403 : 204)
        }
        guard request.url?.lastPathComponent == "PlaybackInfo" else { throw EmbyFailure.network }
        let direct = body?["EnableDirectPlay"] as? Bool == true
        let id = direct ? "file" : "stream"
        events.append(id)
        let data = """
        {"PlaySessionId":"\(id)","MediaSources":[{"Id":"v","Container":"mp4","SupportsDirectPlay":true,
        "TranscodingUrl":"/Videos/v/master.m3u8"}]}
        """
        return HLSResponse(data: Data(data.utf8), status: 200)
    }
}

@MainActor enum EmbyControlCheck {
    static func preflight(_ mode: String) async throws {
        let routing = CatalogRouting()
        let server = EmbyControlServer(mode, routing: routing)
        let client = EmbyClient(routing: routing) { request, _ in try await server.reply(request) }
        guard let root = URL(string: "https://fixture.local:8920/media/emby") else { throw EmbyFailure.address }
        let account = EmbyAccount(root: root, device: UUID(), user: "u", secret: "fixture")
        let json = """
        {"Id":"i","Name":"test","UserData":{"PlaybackPositionTicks":170000000},
         "MediaSources":[{"Id":"v","Container":"mp4"}]}
        """
        let item = try JSONDecoder().decode(EmbyItem.self, from: Data(json.utf8))
        let session = EmbySession(engine: AppleEngine(routing: routing), routing: routing,
            openFile: { _, _, _ in
                if mode == "cancel" { withUnsafeCurrentTask { $0?.cancel() } }
                throw EmbyFailure.incompatible
            },
            openStream: { _, _, _ in throw EmbyFailure.incompatible })
        let choice = EmbyChoice(source: "v", audio: nil, subtitle: nil, compatible: false)
        let attempt = Task { await session.run(client, account: account, item: item, choice: choice) }
        await attempt.value
        await session.waitForStop()
        await session.waitForStop()
        let expected = ["switch","cancel"].contains(mode) ? ["file","stop-file"] : ["file","stop-file","stream","stop-stream"]
        guard await server.events == expected, mode != "failure" || session.syncError else {
            throw MediaError.message("预检停止回报顺序、次数或位置异常")
        }
    }
}

#if !PLAYBACK_COMMAND_LINE
import XCTest
@MainActor final class EmbyControlTests: XCTestCase {
    func testPreflightStopOwnership() async throws {
        for mode in ["normal","failure","switch","cancel"] { try await EmbyControlCheck.preflight(mode) }
    }
}
#endif
#endif
