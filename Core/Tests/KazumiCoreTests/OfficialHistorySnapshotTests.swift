import Foundation
import Testing
@testable import KazumiCore

@Test func officialHistoryAppliesOnlyTheConfirmedEpisode() throws {
    let data = Data("""
        {"schemaVersion":1,"histories":[
          {"bangumiItem":{"id":42,"type":2,"name":"原名"},"adapterName":"甲",
           "lastWatchEpisode":1,"lastWatchTime":1600000000000,
           "progresses":{"1":{"episode":1,"progressMs":8001,"updatedAtMs":0}}},
          {"bangumiItem":{"id":42,"type":2,"nameCn":"星海","name":"原名","images":{"large":"ignored"}},
           "entryKind":"online","adapterName":"乙","lastWatchEpisode":13,"lastWatchEpisodeName":"下篇 02",
           "lastWatchTime":1500000000000,"lastSrc":"ignored","episodePageUrl":"ignored",
           "progresses":{"2":{"episode":2,"progressMs":90000},
                         "13":{"episode":13,"progressMs":12345,"updatedAtMs":1700000000250}}},
          {"bangumiItem":{"id":42,"type":2,"name":"原名"},"entryKind":"offline",
           "lastWatchEpisode":1,"lastWatchTime":1600000000000,"progresses":{"1":{"episode":1,"progressMs":1}}},
          {"bangumiItem":{"id":42,"type":2,"name":"原名"},"entryKind":"online",
           "lastWatchEpisode":13,"lastWatchTime":1600000000000,"progresses":{"13":{"episode":2,"progressMs":1}}},
          {"bangumiItem":{"id":42,"type":2,"name":"原名"},"entryKind":"online",
           "lastWatchEpisode":1,"lastWatchTime":1600000000000,"progresses":{"1":{"episode":1,"progressMs":0}}}
        ]}
        """.utf8)
    let snapshot = try OfficialHistorySnapshot(data: data)
    #expect(snapshot.entries.map(\.sourceName) == ["乙", "甲"])
    #expect(snapshot.skippedCount == 3)
    let source = try #require(snapshot.entries.first)
    let earlier = try #require(snapshot.entries.last)
    #expect(source.id != earlier.id && earlier.show.title == "原名")
    #expect(earlier.updated == Date(timeIntervalSince1970: 1_600_000_000))
    #expect(source.sourcePosition == 13 && source.sourceTitle == "下篇 02")
    let mark = PlaybackMark(episode: 2, elapsed: 12.345, updated: Date(timeIntervalSince1970: 1_700_000_000.25))
    let added = try source.applying(to: MediaLibrary(), episode: 2)
    let created = try #require(added.entries[42])
    #expect(created.show == Show(id: 42, title: "星海", original: "原名"))
    #expect(created.progress == [2: mark] && created.updated == .distantPast)
    #expect(created.binding == nil && created.links.isEmpty && created.shelf == nil)

    var local = MediaLibrary()
    local.edit(Show(id: 42, title: "本机片名", episodeCount: 12)) {
        $0.shelf = .wish
        $0.favorite = true
        $0.groups = ["周末"]
        $0.binding = RuleBinding(ruleID: "local", source: "A", title: "本机", road: 1)
        $0.progress[1] = PlaybackMark(episode: 1, completed: true)
        $0.progress[2] = PlaybackMark(episode: 2, elapsed: 30, updated: earlier.updated)
    }
    local.edit(Show(id: 43, title: "另一部作品")) { $0.favorite = true }
    let result = try source.applying(to: local, episode: 2)
    var expected = local
    expected.entries[42]?.progress[2] = mark
    let encoder = MediaLibrary.encoder()
    let saved = try encoder.encode(result)
    #expect(try encoder.encode(expected) == saved)
    #expect(throws: MediaError.self) { try source.applying(to: local, episode: 0) }
    #expect(throws: MediaError.self) { try source.applying(to: local, episode: 13) }
    for protected in [
        PlaybackMark(episode: 2, completed: true, updated: earlier.updated),
        PlaybackMark(episode: 2, elapsed: 5, updated: mark.updated),
        PlaybackMark(episode: 2, elapsed: 6, updated: mark.updated.addingTimeInterval(1)),
    ] {
        local.entries[42]?.progress[2] = protected
        #expect(throws: MediaError.self) { try source.applying(to: local, episode: 2) }
    }
    #expect(throws: MediaError.self) { try OfficialHistorySnapshot(data: Data("{}".utf8)) }
    #expect(throws: MediaError.self) {
        try OfficialHistorySnapshot(data: Data(#"{"schemaVersion":2,"histories":[]}"#.utf8))
    }
}
