import Foundation
import Testing
@testable import KazumiCore

private let story = Show(id: 101, title: "星辰")
private let companion = Show(id: 102, title: "日落")
private let personal = Show(id: -100, title: "我的私人文件")
private let provider = RuleBinding(ruleID: "abc", source: "private-link", title: "test", road: 1)

@Test func showProgressMergesOnlyNewerEpisodesAndChecksTheReviewedShow() throws {
    let early = Date(timeIntervalSince1970: 100), late = early.addingTimeInterval(60)
    let show = Show(id: story.id, title: story.title, summary: "本机详情", episodeCount: 8)
    var local = MediaLibrary(), remote = MediaLibrary()
    local.edit(show) {
        $0.record(.init(episode: 1, elapsed: 80, updated: early))
        $0.record(.init(episode: 2, completed: true, updated: late))
        $0.record(.init(episode: 3, elapsed: 20, updated: early))
        $0.binding = provider
        $0.files[1] = SavedFile(name: "private.mov", displayName: "本机", bytes: 5, downloaded: false)
        $0.favorite = true
    }
    local.edit(personal) { $0.favorite = true }
    remote.edit(story) {
        $0.record(.init(episode: 1, elapsed: 9, updated: late))
        $0.record(.init(episode: 2, elapsed: 12, updated: early))
        $0.record(.init(episode: 3, elapsed: 99, updated: early))
        $0.record(.init(episode: 5, elapsed: 42, updated: late))
        $0.shelf = .paused
    }
    remote.edit(companion) { $0.intro = 30 }
    let plan = try ShowProgressComparison(show: show, local: local, remote: remote)
    #expect(plan.changes.map(\.episode) == [1, 2, 3, 5])
    #expect(plan.changes.map(\.direction) == [.receive, .send, .conflict, .receive])
    #expect(plan.receiveCount == 2 && plan.sendCount == 1)

    local.edit(show) { $0.shelf = .wish }
    local.edit(companion) { $0.intro = 60 }
    let device = try plan.localResult(current: local)
    let server = try plan.remoteResult(current: local)
    let a = try #require(device.entries[show.id]), b = try #require(server.entries[show.id])
    #expect(a.progress[1]?.resume == 9 && a.progress[5]?.resume == 42 && b.progress[2]?.completed == true)
    #expect(a.progress[3]?.resume == 20 && b.progress[3]?.resume == 99)
    #expect(a.shelf == .wish && a.favorite && a.binding == provider && a.files[1]?.name == "private.mov")
    #expect(b.shelf == .paused && !b.favorite && b.binding == nil && b.files.isEmpty)
    #expect(device.entries[companion.id]?.intro == 60 && server.entries[companion.id]?.intro == 30)
    #expect(device.entries[personal.id] != nil && server.entries[personal.id] == nil)

    let initial = try ShowProgressComparison(show: show, local: local, remote: MediaLibrary())
    let created = try initial.remoteResult(current: local)
    #expect(created.entries.count == 1 && created.entries[show.id]?.progress == local.entries[show.id]?.progress)
    #expect(created.entries[show.id]?.show == Show(id: story.id, title: story.title, episodeCount: 8))
    #expect(created.entries[show.id]?.shelf == nil && created.entries[show.id]?.binding == nil)
    local.edit(show) { $0.record(.init(episode: 1, elapsed: 90, updated: late)) }
    #expect(throws: MediaError.self) { try plan.localResult(current: local) }
    #expect(throws: MediaError.self) { try plan.remoteResult(current: local) }
    #expect(throws: MediaError.self) { try ShowProgressComparison(show: personal, local: local, remote: remote) }
}

