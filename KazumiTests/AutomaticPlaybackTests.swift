#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import AVFoundation
import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

private actor PlaybackProbe: RuleTransport {
    private(set) var requests: [String] = []
    private(set) var cancelled: [String] = []

    func load(_ request: URLRequest, for rule: SourceRule) async throws -> Data {
        let url = try XCTUnwrap(request.url)
        guard url.host() == PlaybackFixture.host else { throw MediaError.badAddress }
        requests.append(rule.id + url.path)
        if rule.id == "慢" {
            do { try await Task.sleep(for: .seconds(30)) } catch {
                cancelled.append(rule.id)
                throw error
            }
        }
        if rule.id == "等待" { try await Task.sleep(for: .milliseconds(250)) }
        if rule.id == "断开" { throw MediaError.status(503) }
        if rule.id == "限流" { throw MediaError.status(429) }
        if url.path == "/search" {
            guard
                let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "q" })?.value
            else { throw MediaError.unexpectedData }
            if rule.id == "同名" || rule.id.hasPrefix("近似") {
                var titles = ["\(name) 预告", "\(name) 第二季", "\(name) 剧场版"]
                titles += rule.id == "同名" ? [name, name, "Ｓｕｍｍｅｒ　Letter"] : ["\(name) 特别篇"]
                let rows = titles.enumerated().map { i, title in
                    "<article><a href='/item/\(i + 1)'>\(title)</a></article>"
                }
                return Data("<html>\(rows.joined())</html>".utf8)
            }
            let path = rule.id == "跨站" ? "https://outside.example.org/show" : "/show"
            return Data("<html><article><a href='\(path)'>\(name)</a></article></html>".utf8)
        }
        guard url.path == "/show" else { throw MediaError.status(404) }
        if rule.id == "缺集" {
            return Data("<html><ul><li><a href='/a/1.mp4'>EP01</a></li></ul></html>".utf8)
        }
        if rule.id == "双编号" {
            return Data(
                """
                <html><ul><li><a href="/a/1.mp4">EP01</a></li>
                <li><a href="/a/13.mp4">EP13</a></li></ul></html>
                """.utf8)
        }
        return Data(RuleExample.episodes.utf8)
    }
}

@MainActor
final class AutomaticPlaybackTests: XCTestCase {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let show = Show(id: 1001, title: "公开番名", episodeCount: 2)
    private let probe = PlaybackProbe()
    private var file: URL { folder.appending(path: "rules.json") }
    private var library: URL { folder.appending(path: "library.json") }
    private var domain: String { "auto-" + folder.lastPathComponent }

