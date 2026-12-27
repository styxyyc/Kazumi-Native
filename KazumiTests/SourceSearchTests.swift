#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

private actor CatalogQueryProbe: RuleTransport {
    private var count = 0
    private var peak = 0
    private var calls = [String: [String]]()

    func load(_ request: URLRequest, for rule: SourceRule) async throws -> Data {
        guard let url = request.url, url.host() == PlaybackFixture.host,
            let word = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "q" })?.value
        else { throw MediaError.badAddress }
        count += 1
        defer { count -= 1 }
        peak = max(peak, count)
        calls[rule.id, default: []].append(word)
        let number = calls[rule.id]?.count
        try await Task.sleep(for: .milliseconds(word == "旧词" ? 800 : 105))
        if rule.name == "失败源" && number == 1 { throw MediaError.status(503) }
        if rule.name == "无匹配" { return Data("<html><body></body></html>".utf8) }
        return Data(
            """
            <html><body>
            <article><a href="/show/42">\(word)</a></article>
            <article><a href="/show/42">相同地址</a></article>
            </body></html>
            """.utf8)
    }

    func stats() -> (Int, [String: [String]]) { (peak, calls) }
}

@MainActor
final class SourceSearchTests: XCTestCase {
    private func waitFor(_ check: () -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(10))
        while !check() && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(25)) }
        guard check() else { throw MediaError.message("查询未完成") }
    }

    func testReturningKeepsMatchesAndRetriesOnlyFailures() async throws {
        let probe = CatalogQueryProbe()
        let providers = try ["甲", "乙", "失败源", "丙", "无匹配", "甲", "丁"].map(PlaybackFixture.makeRule)
        let search = SourceSearch()
        search.open("原片名", providers: providers, transport: probe)
        try await waitFor { !search.running }
        let first = await probe.stats()
        XCTAssertEqual(first.0, 3)
        XCTAssertEqual(first.1.count, 6)
        XCTAssertEqual(search.results.count, 6)
        XCTAssertEqual(search.matches.map(\.id), ["甲", "乙", "丙", "丁"])
        XCTAssertEqual(search.failed.map(\.id), ["失败源"])
        XCTAssertEqual(search.missing.count, 2)
        XCTAssertTrue(search.matches.allSatisfy { $0.hits.count == 1 })
        search.cancel()
        search.open("不应发送的编辑内容", providers: providers, transport: probe)
        XCTAssertFalse(search.running)
        XCTAssertEqual(search.query, "原片名")
        search.retry(only: "失败源", transport: probe)
        try await waitFor { !search.running }
        let second = await probe.stats()
        XCTAssertEqual(second.1["失败源"], ["原片名", "原片名"])
        XCTAssertEqual(second.1["甲"], ["原片名"])
        XCTAssertTrue(search.failed.isEmpty)
        XCTAssertEqual(search.matches.map(\.id), ["甲", "乙", "失败源", "丙", "丁"])
    }

    func testCancelResumeAndReplaceSearch() async throws {
        let providers = try (0..<12).map { try PlaybackFixture.makeRule("来源\($0)") }
        let probe = CatalogQueryProbe()
        let search = SourceSearch()
        search.search("初次", providers: providers, transport: probe)
        try await waitFor { !search.matches.isEmpty }
        search.cancel()
        let first = search.matches.map(\.id)
        XCTAssertGreaterThan(search.pending.count, 0)
        XCTAssertFalse(search.running)
        search.resume(transport: probe)
        try await waitFor { !search.running }
        XCTAssertEqual(search.matches.count, 12)
        let stats = await probe.stats()
        XCTAssertTrue(first.allSatisfy { stats.1[$0] == ["初次"] })
        search.search("旧词", providers: providers, transport: probe)
        try await Task.sleep(for: .milliseconds(90))
        search.search("新词", providers: providers, transport: probe)
        try await waitFor { !search.running }
        XCTAssertEqual(search.query, "新词")
        XCTAssertEqual(search.matches.count, 12)
        XCTAssertTrue(search.matches.allSatisfy { $0.hits.first?.title == "新词" })
    }
}
#endif
