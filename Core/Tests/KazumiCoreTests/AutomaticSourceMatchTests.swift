import Foundation
import Testing
@testable import KazumiCore

@Test func automaticMatchingRequiresOneExactPublicTitle() {
    let show = Show(id: 12, title: "夏 日来信！ 第二季", original: "Summer Letter! 2")
    let exact = RuleHit(title: "夏日来信!第二季", source: "1")
    let original = RuleHit(title: "ＳＵＭＭＥＲ letter! 2", source: "2")
    let other = [
        RuleHit(title: "夏日来信！", source: "3"), RuleHit(title: "夏日来信！！第二季", source: "4"),
        RuleHit(title: "夏日来信！ 第二季 剧场版", source: "5"),
    ]
    #expect(AutomaticSourceMatch.uniqueHit(for: show, in: other + [exact]) == exact)
    #expect(AutomaticSourceMatch.uniqueHit(matching: [show.title], in: other + [exact, exact]) == exact)
    #expect(AutomaticSourceMatch.uniqueHit(matching: [show.title], in: other + [original]) == nil)
    #expect(AutomaticSourceMatch.uniqueHit(for: show, in: [original]) == original)
    #expect(AutomaticSourceMatch.uniqueHit(for: show, in: [original, exact]) == nil)
    #expect(AutomaticSourceMatch.uniqueHit(for: show, in: other) == nil)
    #expect(AutomaticSourceMatch.uniqueHit(for: show, in: [exact, .init(title: exact.title, source: "6")]) == nil)
    #expect(AutomaticSourceMatch.uniqueHit(for: .personal(title: exact.title), in: [exact]) == nil)
    #expect(AutomaticSourceMatch.uniqueHit(for: .init(id: 0, title: exact.title), in: [exact]) == nil)
}

@Test func automaticLineupRejectsUnmarkedDuplicatesAndSpecialsEvenWhenReopened() throws {
    let hit = RuleHit(title: "暮色湖畔", source: "1")
    func road(_ labels: [String]) throws -> SourceRoad {
        try SourceRoad(
            name: "线路",
            episodes: labels.enumerated().map { index, name in
                SourceEpisode(
                    label: name, index: index, url: try WebAddress.checked("https://demo.example.org/\(index)"))
            })
    }
    let unsafe = try [
        road(["", ""]), road(["上", "下"]), road(["第1集", "第2集", "EP02"]), road(["第1集", "第2集预告"]),
        road(["2.5", "2-3集"]), road(["第1集", "第3集"]), road(["第 2 0 集"]),
    ]
    #expect(AutomaticSourceMatch.binding(ruleID: "a", hit: hit, roads: unsafe, episode: 2) == nil)
    let valid = try road(["预告", "第３話", "EP02", "第 1 集", "04番外", "05"])
    let roads = unsafe + [valid]
    let match = try #require(AutomaticSourceMatch.binding(ruleID: "a", hit: hit, roads: roads, episode: 2))
    #expect(match.road == unsafe.count)
    let list = try SourceLineup(roads: roads, binding: match, episode: 2)
    #expect(list.episodes.map(\.number) == [1, 2, 3, 5])
    #expect(list.episodes[list.initial].source == valid.episodes[2])
    let saved = try JSONDecoder().decode(RuleBinding.self, from: JSONEncoder().encode(list.binding))
    #expect(throws: MediaError.self) { try SourceLineup(roads: roads, binding: saved, episode: 4) }
    let manual = try SourceLineup(roads: roads, binding: saved, episode: 4, selecting: 4)
    #expect(manual.episodes[manual.initial].source.name == "04番外")
    #expect(manual.binding.requiresExplicitNumbers == nil)
    #expect(throws: MediaError.self) {
        try SourceLineup(roads: unsafe + [unsafe[0]], binding: saved, episode: 2)
    }
    let confirmed = try SourceLineup(
        roads: unsafe, binding: .init(ruleID: "a", source: "1", title: hit.title, road: 1), episode: 2, selecting: 1
    )
    #expect(confirmed.binding.numbering == .order)
}
