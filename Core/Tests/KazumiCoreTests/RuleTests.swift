import Foundation
import Testing
@testable import KazumiCore

private let fixture = #"""
    {"api":"5","name":"Test","version":"1.0","baseURL":"https://example.org/","searchURL":"https://example.org/s?q=@keyword&pg=1","searchList":"//li","searchName":"//a","searchResult":"//a","chapterRoads":"//ul","chapterResult":"//li/a | //a[@class='watch']","extra":{"future":true}}
    """#

@Test func shareRoundTrip() throws {
    let rule = try #require(SourceRule.importing(fixture).first)
    let link = rule.shareLink.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "kazumi:__", with: "kazumi:").replacingOccurrences(of: "=", with: "")
    let imported = try SourceRule.importing(link + "\n" + rule.shareLink)
    #expect(imported == [rule])
    #expect(rule.raw["extra"]["future"].flag)
    #expect(throws: MediaError.self) {
        try SourceRule.importing(fixture.replacingOccurrences(of: #""5""#, with: "11"))
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["KAZUMI_RULES_DIR"] != nil))
func upstreamCorpus() throws {
    let folder = try #require(ProcessInfo.processInfo.environment["KAZUMI_RULES_DIR"])
    let names = try FileManager.default.contentsOfDirectory(atPath: folder).filter {
        $0.hasSuffix(".json") && $0 != "index.json"
    }
    let index = try JSONDecoder().decode(
        [CatalogRule].self, from: Data(contentsOf: URL(filePath: folder + "/index.json")))
    var installed = Set<String>()
    for name in names {
        do {
            let input = try String(contentsOfFile: folder + "/" + name, encoding: .utf8)
            let json = try JSONValue(data: Data(input.utf8))
            let headers = ["searchApiConfig", "chapterApiConfig"].flatMap {
                json[$0]["request"]["headers"].object.keys.map { $0.lowercased() }
            }
            if headers.contains(where: { ["authorization", "apikey", "cookie"].contains($0) }) {
                #expect(json["deprecated"].flag)
                #expect(throws: MediaError.self) { try SourceRule.importing(input) }
                continue
            }
            let rules = try SourceRule.importing(input)
            let rule = try #require(rules.first)
            installed.insert(rule.id)
            #expect(try SourceRule.importing(rule.shareLink) == [rule])
        } catch { Issue.record("导入失败 \(name) \(readableError(error))") }
    }
    #expect(index.allSatisfy { installed.contains($0.id) })
    print("上游样本 \(installed.count)/\(names.count)，索引 \(index.count)")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["KAZUMI_NETWORK_TESTS"] == "1"))
func publicRuleCatalog() async throws {
    let repo = try RuleRepository()
    let list = try await repo.catalog()
    try #require(!list.rules.isEmpty)
    var pending = list.rules[...]
    var checked = 0
    while !pending.isEmpty {
        let batch = pending.prefix(3)
        pending = pending.dropFirst(batch.count)
        try await withThrowingTaskGroup(of: Bool.self) { group in
            for item in batch {
                group.addTask {
                    let rule = try await repo.download(item)
                    return rule.id == item.id && rule.version == item.version
                }
            }
            for try await matched in group where matched { checked += 1 }
        }
    }
    #expect(checked == list.rules.count)
    print("公开仓库规则文件 \(checked)/\(list.rules.count)，跳过无效索引 \(list.invalidCount)")
}

@Test func xpathAndFormPost() throws {
    let input = fixture.replacingOccurrences(of: #""api":"5""#, with: #""api":5,"usePost":true"#)
    let rule = try #require(SourceRule.importing(input).first)
    let request = try rule.searchRequest(for: "月 +&")
    #expect(request.httpMethod == "POST")
    #expect(request.url?.query == nil)
    #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self) == "q=%E6%9C%88%20%2B%26&pg=1")
    let html = Data(
        "<html><ul><li><a href='/a'>月 A</a></li><li><a href='/b'>月 B</a></li></ul><ul><li><a href='/x'>集 X</a></li></ul></html>"
            .utf8)
    let results = try rule.parseSearch(html)
    #expect(results.map(\.title) == ["月 A", "月 B", "集 X"])
    #expect(results.map(\.source) == ["/a", "/b", "/x"])
    let roads = try rule.parseRoads(html, source: "/a")
    #expect(roads.map(\.episodes.count) == [2, 1])
    #expect(roads.first?.episodes.last?.url.absoluteString == "https://example.org/b")
    #expect(try rule.chapterRequest(for: "http://example.org/1").url?.scheme == "https")
}

private let apiFixture = #"""
    {"name":"API","api":10,"baseURL":"https://example.org/","searchMode":"api","chapterMode":"api",
     "searchApiConfig":{"request":{"url":"https://example.org/s","method":"POST","bodyType":"json","body":{"kw":"@keyword","types":[2,true]},"query":{"wd":"@keyword"}},"listPath":"$['results'][*]","namePath":"$.cn","sourcePath":"$.id"},
     "chapterApiConfig":{"request":{"url":"https://example.org/detail/@source"},"roadsPath":"$.list[*]","variables":{"season":"$.season"},"episodePage":{"url":"https://example.org/@source-@season-@roadNumber-@episodeNumber","query":{"link":"@episodeUrl"}}}}
    """#

@Test func nestedAPI() throws {
    let rule = try #require(SourceRule.importing(apiFixture).first)
    let request = try rule.searchRequest(for: "a&b+1")
    #expect(request.url?.query == "wd=a%26b%2B1")
    let body = try JSONValue(data: #require(request.httpBody))
    #expect(body["kw"].text == "a&b+1")
    #expect(body["types"].items == [.int(2), .bool(true)])
    let hits = try rule.parseSearch(Data(#"{"results":[{"id":7,"cn":"春"},{"id":8,"cn":"夏"}]}"#.utf8))
    #expect(hits.map(\.source) == ["7", "8"])
    let roads = try rule.parseRoads(
        Data(#"{"season":2,"list":[{"name":"A","episodes":[{"name":"EP03","url":"?q=a+b"}]}]}"#.utf8), source: "7")
    #expect(roads.first?.name == "A")
    #expect(roads.first?.episodes.first?.url.absoluteString == "https://example.org/7-2-1-1?link=%3Fq%3Da%2Bb")
    #expect(roads.first?.index(for: 3) == 0)
    #expect(roads.first?.index(for: 1) == nil)
}

@Test func delimitedAPI() throws {
    var config = try JSONValue(data: Data(apiFixture.utf8)).object
    config["chapterApiConfig"] = .object([
        "format": .string("delimited"), "request": config["chapterApiConfig"]!["request"],
        "roadNamesPath": .string("$.row[0].names"), "roadEpisodesPath": .string("$.row[0].links"),
    ])
    let rule = try SourceRule(.object(config))
    let roads = try rule.parseRoads(
        Data(
            ##"{"row":[{"names":"甲$$$乙","links":"1$/a.m3u8#2$/b?x=$ok$$$1$//example.net/1.mp4#broken#2$javascript:test"}]}"##
                .utf8), source: "7")
    #expect(roads.map(\.name) == ["甲", "乙"])
    #expect(roads.map(\.episodes.count) == [2, 1])
    #expect(roads.first?.episodes.last?.url.query == "x=$ok")
    #expect(roads.last?.episodes.first?.url.absoluteString == "https://example.net/1.mp4")
}

@Test func rejectUntrustedRules() throws {
    #expect(throws: MediaError.self) { try JSONPath("$..recursive") }
    #expect(throws: MediaError.self) { try JSONPath("$.a[?(@.key)]") }
    #expect(throws: MediaError.self) { try SourceRule.validateHeader("not-a-token", name: "Authorization") }
    #expect(throws: MediaError.self) { try SourceRule.validateHeader("abc\r\nBad: 1", name: "Referer") }
}

@Test func isolatedSessions() async throws {
    let rule = try #require(SourceRule.importing(fixture).first)
    let other = try #require(SourceRule.importing(fixture.replacingOccurrences(of: "Test", with: "Test2")).first)
    let pool = RuleConnections()
    let first = await pool.client(rule)
    let second = await pool.client(other)
    #expect(first !== second)
    #expect(await pool.client(rule) === first)
    await pool.clear()
    #expect(await pool.client(rule) !== first)
}

@Test func sourceNumberBoundsAndOrdering() throws {
    let url = try #require(URL(string: "https://example.org/clip.mp4"))
    func episode(_ text: String) -> SourceEpisode { .init(name: text, url: url) }
    #expect(episode("第 002 集").number == 2)
    #expect(episode("EP01.5").number == nil)
    #expect(episode(String(Int.max)).number == nil)
    #expect(episode("第100001集").number == nil)
    let road = SourceRoad(name: "A", episodes: [episode("EP3"), episode("EP1")])
    #expect(road.index(for: 3) == 0)
    #expect(road.index(for: 2) == nil)
}
@Test func noAmbiguousOrCredentialedImports() throws {
    let value = try JSONValue(data: Data(fixture.utf8))
    var duplicate = value.object
    duplicate["version"] = .string("3.0")
    let text = try JSONValue.array([value, .object(duplicate)]).encoded()
    #expect(throws: MediaError.self) { try SourceRule.importing(String(decoding: text, as: UTF8.self)) }
    for key in ["baseURL", "searchURL", "referer"] {
        var fields = value.object
        fields[key] = .string(SyntheticEndpoint.withUserInfo())
        #expect(throws: MediaError.self) { try SourceRule(.object(fields)) }
    }
    var fields = value.object
    fields["searchApiConfig"] = .object(["request": .object(["headers": .object(["Cookie": .string("synthetic")])])]
    )
    #expect(throws: MediaError.self) { try SourceRule(.object(fields)) }
}
@Test func mixedCatalogRejectsConflictsAndKeepsValidRows() throws {
    let json = #"""
        [
          {"name":"晴空","version":"1.7"},
          {"name":"../bad","version":"1.3"},
          {"name":"North","version":"2"},
          {"name":"north","version":"3"},
          {"name":"Clock","version":"1.12"},
          {"name":"Clock","version":"1.12"},
          {"name":"broken"},
          {"name":" ","version":"1"},
          {"name":"no","version":""},
          42
        ]
        """#
    let catalog = try RuleCatalogIndex(data: Data(json.utf8))
    #expect(catalog.rules.map(\.id) == ["晴空", "clock"])
    #expect(catalog.rules.last?.newer(than: "1.8") == true)
    #expect(catalog.rules.last?.newer(than: "1.12") == false)
    #expect(catalog.invalidCount == 7)
    #expect(throws: (any Error).self) { try RuleCatalogIndex(data: Data("{}".utf8)) }
}
