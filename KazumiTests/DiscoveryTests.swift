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
