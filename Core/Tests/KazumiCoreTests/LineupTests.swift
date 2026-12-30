import Foundation
import Testing
@testable import KazumiCore

private let source = RuleBinding(ruleID: "demo", source: "s", title: "测试", road: 0)
private func road(_ names: [String], _ title: String = "A") throws -> SourceRoad {
    let items = try names.enumerated().map { index, label in
        let url = try WebAddress.checked("https://demo.example.org/\(index).mp4")
        return SourceEpisode(label: label, index: index, url: url)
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

@Test func manualLookupKeepsOriginalRoadPositions() throws {
    let first = try road(["EP101", "EP11", "EP10", "预告", "EP3", "EP1", "SP", "EP1"])
    let matches = try #require(first.matchingEpisodeIndices(for: " １ "))
    try #require(matches == [5, 7])
    #expect(first.matchingEpisodeIndices(for: "预告") == [3])
    #expect(first.matchingEpisodeIndices(for: "sp") == [6])
    #expect(first.matchingEpisodeIndices(for: "2") == [])
    #expect(first.matchingEpisodeIndices(for: "  ") == nil)

    let second = try road(["", "EP1"], "B")
    let roads = [first, second]
    let chosen = try SourceLineup(roads: roads, binding: source, episode: 4, selecting: matches[1])
    #expect(chosen.episodes[chosen.initial].source == first.episodes[7])
    #expect(chosen.binding.numbering == .single(number: 4, index: 7, title: "EP1"))

    let next = try #require(second.matchingEpisodeIndices(for: "第1集"))
    try #require(next == [1])
    #expect(second.index(for: 1) == 1)
    let hit = RuleHit(title: source.title, source: source.source)
    #expect(AutomaticSourceMatch.binding(ruleID: source.ruleID, hit: hit, roads: [second], episode: 1) != nil)
    var binding = source
    binding.road = 1
    let switched = try SourceLineup(roads: roads, binding: binding, episode: 4, selecting: next[0])
    #expect(switched.binding.road == 1)
    #expect(switched.episodes[switched.initial].source == second.episodes[1])
}

@Test func unnamedRowsDoNotSupplyEpisodeNumbers() throws {
    let mixed = try road(["EP1", "", "EP3"])
    let first = try SourceLineup(roads: [mixed], binding: source, episode: 1, selecting: 0)
    #expect(first.episodes.map(\.number) == [1, 3])
    #expect(mixed.matchingEpisodeIndices(for: "2") == [])
    #expect(throws: MediaError.self) {
        try SourceLineup(roads: [mixed], binding: first.binding, episode: 2)
    }

    let selected = try SourceLineup(roads: [mixed], binding: source, episode: 2, selecting: 1)
    let resumed = try SourceLineup(roads: [mixed], binding: selected.binding, episode: 2)
    #expect(resumed.episodes.map(\.source) == [mixed.episodes[1]])

    let unnamed = try road(["", ""])
    let ordered = try SourceLineup(roads: [unnamed], binding: source, episode: 1, selecting: 0)
    #expect(ordered.binding.numbering == .order)
    #expect(ordered.episodes.map(\.source) == unnamed.episodes)
    let hit = RuleHit(title: source.title, source: source.source)
    #expect(AutomaticSourceMatch.binding(ruleID: source.ruleID, hit: hit, roads: [unnamed], episode: 1) == nil)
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

private let secondSeason = [
    Episode(id: 31, number: 1, ordinal: "13"), Episode(id: 32, number: 2, ordinal: "14"),
]

@Test func automaticLineupSkipsConflictingCatalogNumbers() throws {
    let hit = RuleHit(title: source.title, source: source.source)
    let both = try road(["EP1", "EP13"])
    let later = try road(["EP1", "EP2", "EP14", "EP3"], "B")
    func match(_ roads: [SourceRoad]) -> RuleBinding? {
        AutomaticSourceMatch.binding(ruleID: source.ruleID, hit: hit, roads: roads, episode: 1, catalog: secondSeason)
    }
    #expect(SourceLineup.suggestion(for: 1, catalog: secondSeason, roads: [both], candidate: source) == nil)
    #expect(match([both]) == nil)
    #expect(try match([road(["EP13"])]) == nil)
    let fallback = try #require(match([both, later]))
    #expect(fallback.road == 1)
    let queue = try SourceLineup(roads: [both, later], binding: fallback, episode: 1, catalog: secondSeason)
    #expect(queue.episodes.prefix(2).map(\.number) == [1, 3])

    let saved = try #require(match([try road(["EP1"])]))
    #expect(throws: MediaError.self) {
        try SourceLineup(roads: [both], binding: saved, episode: 1, catalog: secondSeason)
    }
    let chosen = try SourceLineup(roads: [both], binding: saved, episode: 1, catalog: secondSeason, selecting: 1)
    #expect(chosen.binding.offset == 12)
    let resumed = try SourceLineup(roads: [both], binding: chosen.binding, episode: 1, catalog: secondSeason)
    #expect(resumed.episodes[resumed.initial].source == both.episodes[1])
}

@Test func continuousLabelDoesNotFillAnotherSeasonPosition() throws {
    let catalog = Bangumi.mainEpisodes(
        (13...25).map {
            .object(["id": .int($0), "type": .int(0), "sort": .int($0)])
        })
    let roads = [try road((13...24).map { "EP\($0)" })]
    let hit = RuleHit(title: source.title, source: source.source)
    #expect(catalog.first?.ordinal == "13" && catalog.last?.ordinal == "25")
    #expect(
        AutomaticSourceMatch.binding(
            ruleID: source.ruleID, hit: hit, roads: roads, episode: 13, catalog: catalog) == nil)
    #expect(SourceLineup.suggestion(for: 13, catalog: catalog, roads: roads, candidate: source) == nil)

    let saved = try #require(
        AutomaticSourceMatch.binding(ruleID: source.ruleID, hit: hit, roads: roads, episode: 13))
    #expect(throws: MediaError.self) {
        try SourceLineup(roads: roads, binding: saved, episode: 13, catalog: catalog)
    }
    let mixed = try road(["EP12", "EP13", "EP26"])
    let queue = try SourceLineup(roads: [mixed], binding: saved, episode: 12, catalog: catalog)
    #expect(queue.episodes.map(\.number) == [12, 26])

    let first = try #require(SourceLineup.suggestion(for: 1, catalog: catalog, roads: roads, candidate: source))
    #expect(first.index == 0)
    let chosen = try SourceLineup(
        roads: roads, binding: saved, episode: 1, catalog: catalog, selecting: first.index)
    #expect(chosen.binding.offset == 12)
    #expect(chosen.episodes.map(\.number) == Array(1...12))
}

