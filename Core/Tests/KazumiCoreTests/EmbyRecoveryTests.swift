import Foundation
import Testing
@testable import KazumiCore

private actor HandoffServer {
    var calls: [String] = []

    func send(_ request: URLRequest) throws -> HLSResponse {
        let path = try #require(request.url?.lastPathComponent)
        let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        #expect(body["MediaSourceId"] as? String == "chosen")
        if path == "Stopped" {
            #expect(body["PlaySessionId"] as? String == "original")
            #expect(body["PositionTicks"] as? Int == 170_000_000)
            calls.append("stop")
            return HLSResponse(data: Data(), status: 204)
        }
        #expect(path == "PlaybackInfo")
        let direct = try #require(body["EnableDirectPlay"] as? Bool)
        calls.append(direct ? "direct" : "compatible")
        if !direct {
            #expect(body["AudioStreamIndex"] as? Int == 7)
            #expect(body["SubtitleStreamIndex"] as? Int == -1)
            #expect(body["StartTimeTicks"] as? Int == 0)
        }
        let json = """
        {"PlaySessionId":"\(direct ? "original" : "next")","MediaSources":[
        {"Id":"chosen","Container":"mp4","SupportsDirectPlay":true,"TranscodingUrl":"/Videos/v/master.m3u8"}]}
        """
        return HLSResponse(data: Data(json.utf8), status: 200)
    }
}

@MainActor @Test func embyManualRecovery() async throws {
    let server = HandoffServer()
    let route = CatalogRouting()
    let client = EmbyClient(routing: route) { request, _ in try await server.send(request) }
    let account = EmbyAccount(root: try #require(URL(string: "https://media.local:8920/proxy/emby")),
                              device: UUID(), user: "u", secret: "fixture")
    let json = """
    {"Id":"v","Name":"片段","UserData":{"PlaybackPositionTicks":120000000},
    "MediaSources":[{"Id":"other"},{"Id":"chosen","MediaStreams":[{"Type":"Audio","Index":3},
    {"Type":"Audio","Index":4,"IsExternal":true},{"Type":"Audio","Index":7}]}]}
    """
    let item = try JSONDecoder().decode(EmbyItem.self, from: Data(json.utf8))
    let source = try #require(item.MediaSources?.last)
    let original = try await client.negotiate(account, item: item, source: source.id,
                                               audio: nil, subtitle: nil, compatible: false)
    let recovery = EmbyRecovery(routing: route)
    recovery.remember(original.seconds)
    recovery.remember(32)
    recovery.remember(17)
    recovery.remember(.nan)
    recovery.offer(for: original)
    #expect(recovery.offered && !recovery.requested)
    #expect(await server.calls == ["direct"])
    recovery.request()
    recovery.request()
    let stop = Task { try? await client.report(original, event: .stop, seconds: recovery.seconds, paused: true); return }
    let next = try await recovery.switchPlan(client: client, previous: original, item: item,
        audio: source.embeddedIndex(type: "Audio", selected: 1, count: 2),
        subtitle: source.embeddedIndex(type: "Subtitle", selected: nil, count: 1), after: stop)
    #expect(!next.direct && next.seconds == 17 && next.session == "next")
    recovery.offer(for: next)
    #expect(!recovery.offered)
    for closed in [true, false] {
        let blocked = EmbyRecovery(routing: route)
        blocked.offer(for: original)
        blocked.request()
        let barrier = Task { if closed { blocked.close() } else { route.select(.invalid) } }
        do {
            _ = try await blocked.switchPlan(client: client, previous: original, item: item,
                audio: nil, subtitle: nil, after: barrier)
            Issue.record("关闭或切网后不应继续协商")
        } catch { #expect(!blocked.current) }
    }
    #expect(await server.calls == ["direct", "stop", "compatible"])
}
