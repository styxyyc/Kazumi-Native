import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

private actor DiscoveryServer {
    private var calls: [DiscoveryPart: Int] = [:]
    private var down = Set<DiscoveryPart>()
    func count(_ part: DiscoveryPart) -> Int { calls[part, default: 0] }
    func setFailure(_ part: DiscoveryPart, enabled: Bool) {
        if enabled { down.insert(part) } else { down.remove(part) }
    }

    func fetch(_ part: DiscoveryPart) async throws -> Discovery.Response {
        calls[part, default: 0] += 1
        try? await Task.sleep(for: .milliseconds(95))
        if down.contains(part) { throw MediaError.status(503) }
        let id = part == .calendar ? 27 : 180
        let show = Show(id: id, title: part.rawValue)
        if part == .calendar { return .days([BroadcastDay(id: 1, shows: [show])]) }
        return .shows([show, show])
    }
}

@MainActor
final class DiscoveryTests: XCTestCase {
    func testScheduleLocatesSeasonPositionsAcrossPages() throws {
        let calendar = Calendar(identifier: .gregorian)
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 6)))
        let episodes = (1...80).map { number in
            Episode(
                id: number, number: number, date: (25...26).contains(number) ? "2027-01-06" : "",
                ordinal: number == 26 ? "37.5" : String(number + 12))
        }
        let group = try XCTUnwrap(EpisodeSchedule(episodes, now: day).latest)
        XCTAssertEqual(EpisodeRows.scheduleLabel(group, in: episodes), "第 37、37.5 集")
        let first = try XCTUnwrap(group.numbers.first)
        let last = try XCTUnwrap(group.numbers.last)
        XCTAssertEqual(EpisodeRows.pageIndex(for: first, in: episodes, reversed: false, size: 24), 1)
        XCTAssertEqual(EpisodeRows.pageIndex(for: last, in: episodes, reversed: true, size: 24), 2)
        XCTAssertEqual(EpisodeRows.pageIndex(for: last, in: episodes, reversed: true, size: 72), 0)
    }

    func testMidnightAndQuarterBoundaryInvalidateOnlyTimeSensitiveCharts() throws {
        let calendar = Calendar(identifier: .gregorian)
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        let show = Show(id: 1, title: "年末")
        let feed = DiscoveryItems(
            trends: [show], season: [show], ranking: [show], days: [.init(id: 1, shows: [show])],
            fetched: day.addingTimeInterval(-5))
        XCTAssertFalse(feed.fresh(.calendar, at: day))
        XCTAssertFalse(feed.fresh(.season, at: day))
        XCTAssertTrue(feed.fresh(.ranking, at: day))
        XCTAssertTrue(feed.fresh(.trends, at: day))
    }

    func testOnlyVisibleShelvesAndNoRemoteCallForLocalCollections() {
        XCTAssertEqual(HomeShelf.catalogParts(for: [.today, .resume, .local], hasFavorites: true), [.calendar])
        XCTAssertEqual(
            HomeShelf.catalogParts(for: [.recent, .local, .favorites, .following], hasFavorites: true), [])
        XCTAssertEqual(HomeShelf.catalogParts(for: [.suggestions], hasFavorites: false), [])
        XCTAssertEqual(HomeShelf.catalogParts(for: [.suggestions], hasFavorites: true), [.trends, .season])
        XCTAssertEqual(
            HomeShelf.catalogParts(for: [.popular, .showcase], hasFavorites: false), [.trends, .season])
        XCTAssertEqual(
            HomeShelf.catalogParts(for: HomeShelf.allCases, hasFavorites: true), Set(DiscoveryPart.allCases))
    }

    func testEmptyOrMismatchedResponseDoesNotDiscardCacheOrRefreshItsDate() throws {
        let original = Date(timeIntervalSince1970: 5)
        let old = Show(id: 7, title: "缓存作品")
        var data = DiscoveryItems(trends: [old], days: [BroadcastDay(id: 1, shows: [old])], fetched: original)
        XCTAssertThrowsError(try data.merge(.shows([]), for: .trends))
        XCTAssertThrowsError(try data.merge(.days([BroadcastDay(id: 1, shows: [])]), for: .calendar))
        XCTAssertThrowsError(try data.merge(.shows([old]), for: .calendar))
        XCTAssertEqual(data.fetched, original)
        XCTAssertNil(data.updates)
        XCTAssertEqual(data.trends.first?.id, 7)
        XCTAssertEqual(data.today(1).first?.id, 7)
        XCTAssertFalse(data.fresh(.calendar))
    }

    func testTwoTabsShareOneRequestAndCanRetryIndependently() async throws {
        let server = DiscoveryServer()
        let feed = Discovery(cache: nil, observePath: false, fetch: server.fetch)
        await server.setFailure(.calendar, enabled: true)
        async let first: Void = feed.load([.calendar, .trends])
        async let second: Void = feed.load([.calendar])
        _ = await (first, second)
        let calendarRequests = await server.count(.calendar)
        let rankings = await server.count(.ranking)
        XCTAssertEqual(calendarRequests, 1)
        XCTAssertEqual(rankings, 0)
        XCTAssertNil(feed.issue([.trends]))
        XCTAssertNotNil(feed.issue([.calendar]))
        XCTAssertEqual(feed.items.trends.count, 1)
        await server.setFailure(.calendar, enabled: false)
        await feed.retry([.calendar, .trends])
        XCTAssertEqual(feed.items.today(1).first?.id, 27)
        XCTAssertNil(feed.issue([.calendar]))
        await feed.load([.calendar, .trends])
        let finalCalendar = await server.count(.calendar)
        let finalTrends = await server.count(.trends)
        XCTAssertEqual(finalCalendar, 2)
        XCTAssertEqual(finalTrends, 1)
        await server.setFailure(.calendar, enabled: true)
        await feed.load([.calendar], refresh: true)
        XCTAssertNotNil(feed.issue([.calendar]))
        XCTAssertEqual(feed.items.today(1).first?.id, 27)
    }

    func testCacheRestoresLegacyDateAndIndependentSections() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let now = Date()
        let server = DiscoveryServer()
        let legacy = DiscoveryItems(trends: [Show(id: 8, title: "旧缓存")], fetched: now)
        try JSONEncoder().encode(legacy).write(to: url)
        let feed = Discovery(cache: url, observePath: false, fetch: server.fetch)
        await feed.load([.calendar, .trends])
        let trends = await server.count(.trends)
        XCTAssertEqual(trends, 0)
        XCTAssertTrue(feed.items.fresh(.trends))
        XCTAssertTrue(feed.items.fresh(.calendar))
        XCTAssertFalse(feed.items.fresh(.trends, at: now.addingTimeInterval(-5)))
        XCTAssertFalse(feed.items.fresh(.trends, at: now.addingTimeInterval(1801)))
        let restored = Discovery(cache: url, observePath: false, fetch: server.fetch)
        await restored.load([.trends, .calendar])
        XCTAssertEqual(restored.items.trends.first?.id, 8)
        XCTAssertEqual(restored.items.today(1).first?.id, 27)
        let calendar = await server.count(.calendar)
        XCTAssertEqual(calendar, 1)
    }

    func testClearingCacheDoesNotBringBackStaleResults() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let server = DiscoveryServer()
        let feed = Discovery(cache: url, observePath: false, fetch: server.fetch)
        await feed.load([.trends])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let request = Task { await feed.load([.season]) }
        let deadline = Date().addingTimeInterval(2)
        while await server.count(.season) == 0, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(feed.loading([.season]))
        let before = try await feed.diskUsage()
        XCTAssertGreaterThan(before, 0)
        try await feed.clearDiskCache()
        let after = try await feed.diskUsage()
        XCTAssertEqual(after, 0)
        await request.value
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(feed.loading([.season]))
        XCTAssertFalse(feed.items.fresh(.trends))
        XCTAssertTrue(feed.items.season.isEmpty)
        XCTAssertNotNil(feed.issue([.season]))
        XCTAssertNil(feed.issue([.trends]))
        await feed.retry([.season])
        XCTAssertNil(feed.issue([.season]))
        XCTAssertTrue(feed.items.fresh(.season))
        await feed.load([.calendar])
        let reopened = Discovery(cache: url, observePath: false, fetch: server.fetch)
        await reopened.load([.calendar])
        XCTAssertTrue(reopened.items.trends.isEmpty)
        XCTAssertEqual(reopened.items.today(1).first?.id, 27)
    }
}