    private func makeApp(_ names: [String]) throws -> AppModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let store = RuleStore(file: file, defaults: defaults)
        if !names.isEmpty { try store.install(names.map(PlaybackFixture.makeRule)) }
        return AppModel(store: library, rules: store, transport: probe)
    }

    private func clean() {
        UserDefaults.standard.removePersistentDomain(forName: domain)
        try? FileManager.default.removeItem(at: folder)
    }

    private func wait(_ ready: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while !(await ready()) {
            guard ContinuousClock.now < deadline else { throw MediaError.message("等待播放结果超时") }
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    func testSuccessfulRuleFirstThenEnabledOrderAndNoSpeculativeRequests() async throws {
        defer { clean() }
        let app = try makeApp(["停用", "同名", "可用", "缺集", "多余"])
        try app.ruleStore.enable("停用", false)
        app.ruleStore.rememberSuccess(try PlaybackFixture.makeRule("缺集"))
        let restored = try makeApp([])
        restored.play(show, episode: 2, episodes: [.init(id: 99, number: 2, title: "第二话")], restart: true)
        try await wait { !restored.resolving }
        let queue = try XCTUnwrap(restored.playback)
        XCTAssertTrue(queue.request.restart)
        XCTAssertEqual(
            restored.network.playback?.summary.first { $0.step == .playback(.matching) }?.result, .observed)
        XCTAssertEqual(queue.tracks[queue.initial].name, "第二话")
        XCTAssertEqual(queue.tracks[queue.initial].number, 2)
        XCTAssertEqual(queue.binding?.ruleID, "可用")
        XCTAssertNil(restored.sheet)
        XCTAssertNil(restored.library.entries[show.id])
        XCTAssertEqual(restored.ruleStore.lastSuccessfulID, "缺集")
        let events = await probe.requests
        XCTAssertEqual(events, ["缺集/search", "缺集/show", "同名/search", "可用/search", "可用/show"])
    }

    func testExistingBindingBeatsRecentProviderAndRetainsLine() async throws {
        defer { clean() }
        let app = try makeApp(["热门", "已绑定"])
        app.ruleStore.rememberSuccess(try PlaybackFixture.makeRule("热门"))
        app.library.edit(show) {
            $0.binding = RuleBinding(ruleID: "已绑定", source: "/show", title: "旧别名", road: 1)
            $0.record(.init(episode: 2, elapsed: 14, duration: 40))
        }
        app.play(show)
        try await wait { !app.resolving }
        let queue = try XCTUnwrap(app.playback)
        XCTAssertEqual(queue.binding?.road, 1)
        XCTAssertEqual(queue.tracks[queue.initial].url.path, "/b/2.m3u8")
        let events = await probe.requests
        XCTAssertEqual(events, ["已绑定/show"])
    }

    func testLeavingBeforeFirstFrameKeepsManualBindingForResume() async throws {
        defer { clean() }
        // The existing single-road fixture “缺集” has just EP01. There is no spare to preview.
        let app = try makeApp(["手选", "缺集"])
        let saved = RuleBinding(ruleID: "手选", source: "/show", title: show.title, road: 1)
        app.library.edit(show) {
            $0.binding = saved
            $0.remember(.provider, episode: 1)
            $0.record(.init(episode: 1, elapsed: 14, duration: 40))
        }
        try app.ruleStore.enable(saved.ruleID, false)
        let clip = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        app.resolveTrack = { _ in clip }
        app.play(show)
        try await wait { !app.resolving }
        let queue = try XCTUnwrap(app.playback)
        XCTAssertEqual(queue.binding?.ruleID, "缺集")
        XCTAssertEqual(queue.roads.count, 1)
        let session = PlaybackSession(queue: queue)
        defer { session.stop() }
        session.start(app)
        let ready = try XCTUnwrap(session.engine.onReady)
        var stopped = false
        session.engine.onReady = { [weak session] in
            ready()
            guard let session else { return }
            XCTAssertTrue(session.engine.ready)
            XCTAssertFalse(session.engine.surface.isReadyForDisplay)
            XCTAssertEqual(app.library.entries[self.show.id]?.binding, saved)
            session.stop()
            stopped = true
        }
        try await wait { stopped || session.issue != nil }
        XCTAssertTrue(stopped)
        let entry = try XCTUnwrap(app.library.entries[show.id])
        XCTAssertEqual(entry.sourceChoices?[1], .provider)
        XCTAssertEqual(entry.progress[1]?.elapsed ?? 0, 14, accuracy: 0.5)
        XCTAssertNil(app.ruleStore.lastSuccessfulID)

        app.playback = nil
        try app.ruleStore.enable(saved.ruleID, true)
        app.play(show)
        try await wait { !app.resolving }
        XCTAssertEqual(app.playback?.binding?.ruleID, saved.ruleID)
        XCTAssertEqual(app.playback?.binding?.road, saved.road)
        let events = await probe.requests
        XCTAssertEqual(events, ["缺集/search", "缺集/show", "手选/show"])
    }

    func testResumeUsesCachedCatalogToConfirmConflictingEpisode() async throws {
        defer { clean() }
        guard LocalFiles.hostsUnitTests else { return XCTFail("需要隔离的测试资料库") }
        let app = try makeApp(["双编号"])
        let season = Show(id: 100_113, title: "第二季", episodeCount: 2)
        let first = Episode(id: 31, number: 1, title: "新一季", ordinal: "13")
        await CatalogCache.shared.store(CachedDetail(show: season, episodes: [first], date: .now))
        app.library.edit(season) { $0.record(.init(episode: 1, elapsed: 14, duration: 40)) }

        app.play(season)
        let id = try XCTUnwrap(app.sourceLookup?.manualRequest.id)
        try await wait { !app.resolving }
        guard case .sources(let request) = app.sheet else { return XCTFail("集号冲突应回到手动确认") }
        XCTAssertNil(app.playback)
        XCTAssertEqual(request.id, id)
        XCTAssertEqual(request.number, 1)
        XCTAssertEqual(request.episodes, [first])
        XCTAssertEqual(request.suggestions.first?.rule.id, "双编号")
        let events = await probe.requests
        XCTAssertEqual(events, ["双编号/search", "双编号/show"])
    }

    func testFollowedEpisodeChecksOnlyTheSavedSourceWithKnownCatalog() async throws {
        defer { clean() }
        guard LocalFiles.hostsUnitTests else { return XCTFail("需要隔离的测试资料库") }
        let app = try makeApp(["可用", "双编号"])
        let season = Show(id: 100_128, title: "第二季", episodeCount: 3)
        let first = Episode(id: 41, number: 1, ordinal: "12")
        let second = Episode(id: 42, number: 2, ordinal: "13")
        func bind(_ name: String) throws -> FollowedEpisodeCheck {
            app.library.edit(season) {
                $0.shelf = .watching
                $0.binding = RuleBinding(ruleID: name, source: "/show", title: season.title, road: 0)
                $0.binding?.numbering = .labels
                $0.binding?.requiresExplicitNumbers = true
                $0.record(.init(episode: 2, elapsed: 14, duration: 40))
            }
            let entry = try XCTUnwrap(app.library.entries[season.id])
            return try XCTUnwrap(FollowedEpisodeCheck(entry: entry, app: app))
        }
        func expectUncertain(_ check: FollowedEpisodeCheck) async throws {
            do {
                _ = try await check.listedPlayback(in: app)
                XCTFail("目录不全或编号冲突时应提示核对")
            } catch MediaError.message(let message) {
                XCTAssertTrue(message.contains("详情"))
            }
        }

        let check = try bind("可用")
        XCTAssertEqual(check.number, 2)
        await CatalogCache.shared.store(CachedDetail(show: season, episodes: [first], date: .now))
        try await expectUncertain(check)
        await CatalogCache.shared.store(CachedDetail(show: season, episodes: [first, second], date: .now))
        let listed = try await check.listedPlayback(in: app)
        let playback = try XCTUnwrap(listed)
        XCTAssertNil(app.playback)
        XCTAssertEqual(app.library.entries[season.id]?.binding, check.source.binding)
        XCTAssertTrue(playback.start(in: app))
        let queue = try XCTUnwrap(app.playback)
        XCTAssertEqual(queue.request.episodes, [first, second])
        XCTAssertEqual(queue.tracks.map(\.number), [1, 2])
        XCTAssertEqual(queue.tracks[queue.initial].number, 2)
        XCTAssertEqual(queue.tracks[queue.initial].url.path, "/a/2.mp4")
        XCTAssertFalse(queue.manualRuleSelection)
        XCTAssertFalse(queue.request.restart)
        XCTAssertEqual(app.library.entries[season.id]?.progress[2]?.elapsed, 14)

        app.playback = nil
        try app.ruleStore.enable("可用", false)
        XCTAssertFalse(playback.start(in: app))
        XCTAssertNil(app.playback)

        // EP01 is clear, but EP13 can refer to the second episode of this season.
        let conflict = try bind("双编号")
        try await expectUncertain(conflict)
        try app.ruleStore.enable("双编号", false)
        do {
            _ = try await conflict.listedPlayback(in: app)
            XCTFail("停用后不能再查")
        } catch is CancellationError {}
        let events = await probe.requests
        XCTAssertEqual(events, ["可用/show", "双编号/show"])
        XCTAssertEqual(app.library.entries[season.id]?.progress[2]?.elapsed, 14)
        XCTAssertNil(app.playback)
    }

    func testExistingHistorySeedsFirstLookupAfterUpgrade() async throws {
        defer { clean() }
        let app = try makeApp(["其余", "最近使用"])
        app.library.edit(Show(id: 111, title: "之前看过的作品")) {
            $0.binding = RuleBinding(ruleID: "最近使用", source: "/show", title: "别名", road: 0)
            $0.remember(.provider, episode: 1)
            $0.record(.init(episode: 1, elapsed: 9, duration: 40))
            $0.remember(.file, episode: 2)
            $0.record(.init(episode: 2, elapsed: 3, duration: 40))
        }
        app.play(show)
        try await wait { !app.resolving }
        XCTAssertEqual(app.playback?.binding?.ruleID, "最近使用")
        let events = await probe.requests
        XCTAssertEqual(events, ["最近使用/search", "最近使用/show"])
    }

    func testFirstSetupKeepsRequestUntilPickerCloses() async throws {
        defer { clean() }
        let app = try makeApp([])
        app.play(show, episode: 2, restart: true)
        guard case .sources(let request) = app.sheet else { return XCTFail("应提供安装入口") }
        try app.ruleStore.install([PlaybackFixture.makeRule("首选")])
        app.playAfterSetup(request)
        XCTAssertNil(app.sheet)
        XCTAssertNil(app.playback)
        XCTAssertFalse(app.resolving)
        app.sheetClosed()
        try await wait { !app.resolving }
        let queue = try XCTUnwrap(app.playback)
        XCTAssertEqual(queue.request.number, 2)
        XCTAssertTrue(queue.request.restart)
        XCTAssertEqual(queue.binding?.ruleID, "首选")
    }

    func testManualAndPrivatePathsNeverSearchAndPreferencesSurviveRelaunch() async throws {
        defer { clean() }
        let app = try makeApp(["可用"])
        app.play(.personal(title: "私人文件名"))
        XCTAssertNotNil(app.sheet)
        app.sheet = nil
        app.play(show, action: .chooseDownloads)
        XCTAssertNotNil(app.sheet)
        app.sheet = nil
        app.play(show, action: .download)
        XCTAssertNotNil(app.sheet)
        app.sheet = nil
        let saved = try WebAddress.checked("https://example.org/direct.mp4")
        app.library.edit(show) { $0.links[1] = saved }
        app.play(show)
        XCTAssertEqual(app.playback?.tracks.first?.url, saved)
        app.ruleStore.automaticMatching = false
        let restored = try makeApp([])
        XCTAssertFalse(restored.ruleStore.automaticMatching)
        restored.play(show)
        XCTAssertNotNil(restored.sheet)
        XCTAssertFalse(restored.resolving)
        let events = await probe.requests
        XCTAssertTrue(events.isEmpty)
    }

    func testAmbiguousMissesReturnSuggestionsWithoutOverwritingHistory() async throws {
        defer { clean() }
        let app = try makeApp(["断开", "同名", "跨站", "缺集"])
        app.library.edit(show) {
            $0.binding = .init(ruleID: "断开", source: "/show", title: show.title, road: 0)
            $0.record(.init(episode: 2, elapsed: 14, duration: 40))
        }
        app.play(show)
        try await wait { !app.resolving }
        guard case .sources(let request) = app.sheet else { return XCTFail("应回到手动确认") }
        XCTAssertEqual(request.number, 2)
        let ambiguous = request.suggestions.filter { $0.rule.id == "同名" }
        XCTAssertEqual(ambiguous.map(\.hit.source), ["/item/4", "/item/5"])
        XCTAssertTrue(ambiguous.allSatisfy(\.exactTitle))
        let outcome = app.network.playback?.summary.first { $0.step == .playback(.matching) }
        XCTAssertNotNil(outcome?.elapsedMilliseconds)
        guard case .failed = outcome?.result else { return XCTFail("未记录匹配失败") }
        XCTAssertNotNil(request.explanation)
        XCTAssertNil(app.playback)
        XCTAssertEqual(app.library.entries[show.id]?.binding?.ruleID, "断开")
        XCTAssertEqual(app.library.entries[show.id]?.progress[2]?.elapsed, 14)
        let events = await probe.requests
        XCTAssertEqual(events, ["断开/show", "同名/search", "跨站/search", "缺集/search", "缺集/show"])
    }

    func testLaterExactTitlesDisplaceSimilarSuggestionsInSourceOrder() async throws {
        defer { clean() }
        let app = try makeApp(["同名", "缺集", "近似甲", "近似乙", "近似丙"])
        let series = Show(id: show.id, title: show.title, original: "Summer Letter", episodeCount: 2)
        let lookup = PlaybackLookup(
            request: .init(series, number: 2), binding: nil, store: app.ruleStore, transport: probe,
            lastSuccessful: "近似乙")
        // Complete the three approximate sources first, without introducing timing dependencies.
        for rule in app.ruleStore.enabled.reversed() {
            let queue = try await lookup.attempt(rule)
            XCTAssertNil(queue)
        }
        let suggestions = lookup.manualRequest.suggestions
        XCTAssertEqual(suggestions.map(\.rule.id), ["同名", "同名", "同名", "缺集", "近似乙", "近似乙", "近似乙", "近似甲"])
        XCTAssertEqual(
            suggestions.map(\.hit.source),
            [
                "/item/4", "/item/5", "/item/6", "/show", "/item/1", "/item/2", "/item/3", "/item/1",
            ])
        XCTAssertEqual(suggestions.map(\.exactTitle), [true, true, true, true, false, false, false, false])
        try app.ruleStore.enable("同名", false)
        XCTAssertFalse(lookup.manualRequest.suggestions.contains { $0.rule.id == "同名" })
        let events = await probe.requests
        XCTAssertEqual(events, ["近似丙/search", "近似乙/search", "近似甲/search", "缺集/search", "缺集/show", "同名/search"])
    }

    func testSlowFirstSourceDoesNotBlockFastMatch() async throws {
        defer { clean() }
        let app = try makeApp(["慢", "可用"])
        let start = ContinuousClock.now
        app.play(show)
        try await wait { !app.resolving }
        XCTAssertEqual(app.playback?.binding?.ruleID, "可用")
        XCTAssertLessThan(start.duration(to: .now), .seconds(3))
    }

    func testFourthRuleFillsVacancyWhileFirstLookupIsPending() async throws {
        defer { clean() }
        let app = try makeApp(["慢", "同名", "缺集", "可用", "多余"])
        let first = try XCTUnwrap(app.ruleStore.enabled.first)
        let lookup = PlaybackLookup(
            request: .init(show, number: 2, episodes: [.init(id: 99, number: 2)]),
            binding: nil, store: app.ruleStore, transport: probe, lastSuccessful: nil)
        defer { lookup.cancelPending() }
        let seed = try await lookup.next()
        XCTAssertEqual(seed?.binding?.ruleID, "可用")
        XCTAssertEqual(seed?.request.number, 2)
        XCTAssertTrue(seed?.lookup === lookup)
        XCTAssertTrue(lookup.hasPending(first))
        XCTAssertEqual(lookup.comparisonRules.map(\.id), ["慢", "多余"])
        XCTAssertEqual(lookup.status, "可用 · 4/5")
        XCTAssertEqual(lookup.manualRequest.suggestions.map(\.rule.id), ["同名", "同名", "缺集", "可用"])
        let events = await probe.requests
        XCTAssertEqual(events, ["慢/search", "同名/search", "缺集/search", "缺集/show", "可用/search", "可用/show"])
    }

    func testRateLimitStopsAdmissionOfNextRule() async throws {
        defer { clean() }
        let app = try makeApp(["同名", "缺集", "限流", "多余"])
        let lookup = PlaybackLookup(
            request: .init(show, number: 2, episodes: [.init(id: 99, number: 2)]),
            binding: nil, store: app.ruleStore, transport: probe, lastSuccessful: nil)
        let seed = try await lookup.next()
        XCTAssertNil(seed)
        XCTAssertEqual(lookup.lastFailure?.reason.kind, .rateLimit)
        let events = await probe.requests
        XCTAssertEqual(events, ["同名/search", "缺集/search", "缺集/show", "限流/search"])
    }

    func testUnfinishedChapterRequestSurvivesSeedAndIsNotFetchedTwice() async throws {
        defer { clean() }
        let app = try makeApp(["等待", "可用"])
        let first = try XCTUnwrap(app.ruleStore.enabled.first)
        let lookup = PlaybackLookup(
            request: .init(show, number: 2), binding: nil, store: app.ruleStore, transport: probe,
            lastSuccessful: nil)
        let seed = try await lookup.next()
        XCTAssertEqual(seed?.binding?.ruleID, "可用")
        let next = PlaybackLookup(
            request: .init(show, number: 2), binding: nil, store: app.ruleStore, transport: probe,
            lastSuccessful: nil)
        next.reuseMatches(from: lookup)
        XCTAssertFalse(lookup.hasPending(first))
        let other = try await next.attempt(first)
        XCTAssertEqual(other?.binding?.ruleID, "等待")
        XCTAssertEqual(other?.request.number, 2)
        let repeated = try await next.attempt(first)
        XCTAssertEqual(other?.id, repeated?.id)
        XCTAssertFalse(next.hasPending(first))
        let events = await probe.requests
        XCTAssertEqual(events.filter { $0.hasPrefix("等待/") }, ["等待/search", "等待/show"])
    }

    func testOnlyTheCurrentEpisodeCanInheritWorkAndStoppingCancelsIt() async throws {
        defer { clean() }
        let app = try makeApp(["慢", "可用"])
        let first = try XCTUnwrap(app.ruleStore.enabled.first)
        func lookup(_ episode: Int) -> PlaybackLookup {
            PlaybackLookup(
                request: .init(show, number: episode), binding: nil, store: app.ruleStore,
                transport: probe, lastSuccessful: nil)
        }
        let initial = lookup(1)
        let seed = try await initial.next()
        XCTAssertEqual(seed?.binding?.ruleID, "可用")
        XCTAssertTrue(initial.hasPending(first))
        let other = lookup(2)
        other.reuseMatches(from: initial)
        XCTAssertFalse(other.hasPending(first))
        XCTAssertTrue(initial.hasPending(first))
        let queue = try XCTUnwrap(seed)
        var active: PlaybackSession? = PlaybackSession(queue: queue)
        active?.start(app)
        // A discarded State initializer shares the same lookup but never starts.
        weak var discarded: PlaybackSession?
        do {
            let temporary = PlaybackSession(queue: queue)
            discarded = temporary
        }
        XCTAssertNil(discarded)
        XCTAssertTrue(initial.hasPending(first))
        active = nil
        XCTAssertFalse(initial.hasPending(first))
        try await wait { await self.probe.cancelled == ["慢"] }
        XCTAssertFalse(initial.hasPending(first))
        let events = await probe.requests
        XCTAssertEqual(events.filter { $0.hasPrefix("慢/") }, ["慢/search"])
    }

    func testCancellationManualOverrideAndTimeout() async throws {
        defer { clean() }
        let app = try makeApp(["慢", "可用"])
        app.play(show, episode: 2)
        try await wait { await self.probe.requests.count == 1 }
        app.chooseSourceInstead()
        guard case .sources(let request) = app.sheet else { return XCTFail("应保留集号") }
        XCTAssertEqual(request.number, 2)
        app.sheet = nil
        app.play(show)
        try await wait { await self.probe.requests.count == 2 }
        app.cancelLookup()
        XCTAssertFalse(app.resolving)
        let search = PlaybackLookup(
            request: .init(show), binding: nil, store: app.ruleStore, transport: probe, lastSuccessful: nil,
            timeout: .milliseconds(120))
        let found = try await search.next()
        XCTAssertEqual(found?.binding?.ruleID, "可用")
        let events = await probe.requests
        XCTAssertEqual(events, ["慢/search", "慢/search", "慢/search", "可用/search", "可用/show"])
        XCTAssertNil(app.sheet)
        XCTAssertNil(app.playback)
    }

    func testDisablingAutomaticMatchingWhileSearchingStopsFurtherRequests() async throws {
        defer { clean() }
        let app = try makeApp(["等待", "可用"])
        app.play(show)
        try await wait { await self.probe.requests.count == 1 }
        app.ruleStore.automaticMatching = false
        try await wait { !app.resolving }
        XCTAssertNil(app.playback)
        guard case .sources(let request) = app.sheet else { return XCTFail("应返回手动选源") }
        XCTAssertTrue(request.suggestions.isEmpty)
        let events = await probe.requests
        XCTAssertEqual(events, ["等待/search"])
    }

    func testLastFailedVideoKeepsMatchesForManualRetryAndDoesNotChangeHistory() async throws {
        defer { clean() }
        let app = try makeApp(["甲", "乙"])
        app.library.edit(show) { $0.record(.init(episode: 2, elapsed: 14, duration: 40)) }
        app.resolveTrack = { _ in throw MediaError.badAddress }
        app.play(show)
        try await wait { !app.resolving }
        let session = PlaybackSession(queue: try XCTUnwrap(app.playback))
        defer { session.stop() }
        session.start(app)
        try await wait { session.issue != nil }
        XCTAssertEqual(session.request.number, 2)
        XCTAssertEqual(session.request.suggestions.map(\.rule.id), ["甲", "乙"])
        XCTAssertNil(app.ruleStore.lastSuccessfulID)
        XCTAssertNil(app.library.entries[show.id]?.binding)
        XCTAssertEqual(app.library.entries[show.id]?.progress[2]?.elapsed, 14)
        let events = await probe.requests
        XCTAssertEqual(events, ["甲/search", "甲/show", "乙/search", "乙/show"])
    }

    func testFirstMediaAndResolverFailBeforeRealPlayerSucceedsAndRemembers() async throws {
        defer { clean() }
        let app = try makeApp(["坏地址", "坏视频", "可用", "不请求"])
        let clip = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        let missing = folder.appending(path: "missing.mp4")
        app.library.edit(show) {
            $0.record(.init(episode: 2, elapsed: 14, duration: 40))
        }
        app.resolveTrack = { track in
            switch track.rule?.id {
            case "坏地址": throw MediaError.badAddress
            case "坏视频": return missing
            case "可用": return clip
            default: throw MediaError.unexpectedData
            }
        }
        app.play(show)
        try await wait { !app.resolving }
        let session = PlaybackSession(queue: try XCTUnwrap(app.playback))
        defer { session.stop() }
        session.start(app)
        session.play(false)
        try await wait { session.engine.ready || session.issue != nil }
        XCTAssertNil(session.issue)
        XCTAssertEqual(session.track.rule?.id, "可用")
        XCTAssertEqual(session.track.number, 2)
        XCTAssertEqual(session.engine.position, 14, accuracy: 0.5)
        XCTAssertFalse(session.engine.intendsPlayback)
        // A successful preview already supplied a frame. Direct resolution has not.
        if session.sourcePerformance == nil {
            XCTAssertNil(app.ruleStore.lastSuccessfulID)
            XCTAssertNil(app.library.entries[show.id]?.binding)
            let engine = session.engine
            engine.player.isMuted = true
            #if os(macOS)
            let host = MacVideoLayerHost()
            let container = CALayer()
            container.bounds = CGRect(x: 0, y: 0, width: 960, height: 540)
            host.display(engine.surface, player: engine.player, in: container, fill: false)
            defer { host.detach() }
            #else
            engine.surface.player = engine.player
            defer { engine.surface.player = nil }
            #endif
            session.play(true)
            try await wait { app.ruleStore.lastSuccessfulID != nil }
            XCTAssertTrue(engine.output.frameVisible)
            XCTAssertGreaterThan(engine.position, 14.01)
        }
        XCTAssertEqual(app.ruleStore.lastSuccessfulID, "可用")
        XCTAssertEqual(app.library.entries[show.id]?.binding?.ruleID, "可用")
        session.stop()
        let other = try makeApp([])
        other.play(Show(id: 1002, title: "下一部"))
        try await wait { !other.resolving }
        XCTAssertEqual(other.playback?.binding?.ruleID, "可用")
        let events = await probe.requests
        // Different providers may finish in either order. Within each
        // provider the chapter request must follow a verified search hit.
        XCTAssertEqual(events.count, 8)
        XCTAssertEqual(Array(events.prefix(2)), ["坏地址/search", "坏地址/show"])
        XCTAssertEqual(events.filter { $0.hasPrefix("坏视频/") }, ["坏视频/search", "坏视频/show"])
        XCTAssertEqual(events.filter { $0.hasPrefix("可用/") }, ["可用/search", "可用/show", "可用/search", "可用/show"])
        XCTAssertEqual(Array(events.suffix(2)), ["可用/search", "可用/show"])
    }
}
#endif
