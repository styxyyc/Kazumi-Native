import Foundation
import Testing
@testable import KazumiCore

@Test func manualAssociationKeepsLocalIdentity() throws {
    let personal = Show(id: -71, title: "影片", episodeCount: 2)
    var item = LibraryEntry(show: personal)
    item.groups = ["自选"]
    item.favorite = true
    item.files[1] = SavedFile(name: "private.mov", displayName: "私人文件", bytes: 400, downloaded: false)
    item.links[2] = URL(string: "https://example.com/2")
    item.record(PlaybackMark(episode: 2, elapsed: 42, duration: 200))
    let subject = Show(id: 42, title: "目录标题", summary: "说明", episodeCount: 12)
    try item.rename("   本地剧集   ")
    try item.associate(subject, startingEpisode: 3)
    #expect(item.show.id == personal.id)
    #expect(item.show.title == subject.title)
    #expect(item.show.episodeCount == 2)
    #expect(item.appendNumber == 3)
    #expect(item.nextEpisode == 2)
    #expect(item.match?.originalTitle == "本地剧集")
    #expect(item.match?.subjectID == 42)
    #expect(
        item.localEpisodes(catalog: [Episode(id: 11, number: 3, title: "第三集", synopsis: "简介")]).first?.title
            == "第三集")
    #expect(
        item.localEpisodes(catalog: [Episode(id: 11, number: 3, title: "第三集", synopsis: "简介")]).first?.synopsis
            == "简介")
    #expect(item.localEpisodes().first?.title == "私人文件")
    var library = MediaLibrary()
    library.entries[personal.id] = item
    library.edit(personal) { $0.intro = 45 }
    #expect(library.entries[personal.id]?.show.title == subject.title)
    library.edit(subject) { $0.shelf = .wish }
    let cloud = try MediaLibrary.importBackup(library.export(catalogOnly: true))
    #expect(cloud.entries.keys.sorted() == [subject.id])
    let copy = try MediaLibrary.importBackup(library.export())
    #expect(copy.entries[personal.id]?.match == item.match)
    #expect(copy.entries[personal.id]?.files.isEmpty == true)
    #expect(copy.entries[personal.id]?.links.isEmpty == true)
    try item.associate(Show(id: 44, title: "另一部"), startingEpisode: 1)
    item.clearMatch()
    #expect(item.match == nil)
    #expect(item.show.title == "本地剧集")
    #expect(item.show.summary.isEmpty)
    #expect(item.favorite && item.groups == ["自选"])
    #expect(item.progress[2]?.resume == 42)
    #expect(item.links.count == 1 && item.files.count == 1)
}

@Test func personalEditChecksBoundariesAndSkipsMissingFiles() throws {
    var item = LibraryEntry(show: Show(id: -99, title: "第一季", episodeCount: 4))
    let online = Show(id: 4, title: "节目", episodeCount: 4)
    #expect(throws: MediaError.self) { try item.associate(online, startingEpisode: 0) }
    #expect(throws: MediaError.self) { try item.associate(online, startingEpisode: 5) }
    #expect(throws: MediaError.self) { try item.associate(Show(id: -3, title: "本地"), startingEpisode: 1) }
    #expect(throws: MediaError.self) { try item.rename("\n") }
    var publicity = LibraryEntry(show: online)
    #expect(throws: MediaError.self) { try publicity.rename("错误") }
    #expect(throws: MediaError.self) { try publicity.associate(online, startingEpisode: 1) }
    item.files[2] = SavedFile(name: "2.mov", displayName: "片段 2", bytes: 72, downloaded: false)
    item.files[4] = SavedFile(name: "4.mov", displayName: "片段 4", bytes: 64, downloaded: false)
    #expect(item.nextEpisode == 2)
    item.record(PlaybackMark(episode: 2, completed: true))
    #expect(item.nextEpisode == 4)
    #expect(item.hasContinuation)
    try item.associate(online, startingEpisode: 1)
    try item.rename("新名称")
    item.clearMatch()
    #expect(item.show.title == "新名称")
    item.record(PlaybackMark(episode: 4, completed: true))
    #expect(!item.hasContinuation)
}
@Test func localSearchKeepsFileNamesPrivateAndFiltersTheCatalog() throws {
    let film = Show(id: -234, title: "夏日旅途", original: "Voyage d'été", tags: ["冒险"], episodeCount: 2)
    var library = MediaLibrary()
    library.edit(film) {
        $0.files[1] = SavedFile(name: "a.mov", displayName: "私藏 EP01.mov", bytes: 91, downloaded: false)
        $0.groups = ["周末"]
    }
    library.edit(Show(id: 38, title: "夏日旅途 第二季", score: 9, rank: 1, date: "2024-05-06", format: "TV")) {
        $0.favorite = true
    }
    #expect(library.matching(SearchOptions("夏日旅途")).map(\.id) == [-234, 38])
    #expect(library.matching(SearchOptions("夏日旅途", sort: .rank)).first?.id == 38)
    #expect(library.matching(SearchOptions("voyage ETE")).first?.id == -234)
    #expect(library.matching(SearchOptions("夏日 ep０１")).first?.id == -234)
    #expect(library.matching(SearchOptions("EP01"), includingFiles: false).isEmpty)
    #expect(library.matching(SearchOptions("周末")).first?.id == -234)
    #expect(library.matching(SearchOptions("夏日", tag: "tv", year: 2024)).map(\.id) == [38])
    #expect(library.matching(SearchOptions("", year: 2023)).isEmpty)
}