private actor InterruptedChart {
    private var first: CheckedContinuation<Void, Never>?
    private(set) var calls = 0
    func fetch(_ part: DiscoveryPart) async throws -> Discovery.Response {
        calls += 1
        let id = calls
        if id == 1 { await withCheckedContinuation { first = $0 } }
        return .shows([Show(id: id, title: "样本")])
    }
    func release() { first?.resume(); first = nil }
}

extension DiscoveryTests {
    func testCatalogPermissionPreservesVisibleDaysAndStopsRefresh() async {
        let server = DiscoveryServer()
        let routes = CatalogRouting()
        routes.observe(.init(status: .satisfied, interfaces: [.wifi]))
        let feed = Discovery(cache: nil, observePath: false, routing: routes, fetch: server.fetch)
        await feed.load([.calendar])
        routes.setCatalogEnabled(false)
        await feed.load([.calendar, .ranking], refresh: true)
        let calendar = await server.count(.calendar)
        let ranking = await server.count(.ranking)
        XCTAssertEqual(calendar, 1)
        XCTAssertEqual(ranking, 0)
        XCTAssertTrue(feed.items.hasContent(.calendar))
        XCTAssertFalse(feed.canPrefetchCovers)
        XCTAssertNotNil(feed.issue([.ranking]))
        routes.setCatalogEnabled(true)
        await feed.load([.ranking])
        XCTAssertTrue(feed.items.hasContent(.ranking))
        XCTAssertNil(feed.issue([.ranking]))
    }

