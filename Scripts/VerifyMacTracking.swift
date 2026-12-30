// Two instances of the real app model on separate files, sharing a simulated
// account. No Keychain calls, real profiles, public API requests or windows.
import Foundation
import KazumiCore
@testable import Kazumi

private actor TrackingFixture: BangumiTracking {
    private let viewer: BangumiProfile
    private var items: [Int: BangumiRating] = [21: .init(shelf: .watching, score: 8, isPrivate: false)]
    private var watched: [Int: Set<Int>] = [:]
    private var offline = false
    private var omit = false
    private var slow = false
    private var slowWrite = false
    private var refuse = false
    private(set) var mutations = 0
    private(set) var reading = false
    private(set) var writing = false

    init(_ profile: BangumiProfile) { viewer = profile }

    func disconnected(_ value: Bool) { offline = value }
    func revoked(_ value: Bool) { refuse = value }
    func omitPage(_ value: Bool) { omit = value }
    func delay(_ value: Bool) { slow = value }
    func delayWrite(_ value: Bool) { slowWrite = value }
    func swapWithoutChangingStamp(_ id: Int, to new: Int) { watched[id] = [new] }
    func remove(_ id: Int) { items[id] = nil }

    func profile() async throws -> BangumiProfile {
        if offline { throw URLError(.notConnectedToInternet) }
        if refuse { throw MediaError.status(401) }
        return viewer
    }

    func trackedSubjects(_ profile: BangumiProfile) async throws -> [TrackedSubject] {
        if slow {
            reading = true
            try? await Task.sleep(for: .milliseconds(150))
            reading = false
        }
        if omit { return [] }
        return items.map { id, rating in
            TrackedSubject(
                id: id, show: Show(id: id, title: "模拟条目 \(id)", episodeCount: 3),
                rating: rating, watchedCount: watched[id]?.count ?? 0, updatedAt: String(mutations))
        }
    }

    func rating(_ id: Int, profile: BangumiProfile) async throws -> BangumiRating? { items[id] }

    func update(
        _ id: Int, profile: BangumiProfile, from previous: BangumiRating?, to next: BangumiRating
    ) async throws {
        guard id > 0, profile.id == viewer.id, items[id] == previous else { throw Failure("提交了过期状态") }
        if slowWrite {
            writing = true
            try await Task.sleep(for: .milliseconds(180))
            writing = false
        }
        items[id] = next
        mutations += 1
    }

    func trackedEpisodes(_ id: Int) async throws -> [TrackedEpisode] {
        (1...3).map { i in
            let done = watched[id]?.contains(800 + i) == true
            return TrackedEpisode(
                id: 800 + i, sort: Double(12 + i), state: done ? 2 : 0, updatedAt: done ? 1234 + i : 0)
        }
    }

    func updateEpisodes(
        _ id: Int, profile: BangumiProfile, from previous: [TrackedEpisode], watched done: Bool
    ) async throws {
        let valid = try await trackedEpisodes(id)
        guard profile.id == viewer.id, items[id] != nil, Set(previous).isSubset(of: Set(valid)) else {
            throw Failure("提交了不匹配的章节")
        }
        for ep in previous {
            if done { watched[id, default: []].insert(ep.id) } else { watched[id]?.remove(ep.id) }
        }
        mutations += 1
    }
}

