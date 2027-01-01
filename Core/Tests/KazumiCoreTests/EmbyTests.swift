import Foundation
import Testing
@testable import KazumiCore

private actor FixtureServer {
    var events: [String] = []
    var methods: [String] = []
    var ticks: Int64 = 120000000
    func serve(_ req: URLRequest) throws -> HLSResponse {
        let url = try #require(req.url)
        #expect(url.host() == "media.example.org")
        #expect(url.path.hasPrefix("/proxy/emby/"))
        #expect(url.query?.contains("fixture") != true)
        let path = String(url.path.dropFirst("/proxy/emby/".count))
        let body = try JSONSerialization.jsonObject(with: req.httpBody ?? Data("{}".utf8)) as? [String:Any]
        if path != "Users/AuthenticateByName" {
            #expect(req.value(forHTTPHeaderField: "X-Emby-Token") == "fixture")
        }
        let item = """
        {"Id":"v","Name":"片段","UserData":{"PlaybackPositionTicks":\(ticks)},"MediaSources":[{"Id":"a"},{"Id":"b"}]}
        """
        let json: String
        switch path {
        case "Users/AuthenticateByName":
            #expect(body?["Username"] as? String == "demo")
            json = #"{"User":{"Id":"u"},"AccessToken":"fixture"}"#
        case "Users/u/Views", "Users/u/Items", "Users/u/Items/Resume": json = "{\"Items\":[\(item)]}"
        case "Users/u/Items/v": json = item
        case "Items/v/PlaybackInfo":
            #expect(body?["MediaSourceId"] as? String == "b")
            json = """
            {"PlaySessionId":"session","MediaSources":[{"Id":"a"},{"Id":"b","Container":"mp4",
            "SupportsDirectStream":true,"TranscodingUrl":"/Videos/v/master.m3u8?api_key=fixture&AudioStreamIndex=2"}]}
            """
        case "Sessions/Logout": json = ""
        case "Sessions/Playing", "Sessions/Playing/Progress", "Sessions/Playing/Stopped":
            #expect(body?["PlaySessionId"] as? String == "session")
            ticks = try #require(body?["PositionTicks"] as? Int64)
            events.append(path)
            methods.append(try #require(body?["PlayMethod"] as? String))
            json = ""
        default: throw EmbyFailure.network
        }
        return HLSResponse(data: Data(json.utf8), status: json.isEmpty ? 204 : 200)
    }
}

@Test func embyJourney() async throws {
    let server = FixtureServer()
    let client = EmbyClient(routing: CatalogRouting()) { request, _ in try await server.serve(request) }
    let account = try await client.login(server: "https://media.example.org/proxy/", username: "demo", password: "")
    let views = try await client.list(account)
    let rows = try await client.list(account, parent: views.first?.id)
    let item = try await client.detail(account, id: try #require(rows.first?.id))
    #expect(item.seconds == 12)
    let play = try await client.negotiate(account, item: item, source: "b", audio: nil, subtitle: nil, compatible: false)
    #expect(play.direct)
    let hls = try await client.negotiate(account, item: item, source: "b", audio: 2, subtitle: -1, compatible: true)
    #expect(!hls.direct)
    #expect(hls.media.absoluteString == "https://media.example.org/proxy/emby/Videos/v/master.m3u8?AudioStreamIndex=2")
    for bad in ["//other.example.org/x.m3u8","https://other.example.org/x.m3u8","http://media.example.org/a.m3u8"] {
        #expect(throws: EmbyFailure.self) { try EmbyClient.playlist(bad, root: account.root) }
    }
    try await client.report(play, event: .start, seconds: 12, paused: false)
    try await client.report(play, event: .progress, seconds: 22, paused: false)
    try await client.report(play, event: .stop, seconds: 19, paused: true)
    let resume = try await client.list(account, resume: true)
    #expect(resume.first?.seconds == 19)
    #expect(await server.events == ["Sessions/Playing","Sessions/Playing/Progress","Sessions/Playing/Stopped"])
    #expect(await server.methods == ["DirectStream","DirectStream","DirectStream"])
    var request = URLRequest(url: try #require(URL(string: "https://other.example.org/segment.ts")))
    #expect(throws: EmbyFailure.self) { try account.authorize(&request) }
    #expect(request.value(forHTTPHeaderField: "X-Emby-Token") == nil)
    try await client.logout(account)
}
