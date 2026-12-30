import Foundation
import Testing
@testable import KazumiCore

private let fixture = #"""
    {"api":"5","name":"Test","version":"1.0","baseURL":"https://example.org/","searchURL":"https://example.org/s?q=@keyword&pg=1","searchList":"//li","searchName":"//a","searchResult":"//a","chapterRoads":"//ul","chapterResult":"//li/a | //a[@class='watch']","extra":{"future":true}}
    """#

@Test func legacyChineseAndStringSelectorsKeepRowsSeparate() throws {
    var values = try JSONValue(data: Data(fixture.utf8)).object
    values["searchName"] = .string("normalize-space(//a)")
    values["searchResult"] = .string("string(//a/@href)")
    let rule = try SourceRule(.object(values))
    let html =
        Data("<meta charset=gb2312><ul><li><a href='/a'>".utf8)
        + Data([0xD6, 0xD0, 0xCE, 0xC4]) + Data("</a></li><li><a href='/b'> B </a></li></ul>".utf8)
    let hits = try rule.parseSearch(html)
    #expect(hits.map(\.title) == ["中文", "B"])
    #expect(hits.map(\.source) == ["/a", "/b"])
    let modern = Data("<meta charset='gbk'><ul><li><a href='/a'>夕阳</a></li></ul>".utf8)
    #expect(try rule.parseSearch(modern).first?.title == "夕阳")
    values["searchList"] = .string("string(//li)")
    #expect(throws: MediaError.self) { try SourceRule(.object(values)).parseSearch(html) }
}

@Test func attributeSelectorsValidateAndStayInsideEachSearchHit() throws {
    var fields = try JSONValue(data: Data(fixture.utf8)).object
    fields["searchName"] = .string("//a/preceding-sibling::b")
    let html = Data("""
        <ul><li><b>甲</b><a class="watch later" title="[@class*='watch']|//note" href="/a"></a></li>
        <li><b>乙</b><a class="rewatch" href="/b"></a></li></ul>
        """.utf8)
    let a = RuleHit(title: "甲", source: "/a"), b = RuleHit(title: "乙", source: "/b")
    for (path, expected) in [
        ("//a[@class*='watch']", [a, b]),
        (#"//a[@class ~= "watch"]"#, [a]),
        ("//a[@class^='watch']", [a]),
        ("//a[@class$='watch']", [b]),
        ("//a[ends-with(@class, 'watch')]", [b]),
        (#"//a[@title="[@class*='watch']|//note"]"#, [a]),
    ] {
        fields["searchResult"] = .string(path)
        let rule = try SourceRule(.object(fields))
        #expect(try rule.parseSearch(html) == expected)
        #expect(try JSONValue(data: Data(rule.json.utf8))["searchResult"].text == path)
    }
    fields["searchList"] = .string("//li/a")
    fields["searchName"] = .string("preceding-sibling::b")
    fields["searchResult"] = .string("")
    #expect(try SourceRule(.object(fields)).parseSearch(html) == [a, b])
}

@Test func selectorLimitAppliesBeforeDialectExpansion() throws {
    var fields = try JSONValue(data: Data(fixture.utf8)).object
    let value = "中" + String(repeating: "x", count: 2048 - "//a[@class*='中']".utf8.count)
    fields["searchResult"] = .string("//a[@class*='\(value)']")
    _ = try SourceRule(.object(fields))
    fields["searchResult"] = .string("//a[@class*='\(value)x']")
    #expect(throws: MediaError.self) { try SourceRule(.object(fields)) }
}

@Test func bothSearchAndChaptersReturnManualVerification() throws {
    var values = try JSONValue(data: Data(fixture.utf8)).object
    values["antiCrawlerConfig"] = .object([
        "enabled": .bool(true), "captchaDetectValue": .string("//div[@id='verify']"),
    ])
    let rule = try SourceRule(.object(values))
    let data = Data("<div id='verify'>请到原站确认</div>".utf8)
    #expect(throws: NetworkFailure(.verify)) { try rule.parseSearch(data) }
    #expect(throws: NetworkFailure(.verify)) { try rule.parseRoads(data, source: "/a") }
}

@Test func manualVerificationIsBoundToOneProviderAndOneOrigin() async throws {
    let rule = try #require(SourceRule.importing(fixture).first)
    let other = try #require(SourceRule.importing(fixture.replacingOccurrences(of: "Test", with: "Other")).first)
    let pool = RuleConnections()
    let epoch = CatalogRouting.shared.snapshot.epoch
    let host = try #require(rule.base.host())
    let cookies = [host, "." + host, "cdn." + host].enumerated().compactMap { index, domain in
        HTTPCookie(properties: [
            .domain: domain, .path: "/", .name: "fixture" + String(index), .value: "demo", .secure: "TRUE",
        ])
    }
    let count = try await pool.acceptVerification(cookies, for: rule, at: rule.base, epoch: epoch)
    #expect(count == 1)
    let active = try await pool.cookies(for: rule, at: rule.base, epoch: epoch)
    #expect(active.map(\.name) == ["fixture0"])
    #expect(try await pool.cookies(for: other, at: other.base, epoch: epoch).isEmpty)
    let cdn = try WebAddress.checked("https://cdn.example.org/stream")
    #expect(try await pool.cookies(for: rule, at: cdn, epoch: epoch).isEmpty)
    await #expect(throws: NetworkFailure(.policy)) {
        try await pool.acceptVerification(cookies, for: rule, at: cdn, epoch: epoch)
    }
    await pool.clear()
    #expect(try await pool.cookies(for: rule, at: rule.base, epoch: epoch).isEmpty)
}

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
    try #require(!list.rules.isEmpty && list.invalidCount == 0)
    var pending = list.rules[...]
    var checked = 0
    var unsupported = 0
    while !pending.isEmpty {
        let batch = pending.prefix(3)
        pending = pending.dropFirst(batch.count)
        try await withThrowingTaskGroup(of: Bool.self) { group in
            for item in batch {
                group.addTask {
                    do {
                        let rule = try await repo.download(item)
                        guard rule.id == item.id, rule.version == item.version else {
                            throw NetworkFailure(.ruleMismatch)
                        }
                        guard rule.canExecute else { throw NetworkFailure(.invalidData) }
                        return true
                    } catch MediaError.unsupportedSearchPost {
                        return false
                    }
                }
            }
            for try await supported in group {
                if supported { checked += 1 } else { unsupported += 1 }
            }
        }
    }
    #expect(checked > 0 && checked + unsupported == list.rules.count)
    print("公开仓库 \(list.rules.count) 条，规则校验通过 \(checked) 条，跨站搜索 POST 受限 \(unsupported) 条")
}

@Test func verifiedProviderFormsKeepLegacyBytesAndNeverPostToOtherOrigins() throws {
    var fields = try JSONValue(data: Data(fixture.utf8)).object
    fields["baseURL"] = .string("https://example.org/section")
    fields["searchURL"] = .string("./search?wd=@keyword&page=1")
    fields["usePost"] = .bool(true)
    fields["charset"] = .string("GBK")
    let form = try SourceRule(.object(fields))
    #expect(form.canExecute)
    #expect(!form.searchPostRequiresSameOrigin)
    let request = try form.searchRequest(for: "中文 +&")
    #expect(request.httpMethod == "POST")
    #expect(request.url?.absoluteString == "https://example.org/section/search")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
    #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self) == "wd=%D6%D0%CE%C4%20%2B%26&page=1")
    #expect(throws: MediaError.self) { try form.searchRequest(for: "𠀀") }
    let data =
        Data("<li><a href='info/42'>".utf8) + Data([0xD6, 0xD0, 0xCE, 0xC4])
        + Data("</a></li>".utf8)
    #expect(try form.parseSearch(data).first?.title == "中文")
    fields["searchURL"] = .string("https://other.example.org/s?q=@keyword")
    let other = try SourceRule(.object(fields))
    #expect(!other.canExecute)
    #expect(other.searchPostRequiresSameOrigin)
    #expect(throws: NetworkFailure(.policy)) { try other.searchRequest(for: "中文") }
    fields["searchURL"] = .string("http://other.example.org/s?q=@keyword")
    let insecure = try SourceRule(.object(fields))
    #expect(!insecure.canExecute && !insecure.searchPostRequiresSameOrigin)
    fields["usePost"] = .bool(false)
    fields["charset"] = .string("gb18030")
    fields["searchURL"] = .string("../search/@keyword?q=@keyword")
    let get = try SourceRule(.object(fields)).searchRequest(for: "𠀀")
    #expect(get.httpMethod == "GET" && get.httpBody == nil)
    #expect(get.url?.absoluteString == "https://example.org/search/%952%826?q=%952%826")
}

@Test func relativeRoadsScopeGroupedSelectorsAndSkipEmptyControls() throws {
    var fields = try JSONValue(data: Data(fixture.utf8)).object
    fields["baseURL"] = .string("https://example.org/section")
    fields["searchURL"] = .string("find?k=@keyword")
    fields["chapterResult"] = .string("(//a | //button/@data-url)")
    let rule = try SourceRule(.object(fields))
    let search = Data(
        """
        <ul><li><a></a><a href="#" data-href="shows/42/index.html" title="样本"><i></i></a></li>
        <li><a href="#">占位</a></li></ul>
        """.utf8)
    let hits = try rule.parseSearch(search)
    #expect(hits == [RuleHit(title: "样本", source: "shows/42/index.html")])
    let hit = try #require(hits.first)
    #expect(try rule.chapterRequest(for: hit.source).url?.path == "/section/shows/42/index.html")
    let html = Data(
        """
        <ul><a href="#"></a><a></a></ul>
        <ul><a href="../../play/1">第1集</a><a data-href="./two" title="第二集"></a></ul>
        <ul><button data-url="/alt/1" aria-label="EP01"></button><a href="?part=2">02</a></ul>
        """.utf8)
    let roads = try rule.parseRoads(html, source: hit.source)
    #expect(roads.map { $0.episodes.map(\.number) } == [[1, 2], [1, 2]])
    #expect(
        roads.map { $0.episodes.map(\.url.absoluteString) } == [
            ["https://example.org/section/play/1", "https://example.org/section/shows/42/two"],
            ["https://example.org/alt/1", "https://example.org/section/shows/42/index.html?part=2"],
        ])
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

@Test func xpathCountsSeparateMissingFieldsFromDuplicates() throws {
    var fields = try JSONValue(data: Data(fixture.utf8)).object
    fields["searchList"] = .string("//ol/li")
    let rule = try SourceRule(.object(fields))
    let html = Data("""
        <ol><li><a href="/show">甲</a></li><li><a href="/show">重复</a></li>
        <li><a href="/other"></a></li><li></li><li><a href="#">占位</a></li></ol>
        <ul></ul><ul><li><a href="http://example.net/blocked">无效</a></li></ul>
        <ul><li><a href="#">占位</a></li><li><a href="/one">EP1</a></li><li><a href="/one">重复</a></li></ul>
        """.utf8)
    let search = try rule.inspectSearch(html)
    let rows = try #require(search.xpath)
    #expect(rows.rows == 5 && rows.missingTitles == 2 && rows.invalidLinks == 1)
    #expect(search.hits == [RuleHit(title: "甲", source: "/show")])

    let detail = try rule.inspectRoads(html, source: "/show")
    let counts = try #require(detail.xpath)
    #expect(counts.roads == 3 && counts.emptyRoads == 1)
    #expect(counts.nodes == 4 && counts.invalidLinks == 2)
    #expect(detail.roads.map { $0.episodes.map(\.name) } == [["EP1"]])
}

@Test func xpathZeroMatchesDifferFromAPIMode() throws {
    let rule = try #require(SourceRule.importing(fixture).first)
    let html = Data("<p>没有匹配行</p>".utf8)
    let search = try rule.inspectSearch(html)
    let detail = try rule.inspectRoads(html, source: "/show")
    #expect(search.hits.isEmpty && search.xpath?.rows == 0)
    #expect(detail.roads.isEmpty && detail.xpath?.roads == 0 && detail.xpath?.nodes == 0)

    let api = try #require(SourceRule.importing(apiFixture).first)
    let json = Data(#"{"results":[],"season":2,"list":[]}"#.utf8)
    #expect(try api.inspectSearch(json).xpath == nil)
    #expect(try api.inspectRoads(json, source: "7").xpath == nil)
}

@Test func legacyAPISearchEncodesTheURLQueryAndFormExactlyOnce() throws {
    var fields = try JSONValue(data: Data(apiFixture.utf8)).object
    fields["searchEncoding"] = .string("GB18030")
    var config = fields["searchApiConfig"]?.object ?? [:]
    config["request"] = .object([
        "url": .string("/api/@keyword"), "query": .object(["q": .string("@keyword")]),
        "method": .string("POST"), "bodyType": .string("form"),
        "body": .object(["wd": .string("@keyword")]),
    ])
    fields["searchApiConfig"] = .object(config)
    let request = try SourceRule(.object(fields)).searchRequest(for: "中+")
    #expect(request.url?.absoluteString == "https://example.org/api/%D6%D0%2B?q=%D6%D0%2B")
    #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self) == "wd=%D6%D0%2B")
}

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

private actor ListedChapters: RuleTransport {
    let response: Data
    private(set) var requests: [String] = []

    init(_ list: String) {
        response = Data(#"{"season":2,"list":\#(list)}"#.utf8)
    }

    func load(_ request: URLRequest, for rule: SourceRule) async throws -> Data {
        requests.append(rule.id + (request.url?.path ?? ""))
        return response
    }
}

@Test func savedSourceListingKeepsGapsOnTheNamedRoad() async throws {
    let rule = try #require(SourceRule.importing(apiFixture).first)
    let other = try #require(SourceRule.importing(fixture).first)
    var binding = RuleBinding(ruleID: rule.id, source: "7", title: "样本", road: 0, offset: 12)
    binding.roadName = "A"
    binding.numbering = .labels
    let catalog = (1...5).map { Episode(id: $0, number: $0, ordinal: String($0 + 12)) }
    let probe = ListedChapters(#"""
        [{"name":"B","episodes":[{"name":"EP15"}]},
         {"name":"A","episodes":[{"name":"EP16"},{"name":"第15集预告"},{"name":"EP14"},{"name":"EP13"},
                                 {"name":"EP5"},{"name":"EP1"}]}]
        """#)
    await #expect(throws: MediaError.self) {
        try await SourceLineup.listedEpisodes(showID: 42, binding: binding, enabled: [other], using: probe)
    }
    let result = try await SourceLineup.listedEpisodes(
        showID: 42, binding: binding, catalog: catalog, enabled: [other, rule], using: probe)
    #expect(result.road == 1)
    #expect(result.numbers == [1, 2, 4])
    #expect(await probe.requests == ["api/detail/7"])

    // The same road gained EP13 after EP1 was saved automatically.
    var automatic = binding
    automatic.offset = 0
    automatic.requiresExplicitNumbers = true
    let rechecked = try await SourceLineup.listedEpisodes(
        showID: 42, binding: automatic, catalog: catalog, enabled: [other, rule], using: probe)
    #expect(rechecked.numbers == [5])
    #expect(await probe.requests == ["api/detail/7", "api/detail/7"])
}

@Test func savedSourceListingRequiresUnambiguousLabelsAndRoad() async throws {
    let rule = try #require(SourceRule.importing(apiFixture).first)
    var binding = RuleBinding(ruleID: rule.id, source: "7", title: "样本", road: 0)
    binding.roadName = "A"
    let probe = ListedChapters(#"""
        [{"name":"A","episodes":[{"name":"EP2"},{"name":"EP1"},{"name":"EP3"},{"name":"第3集"},{"name":""}]}]
        """#)
    let result = try await SourceLineup.listedEpisodes(
        showID: 42, binding: binding, enabled: [rule], using: probe)
    #expect(result.numbers == [1, 2])
    let duplicate = ListedChapters(#"""
        [{"name":"A","episodes":[{"name":"EP1"}]},{"name":"A","episodes":[{"name":"EP2"}]}]
        """#)
    await #expect(throws: MediaError.self) {
        try await SourceLineup.listedEpisodes(showID: 42, binding: binding, enabled: [rule], using: duplicate)
    }
    binding.numbering = .order
    await #expect(throws: MediaError.self) {
        try await SourceLineup.listedEpisodes(showID: 42, binding: binding, enabled: [rule], using: probe)
    }
    #expect(await probe.requests == ["api/detail/7"])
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

@Test func episodeAttributesUseTheLinksLabelWithoutTreatingURLsOrRowOrderAsNumbers() throws {
    let document = Data(
        """
        <ul>
        <li><a href='/twelve'>第十二話</a></li>
        <li><a href='/two' title='EP02' aria-label='第 2 集'><img src='/icon'></a></li>
        <li><a href='/preview' title='第九话'>预告</a></li>
        <li><a href='/ambiguous' title='第六集' aria-label='第七集'></a></li>
        <li><a href='28'></a></li>
        <li><a href='/split'>第 2 0 集</a></li>
        </ul>
        """.utf8)
    let hit = RuleHit(title: "样例", source: "/show")
    for selector in ["//li/a", "//li/a/@href"] {
        var fields = try JSONValue(data: Data(fixture.utf8)).object
        fields["chapterResult"] = .string(selector)
        let roads = try SourceRule(.object(fields)).parseRoads(document, source: hit.source)
        let episodes = try #require(roads.first?.episodes)
        #expect(episodes.count == 6)
        #expect(episodes.filter(\.explicitlyNumbered).compactMap(\.number) == [12, 2])
        let match = try #require(AutomaticSourceMatch.binding(ruleID: "test", hit: hit, roads: roads, episode: 12))
        let list = try SourceLineup(roads: roads, binding: match, episode: 12)
        #expect(list.episodes.map(\.number) == [2, 12])
        #expect(list.episodes[list.initial].source.url.path == "/twelve")
        #expect(episodes.last?.number == nil)
    }
}

@Test func writtenEpisodeOrdinalsRequireBothMarkersAndAUniqueNumber() throws {
    #expect(SourceEpisode.bareNumber(in: "第一集") == 1)
    #expect(SourceEpisode.bareNumber(in: "第十回") == 10)
    #expect(SourceEpisode.bareNumber(in: "第 二十 话") == 20)
    #expect(SourceEpisode.bareNumber(in: "第九十九話") == 99)
    for label in ["十二", "第二季", "第十集预告", "第十十一话", "第一二集", "第九至十集"] {
        #expect(SourceEpisode.bareNumber(in: label) == nil)
    }
    let hit = RuleHit(title: "样例", source: "/show")
    let episodes = try ["第十二集", "EP12"].enumerated().map { index, word in
        SourceEpisode(name: word, url: try WebAddress.checked("https://example.org/\(index)"))
    }
    let road = SourceRoad(name: "A", episodes: episodes)
    #expect(AutomaticSourceMatch.binding(ruleID: "test", hit: hit, roads: [road], episode: 12) == nil)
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
        fields[key] = .string("https://private:pass@example.org/s")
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
