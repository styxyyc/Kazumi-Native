#if os(macOS)
import Foundation

/// The three directories use different orderings. Persist the server position
/// with the first page, since filtering a row must not change the next offset.
public enum MacCatalogCursor: Codable, Equatable, Sendable {
    case latest(year: Int, month: Int, offset: Int)
    case popular(Int)
    case heat(Int)
    case ranking(Int)
    case end

    public static func newest(at date: Date = Date()) -> Self {
        let calendar = Calendar(identifier: .gregorian)
        return .latest(year: calendar.component(.year, from: date), month: calendar.component(.month, from: date), offset: 0)
    }

    static func day(_ date: Date) -> String {
        let calendar = Calendar(identifier: .gregorian)
        return String(format: "%04d-%02d-%02d", calendar.component(.year, from: date),
                      calendar.component(.month, from: date), calendar.component(.day, from: date))
    }

    fileprivate var offset: Int {
        switch self {
        case .latest(_, _, let value), .popular(let value), .heat(let value), .ranking(let value): value
        case .end: 0
        }
    }

    func page(_ response: JSONValue, today: String, limit: Int) throws -> MacCatalogPage {
        guard case .array(let rows) = response["data"], offset >= 0, offset <= Int.max - rows.count else {
            throw MediaError.unexpectedData
        }
        let position = offset + rows.count
        let more = !rows.isEmpty && (response["total"].int.map { position < $0 } ?? (rows.count >= limit))
        var shows = rows.compactMap { row -> Show? in
            if case .popular = self { return Show(json: row["subject"]) }
            return Show(json: row)
        }
        let next: Self
        switch self {
        case .latest(let year, let month, _):
            guard (1...12).contains(month), (1900...9999).contains(year) else { throw MediaError.unexpectedData }
            let prefix = String(format: "%04d-%02d-", year, month)
            let calendar = Calendar(identifier: .gregorian)
            guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                let days = calendar.range(of: .day, in: .month, for: start)
            else { throw MediaError.unexpectedData }
            shows = shows.filter {
                $0.date.hasPrefix(prefix) && $0.date.utf8.count == 10 && $0.date <= today
                    && $0.date.utf8.suffix(2).allSatisfy { (48...57).contains($0) }
                    && Int($0.date.suffix(2)).map(days.contains) == true
            }.sorted { $0.date > $1.date }
            if more {
                next = .latest(year: year, month: month, offset: position)
            } else if year == 1900 && month == 1 {
                next = .end
            } else {
                next = .latest(year: month == 1 ? year - 1 : year, month: month == 1 ? 12 : month - 1, offset: 0)
            }
        case .popular: next = more ? .popular(position) : .end
        case .ranking: next = more ? .ranking(position) : .end
        case .heat, .end: throw MediaError.unexpectedData
        }
        return MacCatalogPage(shows: shows.unique(), next: next)
    }
}

public struct MacCatalogPage: Sendable {
    public let shows: [Show]
    public let next: MacCatalogCursor

    public init(shows: [Show], next: MacCatalogCursor) {
        self.shows = shows
        self.next = next
    }
}

extension Bangumi {
    /// Skip a sparse or not-yet-aired month without requiring another scroll.
    /// Bound this work even when a service returns empty or repeated pages.
    public func catalogPage(from cursor: MacCatalogCursor, at date: Date = Date()) async throws -> MacCatalogPage {
        let today = MacCatalogCursor.day(date)
        var position = cursor
        for _ in 0..<4 {
            try Task.checkCancellation()
            let page = try await catalogSlice(from: position, today: today)
            if !page.shows.isEmpty || page.next == .end { return page }
            position = page.next
        }
        return MacCatalogPage(shows: [], next: position)
    }

    private func catalogSlice(from cursor: MacCatalogCursor, today: String) async throws -> MacCatalogPage {
        guard (0...1_000_000).contains(cursor.offset) else { throw MediaError.unexpectedData }
        // A complete month usually fits in a single response. Larger desktop
        // windows also need several rows beyond the start of a chart.
        let limit: Int
        if case .latest = cursor { limit = 80 } else { limit = 48 }
        var parameters = ["type": "2", "limit": String(limit)]
        switch cursor {
        case .latest(let year, let month, let offset):
            guard (1900...9999).contains(year), (1...12).contains(month) else { throw MediaError.unexpectedData }
            parameters["sort"] = "date"
            parameters["year"] = String(year)
            parameters["month"] = String(month)
            parameters["offset"] = String(offset)
        case .ranking(let offset):
            parameters["sort"] = "rank"
            parameters["offset"] = String(offset)
        case .popular(let offset):
            parameters["offset"] = String(offset)
            do {
                var query = try request("/p1/trending/subjects", parameters: parameters, next: true)
                if offset == 0 { query.cachePolicy = .reloadIgnoringLocalCacheData }
                query.timeoutInterval = 10
                let page = try cursor.page(await http.json(query), today: today, limit: limit)
                if offset == 0 && page.shows.isEmpty { throw MediaError.unexpectedData }
                return page
            } catch {
                try Task.checkCancellation()
                // A fallback list has a different order. Never mix it into a live ranking.
                guard offset == 0 else { throw error }
                return try await catalogSlice(from: .heat(0), today: today)
            }
        case .heat(let offset):
            let page = try await search(SearchOptions(sort: .heat), offset: offset, limit: 20)
            return MacCatalogPage(shows: page.items, next: page.next.map(MacCatalogCursor.heat) ?? .end)
        case .end: return MacCatalogPage(shows: [], next: .end)
        }
        var query = try request("/v0/subjects", parameters: parameters)
        if cursor.offset == 0 { query.cachePolicy = .reloadIgnoringLocalCacheData }
        query.timeoutInterval = 12
        return try cursor.page(await http.json(query), today: today, limit: limit)
    }
}
#endif
