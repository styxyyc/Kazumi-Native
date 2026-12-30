import Testing
import Foundation
@testable import KazumiCore

@Test func hlsPackagePath() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let package = "Library/com.apple.UserManagedAssets/abc.movpkg"
    let link = home.appendingPathComponent(package, isDirectory: true)
    #expect(AssetPath.relative(link, home: home) == package)
    #expect(AssetPath.absolute(package, home: home)?.lastPathComponent == "abc.movpkg")
    #expect(AssetPath.absolute("../Library/abc.movpkg", home: home) == nil)
    #expect(AssetPath.absolute("Library/../../abc.movpkg", home: home) == nil)
    #expect(AssetPath.absolute("Documents/other.json", home: home) == nil)
    #expect(
        AssetPath.relative(home.appendingPathExtension("old").appendingPathComponent(package), home: home) == nil)
    let unicode = "Library/com.apple.UserManagedAssets.123/暮色湖畔 · 100% 测试.movpkg"
    let external = URL(filePath: "/test/" + unicode)
    #expect(AssetPath.managed(external, home: home) == nil)
    let local = home.appendingPathComponent(unicode)
    try FileManager.default.createDirectory(
        at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    #expect(AssetPath.managed(external, home: home) == unicode)
    #expect(AssetPath.absolute(unicode, home: home)?.lastPathComponent == local.lastPathComponent)
    #expect(AssetPath.managed(URL(filePath: "/foreign/Library/other/file.movpkg"), home: home) == nil)
}

@Test func catalogAliasesSurviveBriefUpdatesWithoutExpandingAutomaticMatching() throws {
    let brief = Show(id: 42, title: "星桥", original: "Star Bridge")
    var old = MediaLibrary()
    old.edit(brief) { $0.shelf = .watching }
    let data = try MediaLibrary.encoder().encode(old)
    #expect(!String(decoding: data, as: UTF8.self).contains("catalogAliases"))
    var library = try MediaLibrary.decode(data)
    #expect(library.entries[42]?.show.catalogAliases == nil)

    let json = try JSONValue(data: Data("""
        {"id":42,"type":2,"name_cn":"星桥","name":"Star Bridge","meta_tags":["奇幻"],"infobox":[
          {"key":"动画制作","value":[{"v":"青空工作室"}]},
          {"key":"别名","value":[{"v":" 银河之桥 "},{"v":"星桥"},{"v":"STAR BRIDGE"},{"v":" "},
             {"v":"银河之桥"},{"v":"Night Crossing"},{"v":"night crossing"},{"v":3},{"v":"https://example.invalid"}]},
          {"key":"别名","value":"星空之桥"}
        ]}
        """.utf8))
    let detail = try #require(Show(json: json))
    library.edit(detail) { $0.favorite = true }
    library.edit(brief) { $0.record(.init(episode: 2, elapsed: 20)) }
    let reopened = try MediaLibrary.decode(MediaLibrary.encoder().encode(library))
    let entry = try #require(reopened.entries[42])
    #expect(entry.show.catalogAliases == ["银河之桥", "Night Crossing", "星空之桥"])
    #expect(entry.show.matchesLibraryTitle("星桥") && entry.show.matchesLibraryTitle("star bridge"))
    #expect(entry.show.matchesLibraryTitle("银河") && entry.show.matchesLibraryTitle("crossing"))
    #expect(!entry.show.matchesLibraryTitle("青空工作室") && !entry.show.matchesLibraryTitle("奇幻"))
    #expect(entry.shelf == .watching && entry.favorite && entry.progress[2]?.elapsed == 20)
    let hit = RuleHit(title: "银河之桥", source: "1")
    #expect(AutomaticSourceMatch.uniqueHit(for: entry.show, in: [hit]) == nil)
}

@Test func persistenceAndProgress() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("library.json")
    let disk = LibraryDisk(file: url)
    var library = MediaLibrary()
    let show = Show(id: 500, title: "A", episodeCount: 10)
    library.edit(show) { entry in
        entry.shelf = .wish
        entry.favorite = true
        entry.record(.init(episode: 3, elapsed: 120, duration: 300))
        entry.binding = RuleBinding(ruleID: "b", source: "7", title: "B", road: 1)
    }
    #expect(library.continuing.first?.latest?.resume == 120)
    #expect(library.continuing.first?.shelf == .watching)
    try await disk.save(library, revision: 2)
    try await disk.save(MediaLibrary(), revision: 1)
    var loaded = try LibraryDisk.load(url)
    #expect(loaded.continuing.first?.nextEpisode == 3)
    loaded.edit(show) { $0.record(.init(episode: 3, elapsed: 300, duration: 300, completed: true)) }
    #expect(loaded.continuing.first?.nextEpisode == 4)
    loaded.clearHistory()
    #expect(loaded.history.isEmpty)
    #expect(loaded.collected.first?.favorite == true)
}

