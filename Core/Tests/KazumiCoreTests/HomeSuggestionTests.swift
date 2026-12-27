import Foundation
import Testing
@testable import KazumiCore

@Test func recommendationsComeOnlyFromPublicFavorites() throws {
    var library = MediaLibrary()
    let subject = Show(id: 1, title: "甲", tags: ["TV", "奇幻", "冒险", "日本", "2026年"], studio: "Studio A")
    let candidates = [
        Show(id: 2, title: "同制作", tags: ["奇幻"], studio: "Studio A"),
        Show(id: 3, title: "同类型", tags: ["冒险", "奇幻", "冒险"]),
        Show(id: 4, title: "同年份", tags: ["2026年", "TV", "日本"]),
        Show(id: 5, title: "已看完", tags: ["奇幻"]),
        Show(id: 6, title: "仅本地", tags: ["私人"]),
        Show(id: 7, title: "已匹配", tags: ["冒险"]),
        Show(id: -8, title: "自有文件", tags: ["奇幻"]),
    ]
    library.edit(Show(id: -5, title: "自有", tags: ["私人"])) { $0.favorite = true }
    library.edit(candidates[3]) { $0.shelf = .finished }
    var matched = LibraryEntry(show: .personal(title: "已匹配"))
    try matched.associate(candidates[5], startingEpisode: 1)
    library.entries[matched.id] = matched
    #expect(library.suggestions(in: candidates).isEmpty)
    library.edit(subject) { $0.favorite = true }
    let results = library.suggestions(in: candidates + [subject, candidates[0]])
    #expect(results.map(\.id) == [2, 3])
    #expect(results.first?.caption == "Studio A 制作")
    #expect(library.suggestions(in: candidates, limit: 1).count == 1)
    #expect(library.suggestions(in: candidates, limit: 0).isEmpty)
    library.edit(subject) { $0.shelf = .dropped }
    #expect(library.suggestions(in: candidates).isEmpty)
}

@Test func broadcastDayBoundariesDoNotInventEpisodes() throws {
    var library = MediaLibrary()
    for number in 1...5 {
        library.edit(Show(id: number, title: "第 \(number) 部")) { $0.shelf = number == 3 ? .paused : .watching }
    }
    library.entries[2]?.record(.init(episode: 3, elapsed: 100, duration: 100, completed: true))
    let zone = try #require(TimeZone(secondsFromGMT: 8 * 3600))
    let now = try #require(ISO8601DateFormatter().date(from: "2026-03-01T16:05:00Z"))
    let rows = library.recentBroadcasts(
        episodes: [
            1: [.init(id: 1, number: 1, date: "2026-02-17"), .init(id: 2, number: 2, date: "2026-03-03")],
            2: [.init(id: 3, number: 2, date: "2026-03-02"), .init(id: 4, number: 3, date: "2026-03-02")],
            3: [.init(id: 5, number: 1, date: "2026-03-02")],
            4: [.init(id: 6, number: 1, date: "2026-02-30")],
            5: [.init(id: 7, number: 1, date: "2026-02-16")],
        ], today: now, zone: zone)
    #expect(rows.map(\.id) == [2, 1])
    #expect(rows.map(\.caption) == ["今日 · 第 2 集", "2月17日 · 第 1 集"])
}

@Test func partialMetadataKeepsInterestsAndBroadcastsUseOriginalOrdinals() throws {
    var library = MediaLibrary()
    library.edit(Show(id: 1, title: "首季", tags: ["历史"], studio: "制作机构")) {
        $0.shelf = .watching
        $0.favorite = true
    }
    library.edit(Show(id: 1, title: "首季")) { $0.intro = 2 }
    #expect(library.entries[1]?.show.tags == ["历史"])
    #expect(library.entries[1]?.show.studio == "制作机构")
    let now = try #require(ISO8601DateFormatter().date(from: "2026-03-02T10:05:00Z"))
    let zone = try #require(TimeZone(secondsFromGMT: 0))
    let rows = library.recentBroadcasts(
        episodes: [
            1: [
                .init(id: 1, number: 4, date: "2026-03-01", ordinal: "3.5"),
                .init(id: 2, number: 5, date: "2026-+3-02"),
            ]
        ], today: now, zone: zone)
    #expect(rows.first?.caption == "3月1日 · 第 3.5 集")
}
