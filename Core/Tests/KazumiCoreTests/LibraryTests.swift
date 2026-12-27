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
