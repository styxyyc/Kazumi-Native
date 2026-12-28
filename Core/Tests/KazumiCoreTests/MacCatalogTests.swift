#if os(macOS)
import Foundation
import Testing
@testable import KazumiCore

struct MacCatalogTests {
    private func row(_ id: Int, _ date: String = "", hidden: Bool = false) -> JSONValue {
        .object(["id": .int(id), "name": .string("测试动画 \(id)"), "date": .string(date), "nsfw": .bool(hidden)])
    }

    @Test func newestKeepsStableOrderSkipsUpcomingAndAdvancesByServerRows() throws {
        let rows = [
            row(1, "2026-12-22"), row(5, "2026-12-24"), row(3, "2026-12-31"), row(4), row(1, "2026-12-22"),
            row(2, "2026-12-24"), row(6, "2026-12-01", hidden: true), row(7, "2026-11-30"), row(8, "2026-12-00"),
        ]
        let start = MacCatalogCursor.latest(year: 2026, month: 12, offset: 24)
        let page = try start.page(.object(["data": .array(rows), "total": .int(42)]), today: "2026-12-24", limit: 24)
        #expect(page.shows.map(\.id) == [5, 2, 1])
        #expect(page.next == .latest(year: 2026, month: 12, offset: 33))
    }

    @Test func monthBoundaryHandlesLeapYearsAndEmptyJanuary() throws {
        for year in [2024, 2025] {
            let feb = MacCatalogCursor.latest(year: year, month: 2, offset: 0)
            let rows = [row(1, "\(year)-02-29"), row(2, "\(year)-02-30")]
            let page = try feb.page(.object(["data": .array(rows)]), today: "2026-01-01", limit: 24)
            #expect(page.shows.count == (year == 2024 ? 1 : 0))
            #expect(page.next == .latest(year: year, month: 1, offset: 0))
            let previous = try page.next.page(.object(["data": .array([])]), today: "2026-01-01", limit: 24)
            #expect(previous.next == .latest(year: year - 1, month: 12, offset: 0))
        }
    }

    @Test func chartOffsetsRespectFilteredRowsAndTotal() throws {
        let rows = [row(4), row(3, hidden: true), row(4), row(8)]
        let trending = rows.map { JSONValue.object(["subject": $0]) }
        let page = try MacCatalogCursor.popular(24).page(
            .object(["data": .array(trending), "total": .int(1000)]), today: "", limit: 24)
        #expect(page.shows.map(\.id) == [4, 8])
        #expect(page.next == .popular(28))
        let ranked = try MacCatalogCursor.ranking(20).page(
            .object(["data": .array(rows), "total": .int(24)]), today: "", limit: 4)
        #expect(ranked.shows.map(\.id) == [4, 8])
        #expect(ranked.next == .end)
        let old = try MacCatalogCursor.ranking(0).page(.object(["data": .array(rows)]), today: "", limit: 4)
        #expect(old.next == .ranking(4))
        #expect(throws: MediaError.self) { try MacCatalogCursor.popular(0).page(.null, today: "", limit: 24) }
    }

    @Test func localDayDeterminesStartingMonth() {
        let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2027, month: 1, day: 1))!
        #expect(MacCatalogCursor.day(date) == "2027-01-01")
        #expect(MacCatalogCursor.newest(at: date) == .latest(year: 2027, month: 1, offset: 0))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["KAZUMI_NETWORK_TESTS"] == "1"))
    func publicMacDirectories() async throws {
        let api = Bangumi(http: HTTPClient(privateSession: true))
        let now = Date()
        for start in [MacCatalogCursor.newest(at: now), .popular(0), .ranking(0)] {
            var cursor = start
            var seen = Set<Int>()
            var dates: [String] = []
            for _ in 0..<3 {
                let page = try await api.catalogPage(from: cursor, at: now)
                let additions = page.shows.filter { seen.insert($0.id).inserted }
                try #require(!additions.isEmpty)
                #expect(page.next != cursor)
                cursor = page.next
                dates += additions.map(\.date)
            }
            if case .latest = start {
                #expect(dates == dates.sorted(by: >))
                #expect(dates.allSatisfy { !$0.isEmpty && $0 <= MacCatalogCursor.day(now) })
            }
            print("目录 \(start) 连续三页，共 \(seen.count) 部。")
        }
    }
}
#endif
