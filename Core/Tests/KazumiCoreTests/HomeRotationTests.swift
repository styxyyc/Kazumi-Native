import Foundation
import Testing
@testable import KazumiCore

@Test func featuredInterleavesAndRotatesWithoutLosingSeasonDetails() throws {
    let image = try #require(URL(string: "https://example.org/cover"))
    let shows = (1...60).map { Show(id: $0, title: "作品 \($0)", image: image) }
    var enriched = shows[0]
    enriched.summary = "当季简介"
    func covers(_ number: Int) -> [Show] {
        HomeRotation(batch: number).featured(
            trends: Array(shows.prefix(24)), season: [enriched] + Array(shows[24..<48]),
            ranking: Array(shows.suffix(12)))
    }
    #expect(covers(0).map(\.id) == [1, 49, 2, 25, 50, 3])
    #expect(covers(0).first?.summary == enriched.summary)
    #expect(covers(1).count == 6)
    #expect(Set(covers(0).map(\.id)).isDisjoint(with: covers(1).map(\.id)))
    #expect(Set((0..<10).flatMap(covers).map(\.id)) == Set(shows.map(\.id)))
    #expect(covers(1) == covers(1))

    let small = [shows[1], shows[1], Show(id: 7, title: "无图"), shows[3]]
    let result = HomeRotation(batch: Int.max).featured(trends: [], season: small, ranking: [])
    #expect(result.map(\.id) == [4, 2])
    #expect(HomeRotation(batch: 1).featured(trends: [], season: [], ranking: []).isEmpty)
}

@Test func rotatingShelvesKeepMembershipAndBringTheTailIntoView() {
    let titles = (1...48).map { Show(id: $0, title: "番剧 \($0)") }
    let seen = Set([1, 2, 3])
    let ordered = HomeRotation(batch: 0).preview(titles, avoiding: seen)
    #expect(ordered.suffix(3).map(\.id) == [1, 2, 3])
    #expect(HomeRotation(batch: 1).preview(titles, avoiding: seen).first?.id == 10)
    let rotation = (0..<8).flatMap { HomeRotation(batch: $0).preview(titles, avoiding: []).prefix(6) }
    #expect(rotation == titles)
    for count in 0...48 {
        let row = Array(titles.prefix(count))
        let a = HomeRotation(batch: 0).preview(row + row, avoiding: [])
        let b = HomeRotation(batch: 1).preview(row, avoiding: [])
        #expect(a == row)
        #expect(Set(a) == Set(b))
        if count > 1 { #expect(a.first != b.first) }
    }
}
