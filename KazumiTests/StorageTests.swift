import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

@MainActor final class StorageTests: XCTestCase {
    private let fm = FileManager.default
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString, isDirectory: true)
    private var path: URL { folder.appendingPathComponent("library.json") }
    private let show = Show(id: -5552, title: "副本管理", episodeCount: 2)

    func testDefaultPlaybackSwitchesRespectFalseAndLaunchOverrides() throws {
        let key = UUID().uuidString
        let defaults = UserDefaults.standard
        defer { defaults.removeObject(forKey: key) }
        XCTAssertTrue(defaults.playbackEnabled(key))
        defaults.set("NO", forKey: key)
        XCTAssertFalse(defaults.playbackEnabled(key))
        defaults.set(true, forKey: key)
        XCTAssertTrue(defaults.playbackEnabled(key))
        defaults.set(false, forKey: key)
        XCTAssertFalse(defaults.playbackEnabled(key))
    }

    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    func testPlaybackPreferencesUseAnIsolatedSuite() {
        let key = UUID().uuidString
        let settings = UserDefaults.kazumi
        defer { settings.removeObject(forKey: key) }
        XCTAssertTrue(LocalFiles.hostsUnitTests)
        XCTAssertFalse(settings === UserDefaults.standard)
        settings.set(false, forKey: key)
        XCTAssertNil(UserDefaults.standard.object(forKey: key))
        XCTAssertFalse(settings.playbackEnabled(key))
        XCTAssertTrue(UserDefaults.standard.playbackEnabled(key))
    }
    #endif

    private func prepare() async throws -> (AppModel, [MediaCopy]) {
        let app = AppModel(store: path)
        let source = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        try await app.importFiles([source, source], to: show, from: 1)
        let items = try XCTUnwrap(LocalMedia(app.library).groups.first?.copies)
        XCTAssertEqual(items.count, 2)
        return (app, items)
    }

    private func clean(_ copies: [MediaCopy]) {
        for copy in copies {
            if let url = LocalFiles.location(copy.file) { try? fm.removeItem(at: url) }
        }
        try? fm.removeItem(at: folder)
    }

    func testLocalCopiesIgnorePreferredLinksAndKeepEpisodeGaps() async throws {
        let (app, items) = try await prepare()
        defer { clean(items) }
        var entry = try XCTUnwrap(app.library.entries[show.id])
        let link = try XCTUnwrap(URL(string: "https://video.example.invalid/episode.mp4"))
        entry.links = [2: link, 3: link]
        entry.remember(.link, episode: 2)
        let request = PlayRequest(show)
        let mixed = try XCTUnwrap(Playlist.local(entry, request: request, selected: .file))
        XCTAssertEqual(mixed.tracks.first(where: { $0.number == 2 })?.url, link)
        let copies = try XCTUnwrap(Playlist.localCopies(entry, request: request))
        XCTAssertEqual(copies.tracks.map(\.number), [1, 2])
        XCTAssertTrue(copies.tracks.allSatisfy { $0.url.isFileURL })
        XCTAssertNil(Playlist.localCopies(entry, request: PlayRequest(show, number: 3)))

        entry.files[4] = entry.files[2]
        entry.files[2] = SavedFile(name: UUID().uuidString, displayName: "已移除", bytes: 0, downloaded: false)
        XCTAssertNil(Playlist.localCopies(entry, request: PlayRequest(show, number: 2)))
        let gap = try XCTUnwrap(Playlist.localCopies(entry, request: PlayRequest(show, number: 4)))
        XCTAssertEqual(gap.tracks.map(\.number), [1, 4])
        XCTAssertEqual(gap.initial, 1)
    }

    func testWriteFailureDoesNotRemoveAnyCopy() async throws {
        let (app, items) = try await prepare()
        defer { clean(items) }
        try fm.moveItem(at: path, to: folder.appendingPathComponent("saved.json"))
        try fm.createDirectory(at: path, withIntermediateDirectories: false)
        do {
            try await app.removeCopies(Set(items))
            XCTFail("不能保存时应中止")
        } catch {}
        XCTAssertEqual(app.library.entries[show.id]?.files.count, 2)
        for item in items { XCTAssertNotNil(LocalFiles.location(item.file)) }
    }

    func testMovieRecordsCannotReferToDirectories() throws {
        let root = try LocalFiles.mediaDirectory()
        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        for name in [".", folder.lastPathComponent] {
            let movie = SavedFile(name: name, displayName: "影片", bytes: 0, downloaded: false)
            XCTAssertNil(LocalFiles.location(movie))
        }
    }

    func testDeletingOnlyCompletedItemsKeepsTheOtherPlayableAndRestoresAfterRelaunch() async throws {
        let (app, items) = try await prepare()
        defer { clean(items) }
        app.edit(show) {
            $0.record(PlaybackMark(episode: 1, elapsed: 40, duration: 40, completed: true))
            $0.record(PlaybackMark(episode: 2, elapsed: 12, duration: 40))
        }
        try await app.removeCopies(LocalMedia(app.library).watched)
        XCTAssertNil(LocalFiles.location(items[0].file))
        XCTAssertNotNil(LocalFiles.location(items[1].file))
        let stored = try XCTUnwrap(LibraryDisk.load(path).entries[show.id])
        XCTAssertEqual(stored.files, [2: items[1].file])
        XCTAssertTrue(stored.progress[1]?.completed == true)
        XCTAssertEqual(stored.progress[2]?.resume, 12)
        XCTAssertNotNil(Playlist.local(stored, request: PlayRequest(show, number: 2)))
        let reopened = AppModel(store: path)
        XCTAssertEqual(reopened.library.entries[show.id]?.files, stored.files)
        XCTAssertNotNil(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
    }

    func testFailedFileRemovalCanBeRetriedAndDoesNotReturnSuccessfulItems() async throws {
        let (app, items) = try await prepare()
        defer { clean(items) }
        let blocked = items[1].file.name
        do {
            try await app.removeCopies(Set(items)) { url in
                if url.lastPathComponent == blocked { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.removeItem(at: url)
            }
            XCTFail("模拟文件系统拒绝应报告失败")
        } catch let error as MediaError {
            XCTAssertTrue(error.localizedDescription.contains("1 个视频"))
        }
        XCTAssertNil(LocalFiles.location(items[0].file))
        XCTAssertNotNil(LocalFiles.location(items[1].file))
        XCTAssertEqual(app.library.entries[show.id]?.files, [2: items[1].file])
        XCTAssertEqual(app.library.entries[show.id]?.sourceChoices?[2], .file)
        try await app.removeCopies([items[1]])
        XCTAssertNil(LocalFiles.location(items[1].file))
        XCTAssertNil(try LibraryDisk.load(path).entries[show.id])
    }

    func testCannotRemoveActivelyPlayingItemsOrReplacedFiles() async throws {
        let (app, items) = try await prepare()
        defer { clean(items) }
        let entry = try XCTUnwrap(app.library.entries[show.id])
        app.playback = try XCTUnwrap(Playlist.local(entry, request: PlayRequest(show)))
        do { try await app.removeCopies(Set(items)); XCTFail() } catch is MediaError {}
        do {
            try await app.attachFiles([1: items[1].file], to: show, replacing: [1: items[0].file])
            XCTFail("不应替换正在播放的副本")
        } catch is MediaError {}
        XCTAssertEqual(try LibraryDisk.load(path).entries[show.id]?.files, entry.files)
        XCTAssertNotNil(LocalFiles.location(items[0].file))
        app.playback = nil
        let source = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        try await app.importFiles([source], to: show, from: 1, replacing: [1: items[0].file])
        let newer = try XCTUnwrap(app.library.entries[show.id]?.files[1])
        defer { if let url = LocalFiles.location(newer) { try? fm.removeItem(at: url) } }
        do { try await app.removeCopies(Set(items)); XCTFail() } catch is MediaError {}
        XCTAssertNotNil(LocalFiles.location(newer))
        XCTAssertNotNil(LocalFiles.location(items[1].file))
    }

    func testReplacingOneEpisodeDoesNotEraseAFileSharedByAnotherShow() async throws {
        let (app, items) = try await prepare()
        defer { clean(items) }
        let other = Show(id: -5553, title: "另一部作品")
        let shared = items[0].file
        let alias = SavedFile(name: shared.name, displayName: "总集篇", bytes: shared.bytes, downloaded: false)
        try await app.attachFiles([3: alias], to: other)
        try await app.attachFiles([1: items[1].file], to: show, replacing: [1: shared])
        let saved = try LibraryDisk.load(path)
        let otherEntry = try XCTUnwrap(saved.entries[other.id])
        XCTAssertEqual(otherEntry.files[3], alias)
        XCTAssertNotNil(Playlist.local(otherEntry, request: PlayRequest(other, number: 3)))
        XCTAssertNotNil(LocalFiles.location(shared))
        try await app.removeCopies([MediaCopy(showID: other.id, episode: 3, file: alias)])
        XCTAssertNil(LocalFiles.location(shared))
        XCTAssertNotNil(LocalFiles.location(items[1].file))
    }
}