extension VerifyMacPlayback {
    static func verifyTracking() async throws {
        let decoder = JSONDecoder()
        let profile = try decoder.decode(
            BangumiProfile.self, from: Data(#"{"id":10,"username":"local","nickname":"甲"}"#.utf8))
        let other = try decoder.decode(
            BangumiProfile.self, from: Data(#"{"id":20,"username":"other","nickname":"乙"}"#.utf8))
        let server = TrackingFixture(profile)
        let folder = LocalFiles.root.appending(path: "tracking", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = folder.appending(path: "one.json")
        var a = isolatedApp(first)
        let b = isolatedApp(folder.appending(path: "two.json"))
        let show = Show(id: 21, title: "模拟条目 21", episodeCount: 3)
        let old = Show(id: 33, title: "本机条目")
        let personal = Show.personal(title: "不应外传")
        let episode = Episode(id: 802, number: 2)
        let second = Show(id: 55, title: "新追番")

        func sync(_ app: AppModel) async throws {
            guard let task = app.tracking.request() else { throw Failure("未创建同步任务") }
            await task.value
            if let issue = app.tracking.issue { throw Failure("同步失败 \(issue)") }
        }
        func mark(_ app: AppModel, _ done: Bool) {
            app.edit(show, episode: episode) {
                if done { $0.record(.init(episode: 2, completed: true)) } else { $0.progress[2] = nil }
            }
        }

        a.edit(old) {
            $0.shelf = .watching; $0.record(.init(episode: 3, completed: true))
        }
        a.edit(show) {
            $0.favorite = true
            $0.groups = ["仅本机"]
            $0.record(.init(episode: 1, elapsed: 123, duration: 1400))
        }
        for app in [a, b] {
            app.tracking.attach(server, profile: profile, to: app)
            try check(!app.tracking.enabled, "未选择就开启了同步")
            app.tracking.enable(episodes: true)
            try await sync(app)
            try check(app.library.entries[21]?.shelf == .watching, "首次拉取失败")
        }
        a.setShelf(personal, .watching)
        a.edit(personal) { $0.record(.init(episode: 3, completed: true)) }
        try await sync(a)
        try check(await server.mutations == 0 && b.library.entries[33] == nil, "首次同步捎带了本地库")
        a.tracking.includeExisting([old.id, personal.id], withEpisodes: true)
        try await sync(a)
        try await sync(b)
        try check(b.library.entries[33]?.progress[3]?.completed == true, "已选追番未带上普通集")
        try check(try await server.rating(33, profile: profile)?.isPrivate == true, "新建的收藏公开了")
        a.setShelf(show, .paused)
        try await sync(a)
        try await sync(b)
        try check(b.library.entries[21]?.shelf == .paused, "另一端未收到搁置")
        try check(
            try await server.rating(21, profile: profile) == .init(shelf: .paused, score: 8, isPrivate: false),
            "修改状态覆盖了原评分或可见范围")
        b.setShelf(show, .watching)
        mark(b, true)
        try await sync(b)
        try await sync(a)
        try check(
            a.library.entries[21]?.progress[2]?.completed == true && a.library.entries[21]?.shelf == .watching,
            "另一端已看标记未传回")
        try check(
            a.library.entries[21]?.progress[1]?.elapsed == 123 && b.library.entries[21]?.progress[1] == nil,
            "本机观看秒数丢失或外传")
        mark(b, false)
        try await sync(b)
        try await sync(a)
        try check(a.library.entries[21]?.progress[2] == nil, "标为未看未同步")
        a.edit(show) { $0.record(.init(episode: 2, elapsed: 40, duration: 40, completed: true)) }
        try await sync(a)
        try await sync(b)
        try check(b.library.entries[21]?.progress[2]?.completed == true, "播放完成未上传")
        let unchanged = await server.mutations
        try await sync(a)
        try await sync(b)
        try check(await server.mutations == unchanged, "发生重复回写")
        await server.swapWithoutChangingStamp(21, to: 803)
        await b.tracking.refreshNow()?.value
        try check(
            b.library.entries[21]?.progress[3]?.completed == true && b.library.entries[21]?.progress[2] == nil,
            "手动刷新忽略了总数和时间相同的章节变更")
        await server.delayWrite(true)
        a.setShelf(show, .paused)
        let inFlight = a.tracking.request()
        for _ in 0..<100 {
            if await server.writing { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        try check(await server.writing, "未进入慢提交")
        a.setShelf(show, .watching)
        await server.delayWrite(false)
        await inFlight?.value
        try check(
            try await server.rating(21, profile: profile)?.shelf == .watching
                && a.tracking.journal.pendingCount == 0 && a.tracking.journal.conflicts.isEmpty,
            "慢提交覆盖了后来的本机修改")
        try await sync(b)
        a.setShelf(show, .finished)
        b.setShelf(show, .dropped)
        try await sync(a)
        try await sync(b)
        guard let conflict = b.tracking.journal.conflicts[21] else { throw Failure("未发现双端冲突") }
        try check(conflict.remote == .finished && conflict.local == .dropped, "冲突内容错误")
        b.tracking.resolve(21, conflict: conflict, useLocal: true)
        try await sync(b)
        try await sync(a)
        try check(a.library.entries[21]?.shelf == .dropped, "保留本机没有正确送达")

        let beforeRestore = await server.mutations
        b.setShelf(show, nil)
        b.setShelf(old, nil)
        try await sync(b)
        b.tracking.restoreHidden([], accountID: profile.id)
        b.tracking.restoreHidden([show.id], accountID: other.id)
        try check(
            b.tracking.journal.suppressed == [show.id, old.id] && b.tracking.displayTitle(for: old.id) == old.title,
            "空选择或其他账号改变了本机隐藏，或未优先显示本机片名")
        b.tracking.restoreHidden([old.id], accountID: profile.id)
        try await sync(b)
        try check(
            b.tracking.journal.suppressed == [show.id] && b.library.entries[old.id]?.shelf == .watching
                && b.library.entries[old.id]?.progress[3]?.completed == true,
            "未按选择恢复追番和保留已看进度")
        try check(await server.mutations == beforeRestore, "本机取消或按作品恢复误写线上")
        try check(b.library.entries[21]?.shelf == nil, "本机取消后被重新加回")
        try check(try await server.rating(21, profile: profile)?.shelf == .dropped, "本机取消误改了线上状态")
        b.tracking.restoreHidden()
        try await sync(b)
        try check(b.library.entries[21]?.shelf == .dropped, "无法恢复本机隐藏")
        await server.omitPage(true)
        await a.tracking.request()?.value
        try check(a.tracking.issue != nil && a.library.entries[21]?.shelf == .dropped, "漏页导致误删")
        await server.omitPage(false)
        mark(b, true)
        await server.remove(21)
        try await sync(b)
        guard let removal = b.tracking.journal.conflicts[21] else { throw Failure("线上删除吞掉了待传分集") }
        try check(b.tracking.journal.changes[21]?[2]?.watched == true, "待提交分集被清除")
        b.tracking.resolve(21, conflict: removal, useLocal: false)
        try await sync(b)
        try check(
            b.library.entries[21]?.shelf == nil && b.library.entries[21]?.progress[2]?.completed == true,
            "采用线上时未保留本机历史")
        try await sync(a)
        try check(
            a.library.entries[21]?.shelf == nil && a.library.entries[21]?.favorite == true
                && a.library.entries[21]?.groups == ["仅本机"] && a.library.entries[21]?.progress[1]?.elapsed == 123,
            "线上移除时丢失本机资料")
        a.setShelf(second, .wish)
        await server.disconnected(true)
        await a.tracking.request()?.value
        try check(a.tracking.issue != nil && a.tracking.journal.pending[55] == .wish, "离线时丢失改动")
        try await a.flushLibrary()
        a = isolatedApp(first)
        a.tracking.attach(server, profile: profile, to: a)
        await server.disconnected(false)
        try await sync(a)
        try await sync(b)
        try check(b.library.entries[55]?.shelf == .wish && a.tracking.journal.pending.isEmpty, "重开应用未补交")
        a.edit(second) { $0.record(.init(episode: 1, elapsed: 15, duration: 200)) }
        try await sync(a)
        try await sync(b)
        try check(
            b.library.entries[55]?.shelf == .watching && b.library.entries[55]?.progress.isEmpty == true,
            "从想看转为在看时泄露具体进度")
        await server.revoked(true)
        a.setShelf(second, .paused)
        await a.tracking.request()?.value
        try check(a.tracking.issue != nil && a.tracking.journal.pending[55] == .paused, "授权过期后清除修改")
        await server.revoked(false)
        await server.delay(true)
        guard let job = a.tracking.request() else { throw Failure("未开始断开验证") }
        for _ in 0..<50 {
            if await server.reading { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        try check(await server.reading, "没有进入延迟读取")
        let before = await server.mutations
        a.tracking.attach(nil, profile: nil, to: a)
        await job.value
        try check(await server.mutations == before && !a.tracking.enabled, "断开后的结果仍然生效")
        a.tracking.attach(server, profile: other, to: a)
        try check(!a.tracking.enabled && a.tracking.journal.pending.isEmpty, "不同账号共用了待传记录")
        a.tracking.enable(episodes: true)
        await a.tracking.request()?.value
        try check(await server.mutations == before && a.tracking.issue != nil, "变更账号后写入了线上")
        a.tracking.attach(nil, profile: nil, to: a)
        b.tracking.pause()
        try await a.flushLibrary()
        try await b.flushLibrary()
        print("双端模拟通过。五种追番、同集双向标记、旧库选择、冲突、取消与恢复、服务器删除、断网重开、授权失效和换号隔离。")
    }
}
