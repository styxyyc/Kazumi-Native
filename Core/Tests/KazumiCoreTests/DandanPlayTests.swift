import Foundation
import Testing
@testable import KazumiCore

private actor CommentsFixture {
    var paths: [String] = []
    func respond(_ request: URLRequest) throws -> Data {
        let url = try #require(request.url)
        #expect(url.host == "api.dandanplay.net")
        #expect(url.scheme == "https")
        #expect(request.value(forHTTPHeaderField: "X-AppSecret") == nil)
        #expect(request.value(forHTTPHeaderField: "X-Signature") != nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        paths.append(url.path)
        switch url.path {
        case "/api/v2/bangumi/season/anime":
            return Data(#"{"success":true,"seasons":[]}"#.utf8)
        case "/api/v2/search/episodes":
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            #expect(components?.queryItems?.first(where: { $0.name == "anime" })?.value == "星空 + 风 & 海")
            #expect(components?.queryItems?.count == 2)
            return Data(
                #"{"success":true,"errorCode":0,"hasMore":true,"animes":[{"animeId":37,"animeTitle":"星空","typeDescription":"TV","episodes":[{"episodeId":66}]},{"animeId":37,"animeTitle":"星空"},{"animeId":54,"animeTitle":"星空","typeDescription":"电影"},{"animeId":-2,"animeTitle":"无效"}]}"#
                    .utf8)
        case "/api/v2/bangumi/37":
            return Data(
                #"{"bangumi":{"animeId":37,"episodes":[{"episodeId":9988,"episodeTitle":"夜航","episodeNumber":"01"},{"episodeId":8844,"episodeTitle":"静海","episodeNumber":"S1"},{"episodeId":9988,"episodeNumber":1},{"episodeId":163,"episodeNumber":2},{"episodeId":638,"episodeNumber":"2"}]}}"#
                    .utf8)
        case "/api/v2/comment/9988":
            return Data(
                #"{"count":3,"comments":[{"cid":338568,"p":"5,1,65280,hidden","m":"风吹过来了"},{"p":"1.6,5,255,another","m":"在这里"},{"p":"-100,4,20","m":"不可见"}]}"#
                    .utf8)
        default: throw MediaError.status(404)
        }
    }
}

private func sampleAccess() throws -> DanmakuAccess {
    try DanmakuAccess(appID: "unit-test", secret: "demo-secret")
}

@Test func authenticatedCommentRequestsStayOnTheirOriginalEndpoint() throws {
    let access = try sampleAccess()
    let request = try access.request("/api/v2/search/episodes", query: ["anime": "静夜"], timestamp: 1760000000)
    #expect(request.value(forHTTPHeaderField: "X-AppId") == "unit-test")
    #expect(request.value(forHTTPHeaderField: "X-Timestamp") == "1760000000")
    #expect(request.value(forHTTPHeaderField: "X-Signature") == "jVHf3tXlgI8iBlnDz/YS5MQSxukrrhKgsOwad8fIDtY=")
    #expect(request.allHTTPHeaderFields?.values.contains("demo-secret") == false)
    #expect(request.url?.absoluteString.contains("demo-secret") == false)
    let sameOrigin = URLRequest(url: try WebAddress.checked("https://api.dandanplay.net/elsewhere"))
    let other = URLRequest(url: try WebAddress.checked("https://other.example.org/"))
    #expect(SafeRedirects.redirect(request, to: sameOrigin) == nil)
    #expect(SafeRedirects.redirect(request, to: other) == nil)
    #expect(throws: MediaError.self) { try DanmakuAccess(appID: "invalid\r\nX-Test", secret: "value") }
    #expect(throws: MediaError.self) { try DanmakuAccess(appID: "ok", secret: "") }
    #expect(throws: MediaError.self) {
        try access.request("https://elsewhere.example.org", query: [:], timestamp: 0)
    }
    let copy = try JSONDecoder().decode(DanmakuAccess.self, from: JSONEncoder().encode(access))
    let otherRequest = try copy.request("/api/v2/search/episodes", query: [:], timestamp: 1760000000)
    #expect(
        otherRequest.value(forHTTPHeaderField: "X-Signature") == request.value(forHTTPHeaderField: "X-Signature"))
}

@Test func onlineCommentSearchRequiresExplicitEpisodeAndCachesOnlyRelevantValues() async throws {
    let server = CommentsFixture()
    let api = DandanPlay(access: try sampleAccess()) { request, _ in try await server.respond(request) }
    try await api.verify()
    await #expect(throws: MediaError.self) { try await api.search("一") }
    let query = " 星空 + 风 & 海 "
    let results = try await api.search(query)
    #expect(results.series.map(\.id) == [37, 54])
    #expect(results.series.map(\.format) == ["TV", "电影"])
    #expect(results.truncated)
    #expect(try await api.search(query.trimmed) == results)
    let entries = try await api.episodes(for: 37)
    #expect(try await api.episodes(for: 37) == entries)
    #expect(entries.count == 4)
    #expect(DandanPlay.Episode.suggested(1, in: entries)?.id == 9988)
    #expect(DandanPlay.Episode.suggested(2, in: entries) == nil)
    #expect(DandanPlay.Episode.suggested(3, in: entries) == nil)
    #expect(await server.paths.count == 3)
    let data = try await api.comments(for: 9988)
    let text = String(decoding: data, as: UTF8.self)
    #expect(!text.contains("hidden") && !text.contains("another") && !text.contains("338568"))
    #expect(try BulletTrack(data: data).comments.map(\.text) == ["在这里", "风吹过来了"])
    #expect(try await api.comments(for: 9988) == data)
    #expect(await server.paths.count == 4)
    await api.clear()
    _ = try await api.comments(for: 9988)
    #expect(await server.paths.count == 5)
}

@Test func commentErrorsAreActionableWithoutLeakingServerDiagnostics() async throws {
    let client = DandanPlay(access: try sampleAccess()) { request, _ in
        switch request.url?.path {
        case "/api/v2/comment/1": throw MediaError.status(403)
        case "/api/v2/comment/2":
            return Data(#"{"success":false,"errorCode":-1,"errorMessage":"private-account-id"}"#.utf8)
        case "/api/v2/comment/3": return Data(#"{"comments":[]}"#.utf8)
        case "/api/v2/comment/4": return Data(#"{"count":-1}"#.utf8)
        default: return Data(#"{"bangumi":{"animeId":999,"episodes":[]}}"#.utf8)
        }
    }
    for id in 0...4 {
        do {
            _ = try await client.comments(for: id)
            Issue.record("无效响应不应覆盖已有的弹幕")
        } catch {
            #expect(error is MediaError)
            #expect(!error.localizedDescription.contains("private-account-id"))
        }
    }
    await #expect(throws: MediaError.self) { try await client.episodes(for: 23) }
}