@Test func manualContinuousNumbersKeepSeasonProgress() throws {
    let reversed = try road(["第14集", "第13集"])
    let suggestion = try #require(SourceLineup.suggestion(
        for: 1, catalog: secondSeason, roads: [reversed], candidate: source))
    #expect(suggestion.index == 1)
    #expect(suggestion.saved == nil)
    let hit = RuleHit(title: source.title, source: source.source)
    #expect(AutomaticSourceMatch.binding(ruleID: source.ruleID, hit: hit, roads: [reversed], episode: 1) == nil)

    let lineup = try SourceLineup(roads: [reversed], binding: source, episode: 1, selecting: suggestion.index)
    var entry = LibraryEntry(show: Show(id: 517, title: "暮色湖畔 第二季", episodeCount: 2))
    entry.binding = lineup.binding
    entry.record(PlaybackMark(episode: lineup.episodes[lineup.initial].number, elapsed: 42, duration: 600))
    let restored = try JSONDecoder().decode(LibraryEntry.self, from: JSONEncoder().encode(entry))
    #expect(restored.progress[1]?.elapsed == 42)
    #expect(restored.progress[13] == nil)
    let saved = try #require(restored.binding)
    #expect(saved.offset == 12)
    #expect(saved.numbering == .labels)
    let next = try SourceLineup(roads: [reversed], binding: saved, episode: 2)
    #expect(next.episodes[next.initial].source == reversed.episodes[0])
    #expect(next.episodes[next.initial].number == 2)

    // A later list may also carry season numbers. Keep the explicit choice on this source only.
    let both = try road(["EP2", "EP14"])
    let confirmed = try #require(SourceLineup.suggestion(
        for: 2, catalog: secondSeason, roads: [both], candidate: source, saved: saved))
    #expect(confirmed.index == 1)
    #expect(confirmed.saved == saved)
    let other = RuleBinding(ruleID: source.ruleID, source: "other", title: source.title, road: 0)
    #expect(SourceLineup.suggestion(for: 2, catalog: secondSeason, roads: [both], candidate: other, saved: saved) == nil)
}

@Test func manualSuggestionRequiresUniqueEpisodeEvidence() throws {
    func suggested(_ names: [String], catalog: [Episode] = secondSeason) throws -> Int? {
        SourceLineup.suggestion(for: 1, catalog: catalog, roads: [try road(names)], candidate: source)?.index
    }
    #expect(try suggested(["EP2", "第１集"]) == 1)
    #expect(try suggested(["EP1"], catalog: []) == 0)
    #expect(try suggested(["14", "13"], catalog: []) == nil)
    #expect(try suggested(["13"], catalog: [Episode(id: 31, number: 1, ordinal: "13.5")]) == nil)
    #expect(try suggested(["13"], catalog: secondSeason + [Episode(id: 33, number: 3, ordinal: "13")]) == nil)
    for names in [["1", "13"], ["1", "EP1", "13"], ["EP13", "13"], ["第13集预告"], ["SP13"], ["13.5"], ["预告"]] {
        #expect(try suggested(names) == nil)
    }
}
