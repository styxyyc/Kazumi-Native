import Foundation
import Testing
@testable import KazumiCore

private func sampleDate(_ value: String) throws -> Date {
    try #require(ISO8601DateFormatter().date(from: value + "T12:00:00Z"))
}

private func cursor(_ feed: CatalogFeed) throws -> CatalogCursor {
    CatalogCursor(feed, now: try sampleDate("2026-01-08"), timeZone: .gmt)
}

private func item(_ id: Int, _ date: String, watching: Int = 0, rank: Int = 1) -> JSONValue {
    .object([
        "id": .int(id), "name": .string("样本 \(id)"), "date": .string(date),
        "rating": .object(["rank": .int(rank)]),
        "collection": .object(["doing": .int(watching)]),
    ])
}

@Test func dateCursorAdvancesPastInvalidDuplicatesFutureAndYearBoundary() throws {
    let start = try cursor(.latest)
    let nodes: [JSONValue] = [
        item(1, "2026-01-09"), item(2, "2026-01-01"), item(3, "2026-01-08"), item(3, "2026-01-08"),
        item(5, "2026-01-00"), item(6, ""), item(7, "2025-12-28"), .null,
    ]
    let first = try start.page(.object(["data": .array(nodes), "total": .int(9)]))
    #expect(first.entries.map(\.id) == [3, 2])
    let second = try #require(first.next)
    #expect(second.offset == 8)
    let last = try second.page(.object(["data": .array([item(8, "2026-01-10")]), "total": .int(9)]))
    #expect(last.entries.isEmpty)
    let previous = try #require(last.next)
    #expect(previous.offset == 0)
    #expect(previous.month == 12 && previous.year == 2025)
    #expect(previous.cutoff == start.cutoff)
    let query = try #require(Bangumi.shared.catalogRequest(previous).url?.query())
    #expect(query.contains("sort=date") && query.contains("year=2025") && query.contains("month=12"))
    let feb = CatalogCursor(.latest, now: try sampleDate("2025-03-01"), timeZone: .gmt)
    let february = try #require(feb.page(.object(["data": .array([])])).next)
    let febPage = try february.page(.object(["data": .array([item(10, "2025-02-29"), item(11, "2025-02-28")])]))
    #expect(febPage.entries.map(\.id) == [11])
}

@Test func episodeScheduleGroupsSeasonPositionsAcrossLocalMidnight() throws {
    let episodes = [
        Episode(id: 8, number: 8, date: "2024-03-21", ordinal: "20"),
        Episode(id: 5, number: 5, date: "2024-03-09", ordinal: "17"),
        Episode(id: 3, number: 3, date: "2024-02-29", ordinal: "14.5"),
        Episode(id: 2, number: 2, date: "2024-02-28", ordinal: "14"),
        Episode(id: 1, number: 1, date: "2024-02-29", ordinal: "13"),
    ]
    let now = try sampleDate("2024-02-28")
    let utc = EpisodeSchedule(episodes, now: now, timeZone: .gmt)
    #expect(utc.latest?.numbers == [2])
    #expect(utc.next?.numbers == [1, 3])
    let east = try #require(TimeZone(secondsFromGMT: 12 * 3600))
    let local = EpisodeSchedule(episodes, now: now, timeZone: east)
    let today = try #require(local.latest)
    #expect(today.isToday && today.date == "2024-02-29")
    #expect(today.numbers == [1, 3])
    let labels = today.numbers.compactMap { n in episodes.first { $0.number == n }?.ordinal }
    #expect(labels == ["13", "14.5"])
    #expect(local.next?.date == "2024-03-09")
    #expect(local.next?.numbers == [5])
}

@Test func episodeScheduleSkipsMissingAndImpossibleDates() throws {
    let now = try sampleDate("2026-03-01")
    let missing = [
        Episode(id: -1, number: 1), Episode(id: 2, number: 2, date: "2026-02-29"),
        Episode(id: 3, number: 3, date: "2026-03-2"),
    ]
    let empty = EpisodeSchedule(missing, now: now, timeZone: .gmt)
    #expect(empty.latest == nil && empty.next == nil)
    let known = Episode(id: 4, number: 4, date: "2026-02-27")
    let schedule = EpisodeSchedule(missing + [known], now: now, timeZone: .gmt)
    #expect(schedule.latest?.numbers == [4])
    #expect(schedule.latest?.isToday == false)
    #expect(schedule.next == nil)
}

@Test func broadcastsUseTheRequestedDayAndActualWatchingCount() throws {
    let days: JSONValue = .array([
        .object([
            "weekday": .object(["id": .int(4)]),
            "items": .array([item(1, "", watching: 21), item(2, "", watching: 75)]),
        ]),
        .object([
            "weekday": .object(["id": .int(5)]),
            "items": .array([item(3, "", watching: 97), item(1, "", watching: 21)]),
        ]),
    ])
    let today = try cursor(.daily).page(days)
    #expect(today.entries.map(\.id) == [2, 1])
    #expect(today.entries.first?.activity == 75)
    let week = try cursor(.weekly).page(days)
    #expect(week.entries.map(\.id) == [3, 2, 1])
    #expect(week.next == nil)
    #expect(throws: MediaError.self) { try cursor(.daily).page(.array([])) }
}

@Test func chartRoutesKeepServiceOrderAndHandleMissingDates() throws {
    let trending: JSONValue = .object([
        "data": .array([
            .object(["subject": item(50, ""), "count": .int(450)]),
            .object(["subject": item(40, ""), "count": .int(321)]),
        ]), "total": .int(90),
    ])
    let page = try cursor(.popular).page(trending)
    #expect(page.next?.offset == 2)
    #expect(page.entries.map(\.id) == [50, 40])
    #expect(page.entries.last?.activity == 321)
    let more = try #require(page.next)
    #expect(try Bangumi.shared.catalogRequest(more).url?.host() == "next.bgm.tv")
    let ranked: JSONValue = .object([
        "data": .array([
            item(5, "2019-03-04", rank: 2), item(7, "2026-01-04", rank: 8), item(8, "2026-01-02", rank: 0),
            item(9, "2026-01-00", rank: 10),
        ]), "total": .int(4),
    ])
    #expect(try cursor(.annual).page(ranked).entries.map(\.id) == [7])
    #expect(try cursor(.acclaimed).page(ranked).entries.map(\.id) == [5, 7, 9])
    #expect(try Bangumi.shared.catalogRequest(cursor(.annual)).url?.query()?.contains("year=2026") == true)
    #expect(throws: MediaError.self) { try cursor(.latest).page(.null) }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["KAZUMI_NETWORK_TESTS"] == "1"))
func onlineCatalogPagesHaveRealContinuations() async throws {
    for feed in CatalogFeed.allCases {
        var request = CatalogCursor(feed)
        var entries = [CatalogEntry]()
        for step in 0..<4 {
            let page = try await Bangumi.shared.catalog(request)
            print(
                "目录验证", feed, step, page.entries.count, "条", page.entries.first?.show.date ?? "",
                page.entries.last?.show.date ?? "")
            guard let next = page.next else {
                entries += page.entries
                break
            }
            #expect(next != request)
            if !entries.isEmpty, !page.entries.isEmpty {
                #expect(page.entries.contains { !entries.map(\.id).contains($0.id) })
                if feed == .latest { #expect(entries.last!.show.date >= page.entries.first!.show.date) }
                break
            }
            entries += page.entries
            request = next
        }
        #expect(!entries.isEmpty)
    }
}