    func testMirrorCacheKeepsOfflineOriginalAndDoesNotCrossCustomBases() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "catalog.json")
        let saved = DiscoveryItems(trends: [Show(id: 7, title: "原站")], fetched: Date())
        try JSONEncoder().encode(saved).write(to: file)
        let router = CatalogRouting()
        let server = DiscoveryServer()
        router.setCatalogSources(try .init(mode: .preferMirror, address: "https://a.example.org/"))
        let feed = Discovery(cache: file, observePath: false, routing: router, fetch: server.fetch)
        await feed.load([.trends], refresh: true)
        XCTAssertEqual(feed.items.trends.first?.id, 180)
        // A still-valid official section may have been saved separately
        // after this mirror's partial cache was written.
        var original = saved
        let date = Date().addingTimeInterval(-1800)
        let expiry = Date().addingTimeInterval(120)
        try original.merge(.shows([Show(id: 8, title: "原站排名")]), for: .ranking, date: date, validUntil: expiry)
        try JSONEncoder().encode(original).write(to: file, options: .atomic)
        router.observe(.init(status: .unsatisfied, interfaces: []))
        let same = Discovery(cache: file, observePath: false, routing: router, fetch: server.fetch)
        await same.load([.trends, .ranking])
        XCTAssertEqual(same.items.trends.first?.id, 180)
        XCTAssertEqual(same.items.ranking.first?.id, 8)
        XCTAssertFalse(same.items.fresh(.ranking))
        XCTAssertEqual(same.items.deadlines?[DiscoveryPart.ranking.rawValue], expiry)
        router.setCatalogSources(try .init(mode: .automatic, address: "https://b.example.org/"))
        await same.load([.trends])
        XCTAssertEqual(same.items.trends.first?.id, 7)
        router.setCatalogSources(.init())
        await feed.load([.trends])
        XCTAssertEqual(feed.items.trends.first?.id, 7)
        try await feed.clearDiskCache()
        let usage = try await feed.diskUsage()
        XCTAssertEqual(usage, 0)
    }

    func testExpiredMirrorDetailAndWrongDayPageDoNotMaskOfflineOriginals() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let routing = CatalogRouting()
        let cache = CatalogCache(root: folder, routing: routing)
        let now = Date()
        let original = Show(id: 7, title: "原站")
        let mirror = Show(id: 7, title: "镜像")
        let today = CatalogCursor(.daily, now: now)
        let yesterday = CatalogCursor(.daily, now: now.addingTimeInterval(-86400))
        let date = now.addingTimeInterval(-1800)
        await cache.store(CachedDetail(show: original, episodes: [], date: date))
        let version = await cache.ticket()
        await cache.store(
            CachedCatalog(
                cursor: today, page: CatalogPage(entries: [CatalogEntry(original)], next: nil), date: date),
            generation: version.generation)
        routing.setCatalogSources(try .init(mode: .preferMirror, address: "https://a.example.org/"))
        await cache.store(
            CachedDetail(show: mirror, episodes: [], date: now, validUntil: now.addingTimeInterval(60)))
        await cache.store(
            CachedCatalog(
                cursor: yesterday, page: CatalogPage(entries: [CatalogEntry(mirror)], next: nil), date: now),
            generation: version.generation)
        routing.observe(.init(status: .unsatisfied, interfaces: []))
        let early = await cache.detail(7, at: now)
        let late = await cache.detail(7, at: now.addingTimeInterval(61))
        let page = await cache.catalog(today)
        XCTAssertEqual(early?.show.title, mirror.title)
        XCTAssertEqual(late?.show.title, original.title)
        XCTAssertEqual(late?.date, date)
        XCTAssertEqual(page.page?.date, date)
    }

    func testOnlineHandoverRecoversFailedSectionOnly() async throws {
        let server = DiscoveryServer()
        let routes = CatalogRouting()
        routes.observe(.init(status: .satisfied, interfaces: [.wifi]))
        let feed = Discovery(cache: nil, observePath: false, routing: routes, fetch: server.fetch)
        await server.setFailure(.calendar, enabled: true)
        await feed.load([.calendar, .trends])
        await server.setFailure(.calendar, enabled: false)
        routes.observe(.init(status: .satisfied, interfaces: [.cellular], expensive: true))
        routes.observe(.init(status: .satisfied, interfaces: [.cellular], constrained: true, expensive: true))
        let deadline = ContinuousClock.now + .seconds(3)
        while feed.items.days.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(feed.offline)
        XCTAssertFalse(feed.canPrefetchCovers)
        XCTAssertNil(feed.issue([.calendar]))
        XCTAssertEqual(feed.items.today(1).first?.id, 27)
        let calendar = await server.count(.calendar)
        let trends = await server.count(.trends)
        XCTAssertEqual(calendar, 2)
        XCTAssertEqual(trends, 1)
    }

    func testProxyChangeRejectsLateResultAndPreservesNewSection() async throws {
        let server = InterruptedChart()
        let routes = CatalogRouting()
        let feed = Discovery(cache: nil, observePath: false, routing: routes, fetch: server.fetch)
        let task = Task { await feed.load([.ranking]) }
        let deadline = ContinuousClock.now + .seconds(3)
        while await server.calls == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        routes.select(.proxy(try CatalogProxy(kind: .https, host: "proxy.example.org", port: 443)))
        while feed.items.ranking.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(feed.items.ranking.first?.id, 2)
        await server.release()
        await task.value
        XCTAssertEqual(feed.items.ranking.first?.id, 2)
        XCTAssertFalse(feed.loading([.ranking]))
    }

    func testOfflineAndInvalidRouteDoNotStartTransport() async throws {
        let routes = CatalogRouting(.invalid)
        let server = DiscoveryServer()
        let feed = Discovery(cache: nil, observePath: false, routing: routes, fetch: server.fetch)
        await feed.load([.trends])
        XCTAssertTrue(feed.issue([.trends])?.contains("指定代理") == true)
        routes.observe(.init(status: .unsatisfied, interfaces: []))
        routes.select(.system)
        await feed.load([.trends])
        XCTAssertTrue(feed.offline)
        let calls = await server.count(.trends)
        XCTAssertEqual(calls, 0)
        routes.observe(.init(status: .satisfied, interfaces: [.wifi]))
        let deadline = ContinuousClock.now + .seconds(3)
        while feed.items.trends.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(feed.items.trends.first?.id, 180)
    }
}