@Test func continuingRespectsShelfAndKeepsHistoryActions() {
    var library = MediaLibrary()
    let series = Show(id: 1, title: "补集", episodeCount: 2)
    let local = Show(id: -1, title: "本地")
    let date = Date(timeIntervalSince1970: 10)
    library.edit(series) {
        $0.shelf = .dropped
        $0.record(.init(episode: 1, elapsed: 45, updated: date))
        $0.record(.init(episode: 2, completed: true, updated: date.addingTimeInterval(2)))
    }
    library.edit(local) { entry in
        entry.shelf = .paused
        for n in [6, 9] {
            entry.files[n] = SavedFile(name: "\(n).mov", displayName: "\(n)", bytes: 5, downloaded: false)
        }
        entry.record(.init(episode: 6, completed: true, updated: date.addingTimeInterval(1)))
    }
    #expect(library.continuing.isEmpty)
    #expect(library.history.allSatisfy { $0.hasContinuation })
    #expect(library.history.map(\.playbackActionTitle) == ["续看第 1 集", "播放第 9 集"])

    library.edit(series) { $0.shelf = .watching }
    #expect(library.continuing.map(\.id) == [series.id])
    library.edit(local) { $0.shelf = .watching }
    #expect(library.continuing.map(\.id) == [series.id, local.id])
    library.edit(series) { $0.record(.init(episode: 1, completed: true, updated: date.addingTimeInterval(3))) }
    #expect(library.entries[series.id]?.playbackActionTitle == "重看第 1 集")
}

@Test func scheduleUsesLocalShelvesAndPlaybackProgress() throws {
    var library = MediaLibrary()
    let interrupted = Show(id: 7, title: "看到一半", episodeCount: 12)
    let finished = Show(id: 2, title: "看完")
    let paused = Show(id: 3, title: "搁置")
    let favorite = Show(id: 4, title: "仅喜爱")
    let grouped = Show(id: 5, title: "仅片单")
    let history = Show(id: 6, title: "仅历史")
    let between = Show(id: 1, title: "刚看完一集", episodeCount: 12)
    let new = Show(id: 8, title: "尚无进度")
    let complete = Show(id: 9, title: "已看完全部", episodeCount: 1)
    let shows = [
        interrupted, finished, paused, history, between, favorite, grouped, new, complete, Show(id: 10, title: "未收藏"),
    ]
    library.edit(interrupted) {
        $0.shelf = .watching
        $0.record(.init(episode: 7, elapsed: 740, duration: 1440))
    }
    library.edit(finished) { $0.shelf = .finished }
    library.edit(paused) { $0.shelf = .paused }
    library.edit(favorite) { $0.favorite = true }
    library.edit(grouped) { $0.groups = ["周末"] }
    library.edit(history) { $0.record(.init(episode: 4, elapsed: 80)) }
    library.edit(between) {
        $0.shelf = .watching
        $0.record(.init(episode: 6, completed: true))
    }
    library.edit(new) { $0.shelf = .watching }
    library.edit(complete) {
        $0.shelf = .watching
        $0.record(.init(episode: 1, completed: true))
    }

    #expect(ScheduleFilter.all.apply(to: shows, in: library) == shows)
    #expect(ScheduleFilter.collected.apply(to: shows, in: library).map(\.id) == [7, 2, 3, 1, 4, 5, 8, 9])
    let watching = ScheduleFilter.watching.apply(to: shows, in: library)
    #expect(watching == [interrupted, between, new, complete])
    let progress = watching.compactMap { library.entries[$0.id]?.scheduleProgress }
    #expect(progress.map { $0.text } == ["第 7 集 · 12:20", "已看完第 6 集", "暂无观看记录", "已看完第 1 集"])
    #expect(progress.map { $0.resumeEpisode } == [7, 7, nil, nil])
}

@Test func portableBackup() throws {
    var library = MediaLibrary()
    let show = Show(id: 44, title: "B")
    library.edit(show) {
        $0.favorite = true
        $0.files[1] = SavedFile(name: "private.mov", displayName: "private", bytes: 100, downloaded: false)
        $0.links[2] = URL(string: "https://example.org/?token=private")
        $0.binding = RuleBinding(ruleID: "one", source: "private", title: "private", road: 0)
        $0.remember(.link, episode: 2)
    }
    library.search("private")
    let roundTrip = try MediaLibrary.decode(MediaLibrary.encoder().encode(library))
    #expect(roundTrip.entries[44]?.files[1] == library.entries[44]?.files[1])
    let data = try library.export()
    #expect(!String(decoding: data, as: UTF8.self).contains("private"))
    let backup = try MediaLibrary.importBackup(data)
    #expect(backup.entries[44]?.favorite == true)
    #expect(backup.entries[44]?.sourceChoices == nil)
    library.merge(backup)
    #expect(library.entries[44]?.files[1]?.bytes == 100)
    #expect(throws: (any Error).self) { try MediaLibrary.importBackup(Data("{}".utf8)) }
    #expect(MediaTime.string(.nan) == "--:--")
    #expect(MediaTime.string(3602) == "1:00:02")
}

@Test func preferSuccessfulSource() throws {
    var entry = LibraryEntry(show: Show(id: 4, title: "A"))
    entry.binding = RuleBinding(ruleID: "test", source: "id", title: "A", road: 0)
    entry.files[1] = SavedFile(name: "1.mov", displayName: "File", bytes: 5, downloaded: false)
    entry.links[1] = URL(string: "https://example.org/clip")
    #expect(entry.preferredSource(1, fileAvailable: true, providerEnabled: true) == .file)
    entry.remember(.link, episode: 1)
    #expect(entry.preferredSource(1, fileAvailable: true, providerEnabled: true) == .link)
    entry.remember(.provider, episode: 1)
    #expect(entry.preferredSource(1, fileAvailable: true, providerEnabled: true) == .provider)
    #expect(entry.preferredSource(1, fileAvailable: true, providerEnabled: false) == .file)
    #expect(entry.preferredSource(1, fileAvailable: false, providerEnabled: false) == .link)
    #expect(entry.preferredSource(2, fileAvailable: true, providerEnabled: false) == nil)
}
