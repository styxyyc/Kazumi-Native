import Foundation
import Testing
@testable import KazumiCore

private func copy(_ name: String, _ bytes: Int64) -> SavedFile {
    SavedFile(name: name, displayName: name, bytes: bytes, downloaded: false)
}

@Test func storageSelectionPreservesOriginalProgressAndChoices() throws {
    let show = Show(id: 8001, title: "本地剧集")
    let first = copy("A.mp4", 25)
    let second = copy("B.mp4", 100)
    let other = Show(id: 8002, title: "下载")
    let package = SavedFile(
        name: "C.movpkg", displayName: "第三集", bytes: 300, downloaded: true, assetPath: "Library/Test/C.movpkg")
    var library = MediaLibrary()
    library.edit(show) {
        $0.files = [2: second, 1: first]
        $0.progress[1] = PlaybackMark(episode: 1, elapsed: 40, duration: 40, completed: true)
        $0.progress[2] = PlaybackMark(episode: 2, elapsed: 5, duration: 40)
        $0.links[1] = URL(string: "https://example.org/a.mp4")
        $0.remember(.file, episode: 1)
        $0.remember(.link, episode: 2)
        $0.favorite = true
    }
    library.edit(other) { $0.files[3] = package }
    let storage = LocalMedia(library)
    #expect(storage.totalBytes == 425)
    #expect(storage.groups.map(\.id) == [other.id, show.id])
    #expect(storage.groups.last?.copies.map(\.episode) == [1, 2])
    #expect(storage.estimatedBytes(for: storage.watched) == 25)
    #expect(storage.watched.count == 1)
    let plan = try MediaRemoval(current: library, selection: storage.watched)
    #expect(plan.files == [first])
    let updated = try #require(plan.library.entries[show.id])
    #expect(updated.files == [2: second])
    #expect(updated.progress[1]?.completed == true)
    #expect(updated.links[1] != nil && updated.favorite)
    #expect(updated.sourceChoices?[1] == nil)
    #expect(updated.sourceChoices?[2] == .link)
    let complete = try MediaRemoval(current: library, selection: storage.copies)
    #expect(complete.library.entries[other.id] == nil)
    #expect(complete.library.entries[show.id]?.progress[2]?.resume == 5)
    #expect(complete.files.count == 3)
    #expect(library.entries[other.id]?.files.count == 1)
}

@Test func storageRejectsStaleSelectionAndRetainsSharedCopies() throws {
    var library = MediaLibrary()
    let shared = copy("shared.mp4", 180)
    let first = Show(id: 1, title: "A")
    let second = Show(id: 2, title: "B")
    library.edit(first) { $0.files[1] = shared }
    library.edit(second) { $0.files[3] = shared }
    let selected = LocalMedia(library)
    #expect(selected.totalBytes == 180)
    let one: Set<MediaCopy> = [.init(showID: 1, episode: 1, file: shared)]
    #expect(selected.estimatedBytes(for: one) == 0)
    #expect(selected.estimatedBytes(for: selected.copies) == 180)
    let plan = try MediaRemoval(current: library, selection: one)
    #expect(plan.files.isEmpty)
    #expect(plan.library.entries[2]?.files[3] == shared)
    #expect(try MediaRemoval(current: library, selection: selected.copies).files == [shared])
    library.edit(first) { $0.files[1] = copy("new.mp4", 100) }
    #expect(throws: MediaError.self) { try MediaRemoval(current: library, selection: selected.copies) }
    #expect(throws: MediaError.self) { try MediaRemoval(current: library, selection: []) }
    #expect(library.entries[1]?.files[1]?.name == "new.mp4")
    #expect(library.entries[2]?.files[3] == shared)
}

@Test func storageCountsPartialPackageOnlyOnLastReference() throws {
    let legacy = Data(#"{"name":"a.mp4","displayName":"A","bytes":60,"downloaded":true,"added":0}"#.utf8)
    let known = try JSONDecoder().decode(SavedFile.self, from: legacy)
    #expect(!known.sizeIncomplete)
    let shared = SavedFile(
        name: "b.movpkg", displayName: "B", bytes: 40, downloaded: true,
        assetPath: "Library/Test/b.movpkg", sizeIncomplete: true)
    var library = MediaLibrary()
    library.edit(Show(id: 1, title: "甲")) { $0.files = [1: known, 2: shared] }
    library.edit(Show(id: 2, title: "乙")) { $0.files[1] = shared }

    let restored = try MediaLibrary.decode(MediaLibrary.encoder().encode(library))
    let storage = LocalMedia(restored)
    #expect(storage.totalBytes == 100 && storage.sizeIncomplete)
    let first = try #require(storage.groups.first { $0.id == 1 })
    #expect(first.bytes == 100 && first.sizeIncomplete)
    let oneGroup = storage.estimatedSize(for: Set(first.copies))
    #expect(oneGroup.bytes == 60 && !oneGroup.incomplete)
    let all = storage.estimatedSize(for: storage.copies)
    #expect(all.bytes == 100 && all.incomplete)
    #expect(storage.estimatedBytes(for: storage.copies) == all.bytes)
}

@Test func storageCleanupUsesTheLastStorageReference() {
    var library = MediaLibrary()
    let file = copy("clip.mp4", 192)
    let alias = SavedFile(name: file.name, displayName: "第二个标题", bytes: file.bytes, downloaded: false)
    let first = SavedFile(
        name: "123.movpkg", displayName: "缓存一", bytes: 500, downloaded: true, assetPath: "Library/A/123.movpkg")
    let second = SavedFile(
        name: first.name, displayName: "缓存二", bytes: 500, downloaded: true, assetPath: "Library/B/123.movpkg")
    library.edit(Show(id: 5, title: "本地剧集")) { $0.files = [1: alias, 2: first] }
    #expect(library.unreferencedFiles([]).isEmpty)
    #expect(library.unreferencedFiles([file, first, second, second]) == [second])
    library.entries.removeAll()
    #expect(library.unreferencedFiles([alias, file, first, second, second]).count == 3)
}

@Test func storageSizesCannotWrapForInvalidMetadata() {
    var library = MediaLibrary()
    library.edit(Show(id: 1, title: "测试")) {
        $0.files = [1: copy("a", Int64.max), 2: copy("b", 100), 3: copy("c", -100)]
    }
    let inventory = LocalMedia(library)
    #expect(inventory.totalBytes == .max)
    #expect(inventory.groups[0].bytes == .max)
    #expect(inventory.estimatedBytes(for: inventory.copies) == .max)
}