extension DiscoveryTests {
    func testStaleSectionsExpireIndependentlyAndLocalFallbackOnlyUsesPublicTitles() throws {
        let now = Date()
        let old = now.addingTimeInterval(-900)
        let sample = Show(id: 21, title: "测试", original: "Example")
        var feed = DiscoveryItems(
            trends: [sample, Show(id: -1, title: "Example")], ranking: [sample], fetched: old)
        XCTAssertFalse(feed.fresh(.ranking, at: now))
        XCTAssertEqual(feed.oldestStaleDate([.ranking], at: now), old)
        XCTAssertEqual(feed.matchingTitle(SearchOptions("example"), at: now), [sample])
        XCTAssertTrue(feed.matchingTitle(SearchOptions("测试", year: 2025), at: now).isEmpty)
        XCTAssertTrue(feed.matchingTitle(SearchOptions("example"), at: old.addingTimeInterval(86400)).isEmpty)
        try feed.merge(.shows([sample]), for: .ranking, date: now, validUntil: now.addingTimeInterval(7))
        feed.discardExpired(at: now.addingTimeInterval(7))
        XCTAssertTrue(feed.ranking.isEmpty)
        XCTAssertEqual(feed.trends.first, sample)
        XCTAssertNil(feed.oldestStaleDate([.ranking], at: now.addingTimeInterval(7)))
    }