@Test func manualResolutionPreservesDeviceOnlyData() throws {
    var local = MediaLibrary()
    local.groups = ["周末"]
    local.edit(story) {
        $0.shelf = .watching
        $0.groups = ["周末"]
        $0.favorite = true
        $0.binding = provider
        $0.record(.init(episode: 1, elapsed: 12, updated: Date(timeIntervalSince1970: 100)))
        $0.record(.init(episode: 2, elapsed: 5, updated: Date(timeIntervalSince1970: 35)))
    }
    local.edit(personal) {
        $0.shelf = .paused
        $0.record(.init(episode: 1, elapsed: 99))
    }
    local.search("private")
    var server = MediaLibrary()
    server.groups = ["放松"]
    server.edit(story) {
        $0.groups = ["放松"]
        $0.shelf = .finished
        $0.intro = 90
        $0.record(.init(episode: 1, elapsed: 76, updated: Date(timeIntervalSince1970: 50)))
        $0.record(.init(episode: 2, elapsed: 88, updated: Date(timeIntervalSince1970: 123)))
    }
    server.edit(companion) { $0.favorite = true }
    server.edit(personal) { $0.record(.init(episode: 2, elapsed: 77)) }
    let check = try LibraryComparison(local: local, incoming: server, catalogOnly: true)
    #expect(check.conflicts.count == 1)
    #expect(check.incomingOnly == 1)
    #expect(check.localOnly == 0)
    #expect(check.remoteProgress == 1)
    #expect(check.localProgress == 1)
    #expect(check.recentProgress.map(\.kept.episode) == [2, 1])
    #expect(check.recentProgress.map(\.keepsRemote) == [true, false])
    #expect(check.recentProgress.map(\.previous?.elapsed) == [5, 76])
    let a = try check.resolving(current: local, preferRemote: [])
    #expect(a.entries[story.id]?.shelf == .watching)
    #expect(a.entries[story.id]?.favorite == true)
    #expect(a.entries[story.id]?.intro == 0)
    let b = try check.resolving(current: local, preferRemote: [101])
    #expect(b.entries[story.id]?.shelf == .finished)
    #expect(b.entries[story.id]?.intro == 90)
    for result in [a, b] {
        #expect(result.entries[personal.id]?.shelf == .paused)
        #expect(result.entries[companion.id]?.favorite == true)
        #expect(result.entries[story.id]?.progress[1]?.elapsed == 12)
        #expect(result.entries[story.id]?.progress[2]?.elapsed == 88)
        for change in check.recentProgress {
            #expect(change.showID == story.id && change.title == story.title)
            #expect(change.kept == result.entries[story.id]?.progress[change.kept.episode])
        }
        #expect(result.entries[story.id]?.groups == ["周末", "放松"])
        #expect(result.entries[story.id]?.binding == provider)
        #expect(result.searches == ["private"])
        let text = try String(decoding: result.export(catalogOnly: true), as: UTF8.self)
        #expect(!text.contains("private"))
        #expect(!text.contains(personal.title))
    }
    local.edit(story) { $0.shelf = .paused }
    #expect(throws: MediaError.self) { try check.resolving(current: local, preferRemote: []) }
}

@Test func recentProgressOnlyPreviewsChangedPositions() throws {
    let time = Date(timeIntervalSince1970: 100)
    var local = MediaLibrary(), server = MediaLibrary()
    local.edit(story) {
        for episode in 1...6 {
            $0.record(.init(episode: episode, elapsed: 20.1, updated: time.addingTimeInterval(Double(episode))))
        }
    }
    server.edit(story) {
        $0.record(.init(episode: 6, elapsed: 42, updated: time.addingTimeInterval(6)))
        $0.record(.init(episode: 5, elapsed: 20.8, updated: time.addingTimeInterval(7)))
        $0.record(.init(episode: 4, elapsed: 20.1, completed: true, updated: time.addingTimeInterval(8)))
    }
    let check = try LibraryComparison(local: local, incoming: server)
    #expect(check.localProgress == 3 && check.remoteProgress == 2)
    #expect(check.recentProgress.map(\.kept.episode) == [4, 3, 2])
    #expect(check.recentProgress.first?.kept.completed == true)
    #expect(check.recentProgress.last?.previous == nil)
}

@Test func invalidIncomingChangesCannotPoisonMerge() throws {
    var backup = MediaLibrary()
    backup.groups = ["片单", "片单", " 片单 "]
    backup.edit(story) { $0.groups = ["自动加入", "自动加入"] }
    let normalized = try MediaLibrary.importBackup(backup.export())
    #expect(normalized.groups == ["片单", "自动加入"])
    #expect(normalized.entries[story.id]?.groups == ["自动加入"])
    backup.edit(story) { $0.record(.init(episode: 1, elapsed: 15, updated: Date.distantFuture)) }
    #expect(throws: MediaError.self) { try MediaLibrary.importBackup(backup.export()) }
}

private func example(_ path: String = "https://dav.example.org/path/a") throws -> WebDAVLogin {
    try WebDAVLogin(directory: path, username: "user", password: "test-only-pass")
}

