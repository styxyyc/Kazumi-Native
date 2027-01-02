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
    let rows = try await client.list(account, parent: views.items.first?.id)
    let item = try await client.detail(account, id: try #require(rows.items.first?.id))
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
    #expect(resume.items.first?.seconds == 19)
    #expect(await server.events == ["Sessions/Playing","Sessions/Playing/Progress","Sessions/Playing/Stopped"])
    #expect(await server.methods == ["DirectStream","DirectStream","DirectStream"])
    var request = URLRequest(url: try #require(URL(string: "https://other.example.org/segment.ts")))
    #expect(throws: EmbyFailure.self) { try account.authorize(&request) }
    #expect(request.value(forHTTPHeaderField: "X-Emby-Token") == nil)
    try await client.logout(account)
}

@Test func embyResumePagination() async throws {
    let account = EmbyAccount(root: try #require(URL(string: "https://media.example.org/emby")),
                              device: UUID(), user: "u", secret: "fixture")
    let client = EmbyClient(routing: CatalogRouting()) { request, _ in
        let url = try #require(request.url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        let offset = try #require(query?.first { $0.name == "StartIndex" }?.value)
        let start = try #require(Int(offset))
        var rows: [[String: Any]] = []
        for i in start..<min(start + 50, 101) {
            let ticks: Int = (i == 1 || i == 100) ? 10_000_000 : 0
            let userData: [String: Int] = ["PlaybackPositionTicks": ticks]
            rows.append(["Id": String(i), "Name": "片段", "UserData": userData])
        }
        let data = try JSONSerialization.data(withJSONObject: ["Items":rows, "TotalRecordCount":101])
        return HLSResponse(data: data, status: 200)
    }
    let first = try await client.list(account, resume: true)
    #expect(first.items.map(\.id) == ["1"])
    #expect(first.nextOffset == 50)
    let second = try await client.list(account, resume: true, offset: try #require(first.nextOffset))
    #expect(second.items.isEmpty)
    #expect(second.nextOffset == 100)
    let last = try await client.list(account, resume: true, offset: try #require(second.nextOffset))
    #expect(last.nextOffset == nil)
    #expect(last.merging(into: first.merging(into: first.items)).map(\.id) == ["1", "100"])
}

@Test func embySubmittedSearchAndPaging() async throws {
    let account = EmbyAccount(root: try #require(URL(string: "https://media.example.org/prefix/emby")),
                              device: UUID(), user: "u", secret: "fixture")
    let term = "中文 空格 &+?#/%=剧"
    let client = EmbyClient(routing: CatalogRouting()) { request, _ in
        let url = try #require(request.url)
        #expect(url.host() == "media.example.org")
        #expect(url.path == "/prefix/emby/Users/u/Items")
        #expect(url.fragment == nil)
        #expect(request.value(forHTTPHeaderField: "X-Emby-Token") == "fixture")
        let fields = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let query = Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.value ?? "") })
        #expect(query["SearchTerm"] == term)
        #expect(query["Recursive"] == "true")
        #expect(query["IncludeItemTypes"] == "Movie,Series")
        #expect(query["Limit"] == "50")
        #expect(url.absoluteString.contains("%2B"))
        let json: String
        switch query["StartIndex"] {
        case "0":
            json = #"{"TotalRecordCount":4,"Items":[{"Id":"1","Name":"电影","Type":"Movie"},{"Id":"x","Name":"单集","Type":"Episode"}]}"#
        case "2":
            json = #"{"TotalRecordCount":4,"Items":[{"Id":"1","Name":"电影","Type":"Movie"},{"Id":"2","Name":"剧集","Type":"Series"}]}"#
        default: throw EmbyFailure.network
        }
        return HLSResponse(data: Data(json.utf8), status: 200)
    }
    var list = EmbyListing()
    let initial = try #require(list.pending)
    let original = EmbyClient.Page(items: [], nextOffset: 50)
    list.finish(initial, result: .success(original))
    list.submit("  " + term + " ")
    let first = try #require(list.pending)
    let one = try await client.list(account, offset: first.offset, search: first.term)
    list.finish(first, result: .success(one))
    #expect(list.page?.items.map(\.id) == ["1"])
    list.more()
    let second = try #require(list.pending)
    let two = try await client.list(account, offset: second.offset, search: second.term)
    list.finish(second, result: .success(two))
    #expect(list.page?.items.map(\.folder) == [false, true])
    #expect(list.page?.nextOffset == nil)
    list.submit("旧查询")
    let stale = try #require(list.pending)
    list.submit("新查询")
    let latest = try #require(list.pending)
    list.finish(stale, result: .success(two))
    #expect(list.pending?.id == latest.id && list.page == nil)
    list.clear()
    list.finish(latest, result: .failure(.network))
    #expect(list.pending == nil && list.failure == nil && list.term == nil)
    #expect(list.page?.nextOffset == 50)
}