    func testViewAndRequestCompletionConsumeOneHandoverInEitherOrder() {
        let routes = CatalogRouting()
        routes.observe(.init(status: .satisfied, interfaces: [.wifi]))
        var observed = CatalogHandover(routes.snapshot.epoch)
        XCTAssertFalse(observed.consume(routes.snapshot.epoch))
        routes.observe(.init(status: .satisfied, interfaces: [.cellular]))
        XCTAssertTrue(observed.consume(routes.snapshot.epoch))
        let restarted = routes.snapshot.epoch
        observed = CatalogHandover(restarted)
        XCTAssertFalse(observed.consume(routes.snapshot.epoch))
        routes.resetHealth()
        XCTAssertTrue(observed.consume(routes.snapshot.epoch))
        XCTAssertFalse(observed.consume(routes.snapshot.epoch))
    }

    func testLocalDetailSurvivesQueryClearWithoutBecomingAPublicLookup() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = CatalogCache(root: url)
        let local = Show(id: -42, title: "离线条目")
        let episode = Episode(id: 9, number: 2)
        await cache.store(CachedDetail(show: local, episodes: [episode], date: Date()))
        await cache.clear(queriesOnly: true)
        let retained = await cache.detail(local.id)
        XCTAssertEqual(retained?.episodes.first?.number, 2)
        do {
            _ = try await cache.episodeMetadata(local.id, known: local)
            XCTFail("本地编号不能用作公开资料编号")
        } catch {
            XCTAssertEqual(error as? MediaError, .unexpectedData)
        }
    }

    func testCreditFailuresAndServerExpiryDoNotDiscardFreshEpisodes() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = CatalogCache(root: url)
        let show = Show(id: 49, title: "测试")
        let now = Date()
        let old = now.addingTimeInterval(-86390)
        await cache.store(CachedDetail(show: show, episodes: [], date: old, related: [show]))
        let episode = Episode(id: 7, number: 1)
        await cache.store(CachedDetail(show: show, episodes: [episode], date: now))
        let mixed = await cache.detail(show.id, at: now)
        XCTAssertEqual(mixed?.date, now)
        XCTAssertEqual(mixed?.episodes.first?.id, 7)
        XCTAssertEqual(mixed?.related?.first?.id, show.id)
        XCTAssertEqual(mixed?.supplementalState(at: now), .stale)
        let expired = await cache.detail(show.id, at: now.addingTimeInterval(10))
        XCTAssertNil(expired?.related)
        XCTAssertEqual(expired?.episodes.first?.id, 7)
        await cache.store(
            CachedDetail(
                show: show, episodes: [episode], date: now, related: [show],
                creditsDate: now, creditsExpiry: now))
        let limited = await cache.detail(show.id, at: now)
        XCTAssertNil(limited?.related)
        XCTAssertEqual(limited?.episodes.first?.id, 7)
    }

    func testMemoryExpiryPreservesOnlyLiveOrExplicitlyUnstampedContent() throws {
        let now = Date()
        let show = Show(id: 51, title: "测试")
        var feed = DiscoveryItems(season: [show])
        try feed.merge(.shows([show]), for: .ranking, date: now.addingTimeInterval(-86400))
        try feed.merge(.shows([show]), for: .trends, date: now, validUntil: now)
        let removed = feed.discardExpired(at: now, keepingUnstamped: true)
        XCTAssertEqual(removed, [.trends, .ranking])
        XCTAssertEqual(feed.season, [show])
        XCTAssertTrue(feed.trends.isEmpty)
        XCTAssertTrue(feed.ranking.isEmpty)
        XCTAssertTrue(feed.discardExpired(at: now, keepingUnstamped: true).isEmpty)
        XCTAssertEqual(feed.discardExpired(at: now), [.season])
        XCTAssertTrue(feed.season.isEmpty)
    }

    func testExpiredDiscoveryDiskDoesNotReturnPersonalOrStaleSections() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let old = DiscoveryItems(
            trends: [Show(id: 42, title: "outdated")], fetched: Date().addingTimeInterval(-86401))
        try JSONEncoder().encode(old).write(to: path, options: .atomic)
        let router = CatalogRouting(.invalid)
        let feed = Discovery(cache: path, observePath: false, routing: router)
        await feed.load([.trends])
        XCTAssertFalse(feed.items.hasContent(.trends))
        XCTAssertNotNil(feed.issue([.trends]))
    }

    func testClearWhileQueryIsRunningAndServerExpiryCannotRestoreOldEntries() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = CatalogCache(root: root)
        let ticket = await cache.ticket()
        let query = SearchOptions("示例")
        let sample = Show(id: 42, title: "示例")
        let now = Date()
        let page = CachedSearch(limited: true, items: [sample], next: nil, date: now)
        await cache.store(page, for: query, ticket: ticket)
        let saved = await cache.search(query)
        XCTAssertEqual(saved?.limited, true)
        await cache.clear(queriesOnly: true)
        await cache.store(page, for: query, ticket: ticket)
        let afterClear = await cache.search(query)
        XCTAssertNil(afterClear)
        let fresh = await cache.ticket()
        await cache.store(page, for: query, ticket: fresh)
        var noStore = page
        noStore.validUntil = now
        await cache.store(noStore, for: query, ticket: fresh)
        let afterResponse = await cache.search(query)
        XCTAssertNil(afterResponse)
        await cache.clear()
        await cache.store(CachedDetail(show: sample, episodes: [], date: now), ticket: fresh)
        let stale = await cache.detail(sample.id)
        XCTAssertNil(stale)
        await cache.store(CachedDetail(show: sample, episodes: [], date: now.addingTimeInterval(-86401)))
        let expired = await cache.detail(sample.id)
        XCTAssertNil(expired)
    }
}
