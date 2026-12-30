import Foundation
import Testing
@testable import KazumiCore

/// Synthetic fixtures exercise the exact selectors from the local upstream checkout.
/// No third-party HTML, video, API responses, secrets, or cookies are bundled or requested.
private struct RuleSample {
    let search: String
    let detail: String
    let roadCount: Int
    init(_ search: String, _ detail: String, _ roadCount: Int = 1) {
        self.search = search
        self.detail = detail
        self.roadCount = roadCount
    }
}

private func ruleSamples() -> [String: RuleSample] {
    let name = "风之旅"
    let link = "<a href='/title/42'>\(name)</a>"
    let eps = "<a href='/1.mp4'>1</a><a href='/2.mp4'>2</a>"
    let list = "<li><a href='/1.mp4'>1</a></li><li><a href='/2.mp4'>2</a></li>"
    let search = #"{"list":[{"name":"风之旅","id":42}]}"#
    let first = "<div></div><div>"
    let close = "</div>"
    let roads =
        #"{"vod_play_from":"A$$$B","vod_play_url":"1$https://example.org/1.mp4#2$https://example.org/2.mp4$$$1$https://example.org/a.mp4#2$https://example.org/b.mp4"}"#
    return [
        "7sefun": .init(
            String(repeating: first, count: 4) + "<div><div>\(link)</div><div>\(name)</div></div>"
                + String(repeating: close, count: 4),
            String(repeating: first, count: 3) + "<div>\(first)<div><div>\(eps)</div></div></div></div>"
                + String(repeating: close, count: 3)
        ),
        "AGE": .init(
            first
                + "<div><section><div><div><div><div><div>\(first)<h5>\(link)</h5></div></div></div></div></div></div></section></div></div>",
            first + "<div><section><div>" + String(repeating: first, count: 3) + "<div><ul>\(list)</ul></div>"
                + String(repeating: close, count: 4) + "</section></div></div>"
        ),
        "cyfz": .init(search, "{\"data\":" + roads + "}", 2),
        "dalvdm": .init(
            search,
            "<div id='playlist1' class='lists-box'><a href='/index.php/vod/play/1'>1</a><a href='/index.php/vod/play/2'>2</a></div>"
        ),
        "DM84": .init(
            "<ul class='v_list'><li><a class='title' href='/42'>\(name)</a></li></ul>",
            "<div id='play_list'><ul>\(list)</ul></div>"),
        "Fantuan": .init("<div class='ft-poster'>\(link)</div>", "<div class='ft-ep-pane'>\(eps)</div>"),
        "giriGiriLove": .init(
            #"{"info":{"rows":[{"vod_name":"风之旅","vod_id":42}]}}"#, "{\"info\":" + roads + "}", 2),
        "LMM": .init(
            "<div id='mdym'><div><h6 class='title'>\(link)</h6></div></div>",
            "<div class='module-player-list'><div class='scroll-content'>\(eps)</div></div>"),
        "lzizy": .init(#"{"list":[{"vod_name":"风之旅","vod_id":42}]}"#, "{\"list\":[" + roads + "]}", 2),
        "mifun": .init(
            "<div class='hl-item-content'><div class='hl-item-title'>\(link)</div></div>",
            "<div class='hl-tabs-box'><div class='hl-list-wrap'><a href='/vodplay/1'>1</a><a href='/vodplay/2'>2</a></div></div>"
        ),
        "moonci": .init(
            search,
            "<div class='hl-play-source'><ul class='hl-plays-list'><li><a href='/play/1'>1</a></li><li><a href='/play/2'>2</a></li></ul></div>"
        ),
        "mutefun": .init(
            "<section class='search-results-section'><a class='video-card' href='/42'><span class='video-card-title'>\(name)</span></a></section>",
            "<div class='episode-panel'><div class='episode-list'>\(eps)</div></div>"),
        "xzh": .init(
            "<div class='uk-animation-slide-bottom-small'><a href='/42'><h3>\(name)</h3></a></div>",
            "<div class='episode-grid'>\(eps)</div>"),
        "zakoway": .init(#"{"data":[{"name_cn":"风之旅","id":42}]}"#, #"{"data":[{"sort":1},{"sort":2}]}"#),
    ]
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["KAZUMI_RULES_DIR"] != nil))
func activeRuleSamples() throws {
    let root = try #require(ProcessInfo.processInfo.environment["KAZUMI_RULES_DIR"])
    let folder = URL(filePath: root, directoryHint: .isDirectory)
    let index = try JSONDecoder().decode(
        [CatalogRule].self, from: Data(contentsOf: folder.appending(path: "index.json")))
    let fixtures = ruleSamples()
    var passed = 0
    for item in index {
        let name = item.name
        guard let sample = fixtures[name] else { Issue.record("新增规则 \(name) 缺少样本"); continue }
        let rule = try SourceRule(JSONValue(data: Data(contentsOf: folder.appending(path: name + ".json"))))
        if name == "zakoway" {
            // This fixture submits the keyword to a different origin. Still exercise both parsers below.
            #expect(rule.searchPostRequiresSameOrigin)
            #expect(!rule.canExecute)
            #expect(throws: NetworkFailure(.policy)) { try rule.searchRequest(for: "风 之旅 +&") }
        } else {
            #expect(rule.canExecute, "\(name) 配置了可执行的 HTTPS 端点")
            let request = try rule.searchRequest(for: "风 之旅 +&")
            #expect(request.url?.scheme == "https", "\(name) 搜索")
        }
        let results = try rule.parseSearch(Data(sample.search.utf8))
        guard let match = results.first else { Issue.record("\(name) 未解析搜索样本"); continue }
        #expect(match.title == "风之旅", "\(name) 标题")
        let show = Show(id: 42, title: "风之旅")
        #expect(AutomaticSourceMatch.uniqueHit(for: show, in: results) == match, "\(name) 同名匹配")
        let detail = try rule.chapterRequest(for: match.source)
        #expect(detail.url?.scheme == "https", "\(name) 分集")
        #expect(rule.targets.contains(try #require(detail.url?.host())), "\(name) 分集站点")
        let roads = try rule.parseRoads(Data(sample.detail.utf8), source: match.source)
        #expect(roads.count == sample.roadCount, "\(name) 线路数量")
        let binding = try #require(
            AutomaticSourceMatch.binding(ruleID: rule.id, hit: match, roads: roads, episode: 2),
            "\(name) 自动匹配第二集")
        let lineup = try SourceLineup(roads: roads, binding: binding, episode: 2)
        #expect(lineup.episodes[lineup.initial].number == 2, "\(name) 自动播放集号")
        for road in roads {
            #expect(road.episodes.map(\.number) == [1, 2], "\(name) 分集编号")
            #expect(road.episodes.allSatisfy { WebAddress.allowed($0.url) }, "\(name) 分集地址")
        }
        if name == "zakoway" { #expect(roads.first?.episodes.last?.url.query == "ep=2") }
        if name == "cyfz" { #expect(roads.last?.episodes.first?.url.lastPathComponent == "42-1-2.html") }
        if name == "giriGiriLove" {
            #expect(
                roads.first?.episodes.first?.url.query?.contains("url=https%3A%2F%2Fexample.org%2F1.mp4") == true)
        }
        if !roads.isEmpty { passed += 1 }
    }
    #expect(passed == index.count)
    print("按当前索引的本地搜索、分集样本 \(passed)/\(index.count)")
}