@Test func authenticatedWebDAVConditionalUpdates() async throws {
    for wrong in [
        "http://dav.test", "https://user:pass@dav.example.org", "https://dav.example.org/?token=abc", "file:///etc",
        "https://dav.example.org/test.json",
    ] {
        #expect(throws: MediaError.self) { try example(wrong) }
    }
    let server = WebDAVStore(login: try example()) { request in
        #expect(request.url?.absoluteString == "https://dav.example.org/path/a/Kazumi-Library-v1.json")
        #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Basic ") == true)
        #expect(request.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        if request.httpMethod == "PUT" {
            #expect(request.value(forHTTPHeaderField: "If-Match") == "\"123-tag\"")
            #expect(request.value(forHTTPHeaderField: "If-None-Match") == nil)
            let content = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(!content.contains("private"))
            #expect(!content.contains("test-only-pass"))
            #expect(!content.contains(personal.title))
            return .init(code: 412, data: Data(), tag: nil)
        }
        return .init(code: 200, data: try MediaLibrary().export(), tag: "\"123-tag\"")
    }
    let previous = try await server.read()
    #expect(previous.exists && previous.canWrite)
    var library = MediaLibrary()
    library.edit(personal) { $0.favorite = true }
    library.edit(story) {
        $0.binding = provider; $0.favorite = true
    }
    do {
        try await server.write(library, replacing: previous)
        Issue.record("412 应阻止覆盖")
    } catch { #expect(error.localizedDescription.contains("另一台设备")) }
}

@Test func webDAVReadsOfficialHistoryOnlyInTheSelectedFolder() async throws {
    let folder = "https://dav.example.org/users/space%20A/season%231"
    let login = try example(folder)
    #expect(login.endpoint.absoluteString == folder + "/Kazumi-Library-v1.json")
    let data = Data("""
        {"schemaVersion":1,"histories":[
          {"bangumiItem":{"id":42,"type":2,"nameCn":"星海"},"entryKind":"online","adapterName":"甲",
           "lastWatchEpisode":13,"lastWatchTime":1700000000000,"lastWatchEpisodeName":"第 2 集",
           "progresses":{"13":{"episode":13,"progressMs":17250}}}
        ]}
        """.utf8)
    for code in [200, 404] {
        try await confirmation("每次操作只读一次固定路径") { received in
            let store = WebDAVStore(login: login) { request in
                received()
                #expect(request.httpMethod == "GET" && request.httpBody == nil)
                #expect(request.url?.absoluteString == folder + "/kazumiSync/history/snapshot.json")
                #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Basic ") == true)
                return .init(code: code, data: data, tag: nil)
            }
            if code == 200 {
                let snapshot = try await store.readOfficialHistory()
                let entry = try #require(snapshot.entries.first)
                #expect(entry.sourcePosition == 13 && entry.elapsed == 17.25)
            } else {
                await #expect(throws: MediaError.message("当前 WebDAV 目录中未找到官方 Kazumi 历史快照。")) {
                    try await store.readOfficialHistory()
                }
            }
        }
    }
}

@Test func webDAVCannotBlindlyReplace() async throws {
    let first = WebDAVStore(login: try example()) { request in
        if request.httpMethod == "PUT" {
            #expect(request.value(forHTTPHeaderField: "If-None-Match") == "*")
            return .init(code: 201, data: Data(), tag: nil)
        }
        return .init(code: 404, data: Data(), tag: nil)
    }
    let empty = try await first.read()
    #expect(!empty.exists && empty.canWrite)
    try await first.write(MediaLibrary(), replacing: empty)
    let other = WebDAVStore(login: try example("https://other.example.org/path")) { _ in
        Issue.record("不应访问另一个服务器")
        throw MediaError.unexpectedData
    }
    await #expect(throws: MediaError.self) { try await other.write(MediaLibrary(), replacing: empty) }
    for tag in ["", "W/\"33\"", "*", "\"33\"\r\n"] {
        let server = WebDAVStore(login: try example()) { req in
            #expect(req.httpMethod == "GET")
            return .init(code: 200, data: try MediaLibrary().export(), tag: tag)
        }
        let result = try await server.read()
        #expect(result.exists && !result.canWrite)
        await #expect(throws: MediaError.self) { try await server.write(MediaLibrary(), replacing: result) }
    }
}
