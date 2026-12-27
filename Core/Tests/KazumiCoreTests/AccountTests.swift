import Foundation
import Testing
@testable import KazumiCore

private let me = Data(#"{"id":8,"username":"fixture_viewer","nickname":"星"}"#.utf8)
private let remote = Data(#"{"subject_id":77,"subject_type":2,"type":3,"rate":6,"private":false}"#.utf8)
private let sample = Show(id: 77, title: "风", original: "かぜ", date: "2024-01-02")

private actor RequestTape {
    var requests: [URLRequest] = []
    func log(_ request: URLRequest) { requests.append(request) }
}

@Test func privateRequestsNeverEnterCatalogCache() async throws {
    let log = RequestTape()
    let service = BangumiAccount(token: "stub-token") { request in
        await log.log(request)
        if request.httpMethod == "PATCH" { return Data() }
        if request.url?.path == "/v0/me" { return me }
        return remote
    }
    let profile = try await service.profile()
    let rating = try #require(try await service.rating(77, profile: profile))
    #expect(rating.score == 6)
    #expect(rating.shelf == .watching)
    var updated = rating
    updated.score = 0
    try await service.update(77, profile: profile, from: rating, to: updated)
    let requests = await log.requests
    for req in requests {
        #expect(req.url?.host == "api.bgm.tv")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer stub-token")
        #expect(req.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        #expect(req.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
        #expect(req.url?.absoluteString.contains("stub-token") == false)
    }
    let last = try #require(requests.last)
    #expect(last.httpMethod == "PATCH")
    #expect(last.url?.path == "/v0/users/-/collections/77")
    #expect(try JSONValue(data: #require(last.httpBody)) == .object(["rate": .int(0)]))
    let new = try BangumiRating(shelf: .wish).changes(since: nil)
    #expect(new == .object(["type": .int(1), "private": .bool(true)]))
    for invalid in ["", "two words", "header\r\nvalue", "a\u{0}b", "多字节"] {
        #expect(throws: MediaError.self) { try Bangumi.shared.request("/v0/me", token: invalid) }
    }
    #expect(throws: MediaError.self) { try Bangumi.shared.request("/v0/me", token: "valid", next: true) }
}

@Test func staleAccountStateStopsBeforePosting() async throws {
    let log = RequestTape()
    let account = BangumiAccount(token: "fake") { request in
        await log.log(request)
        if request.url?.path == "/v0/me" { return me }
        return remote
    }
    let profile = try await account.profile()
    await #expect(throws: MediaError.self) {
        try await account.update(77, profile: profile, from: nil, to: BangumiRating(shelf: .watching))
    }
    #expect(await log.requests.allSatisfy { $0.httpMethod == "GET" })
}

@Test func collectionImportsAreExplicit() async throws {
    let service = BangumiAccount(token: "fake") { req in
        if req.url?.path == "/v0/me" { return me }
        #expect(req.url?.path == "/v0/users/fixture_viewer/collections")
        if req.url?.query?.contains("offset=0") == true {
            return Data(
                #"{"total":2,"data":[{"type":2,"subject_type":2,"subject_id":77,"subject":{"id":77,"name":"风"}}]}"#
                    .utf8)
        }
        return Data(
            #"{"total":2,"data":[{"type":1,"subject_type":2,"subject_id":78,"subject":{"id":78,"name":"雨"}}]}"#.utf8
        )
    }
    let rows = try await service.collections(service.profile())
    var library = MediaLibrary()
    library.edit(sample) { entry in
        entry.shelf = .watching
        entry.favorite = true
        entry.groups = ["旅行"]
        entry.record(.init(episode: 3, elapsed: 134))
    }
    let preview = CollectionPreview(rows, local: library)
    #expect(preview.additions.map(\.id) == [78])
    #expect(preview.conflicts.map(\.id) == [77])
    preview.apply(to: &library)
    #expect(library.entries[78]?.shelf == .wish)
    #expect(library.entries[77]?.shelf == .watching)
    preview.apply(to: &library, replace: [77])
    #expect(library.entries[77]?.shelf == .finished)
    #expect(library.entries[77]?.favorite == true)
    #expect(library.entries[77]?.groups == ["旅行"])
    #expect(library.entries[77]?.show.date == sample.date)
    #expect(library.entries[77]?.progress[3]?.elapsed == 134)
}

@Test func stillsMatchOnlyUnambiguousSeries() async throws {
    let log = RequestTape()
    let service = TMDBArtwork(token: "tmdb-test") { request in
        await log.log(request)
        #expect(request.url?.host == "api.themoviedb.org")
        #expect(request.url?.absoluteString.contains("tmdb-test") == false)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tmdb-test")
        switch request.url?.path {
        case "/3/search/tv":
            return Data(
                #"{"results":[{"id":13,"name":"風","original_name":"かぜ","genre_ids":[16],"first_air_date":"2024-01-01"}]}"#
                    .utf8)
        case "/3/tv/13/season/1":
            return Data(
                #"{"season_number":1,"episodes":[{"episode_number":1,"still_path":"/frame-a2.jpg"},{"episode_number":2,"still_path":null}]}"#
                    .utf8)
        case "/3/tv/15/season/2":
            return Data(#"{"season_number":2,"episodes":[{"episode_number":13,"still_path":"/frame2.png"}]}"#.utf8)
        default: throw MediaError.unexpectedData
        }
    }
    let local = try await service.stills(.personal(title: "不发送个人文件名"))
    #expect(local == nil)
    var partial = sample
    partial.original = ""
    partial.title = "待补全"
    #expect(try await service.stills(partial) == nil)
    let first = try #require(try await service.stills(sample))
    #expect(first.images.count == 1)
    #expect(first.images[1]?.absoluteString == "https://image.tmdb.org/t/p/w300/frame-a2.jpg")
    _ = try await service.stills(sample)
    #expect(await log.requests.count == 3)
    let override = try await service.stills(sample, link: TMDBSeason(series: 15, season: 2, offset: 12))
    #expect(override?.images[1]?.lastPathComponent == "frame2.png")
    for bad in ["//other.com/file.jpg", "/../a.jpg", "/file.jpg?x=y", "/a%2Fb.jpg", "/z.yml", "/..jpg"] {
        #expect(TMDBArtwork.still(bad) == nil)
    }
    var item: [String: JSONValue] = [
        "id": .int(1), "name": .string("风"), "genre_ids": .array([.int(16)]),
        "first_air_date": .string("2024-01-02"),
    ]
    let good = JSONValue.object(item)
    item["id"] = .int(2)
    #expect(TMDBArtwork.match(sample, rows: [good, .object(item)]) == nil)
    item["adult"] = .bool(true)
    #expect(TMDBArtwork.match(sample, rows: [.object(item)]) == nil)
    item["adult"] = .bool(false)
    item["first_air_date"] = .string("2001-01-01")
    #expect(TMDBArtwork.match(sample, rows: [.object(item)]) == nil)
}
