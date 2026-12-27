import Foundation
import Testing
@testable import KazumiCore

private let source = RuleBinding(ruleID: "demo", source: "s", title: "测试", road: 0)
private func road(_ names: [String], _ title: String = "A") throws -> SourceRoad {
    let items = try names.enumerated().map { index, label in
        let url = try WebAddress.checked("https://demo.example.org/\(index).mp4")
        return SourceEpisode(name: label, url: url)
    }
    return SourceRoad(name: title, episodes: items)
}

@Test func mixedEpisodesAndRoadOrder() throws {
    let first = try road(["预告", "第３集", "第 02 集", "第１集", "SP", "720p", "12-13集", "2026年预告", "4K"])
    let second = try road(["EP1", "EP2", "EP3"], "B")
    #expect(first.index(for: 1) == 3)
    let result = try SourceLineup(roads: [first, second], binding: source, episode: 1, selecting: 3)
    #expect(result.episodes.map(\.number) == [1, 2, 3])
    #expect(result.binding.offset == 0)
    #expect(result.binding.numbering == .labels)
    let saved = try JSONDecoder().decode(RuleBinding.self, from: JSONEncoder().encode(result.binding))
    let resumed = try SourceLineup(roads: [second, first], binding: saved, episode: 2)
    #expect(resumed.binding.road == 1)
    #expect(resumed.episodes[resumed.initial].source == first.episodes[2])
    #expect(throws: MediaError.self) { try SourceLineup(roads: [second], binding: saved, episode: 2) }
    #expect(throws: MediaError.self) { try SourceLineup(roads: [first], binding: saved, episode: 4) }
}

@Test func ambiguousSourcesStayManual() throws {
    let mixed = try road(["预告", "第1集 A", "第1集 B", "EP2", "SP", "EP3"])
    #expect(mixed.index(for: 1) == nil)
    #expect(throws: MediaError.self) { try SourceLineup(roads: [mixed], binding: source, episode: 1) }
    let chosen = try SourceLineup(roads: [mixed], binding: source, episode: 1, selecting: 2)
    #expect(chosen.episodes.count == 1)
    #expect(chosen.episodes.first?.source.name == "第1集 B")
    let reopened = try SourceLineup(roads: [mixed], binding: chosen.binding, episode: 1)
    #expect(reopened.episodes.first?.source == mixed.episodes[2])
    #expect(throws: MediaError.self) { try SourceLineup(roads: [mixed], binding: chosen.binding, episode: 2) }
    let duplicate = try road(["EP1", "EP1"])
    let one = try SourceLineup(roads: [duplicate], binding: source, episode: 1, selecting: 0)
    #expect(throws: MediaError.self) { try SourceLineup(roads: [duplicate], binding: one.binding, episode: 1) }
}

@Test func orderedAndOffsetEpisodes() throws {
    let ordered = try road(["春", "夏", "秋"])
    let start = try SourceLineup(roads: [ordered], binding: source, episode: 1, selecting: 1)
    #expect(start.episodes.map(\.source.name) == ["夏", "秋"])
    #expect(start.binding.numbering == .order)
    let numbered = try road(["EP13", "EP14", "EP16"])
    #expect(throws: MediaError.self) { try SourceLineup(roads: [numbered], binding: start.binding, episode: 2) }
    let later = try SourceLineup(roads: [numbered], binding: source, episode: 1, selecting: 0)
    #expect(later.binding.offset == 12)
    #expect(later.episodes.map(\.number) == [1, 2, 4])
    #expect(throws: MediaError.self) { try SourceLineup(roads: [numbered], binding: later.binding, episode: 3) }
    let old = try JSONDecoder().decode(
        RuleBinding.self, from: Data(#"{"title":"Demo","ruleID":"demo","source":"s","road":0,"offset":12}"#.utf8))
    let migrated = try SourceLineup(roads: [numbered], binding: old, episode: 4)
    #expect(migrated.initial == 2)
    #expect(migrated.binding.numbering == .labels)
}
