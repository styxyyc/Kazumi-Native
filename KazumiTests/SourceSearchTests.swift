#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

private actor CatalogQueryProbe: RuleTransport {
    let routing = CatalogRouting()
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
        if rule.name == "失败源" && routing.route == .system { throw URLError(.cannotConnectToHost) }
        if rule.name == "无匹配" || (rule.name == "乙" && word == "译名") {
            return Data("<html><body></body></html>".utf8)
        }
        if word == "备用名" && number == 2 { throw MediaError.status(503) }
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

    func testProxySettingsDistinguishConfigurationFromPolicyRejections() {
        let blocked = NetworkFailure(.policy, proxy: true)
        XCTAssertTrue(blocked.offersProxySettings(for: .invalid))
        XCTAssertFalse(blocked.offersProxySettings(for: .system))
        XCTAssertTrue(NetworkFailure.http(407).offersProxySettings(for: .system))
        XCTAssertFalse(NetworkFailure.http(403).offersProxySettings(for: .system))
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
        XCTAssertTrue(search.offersProxySettings(for: .system))
        XCTAssertEqual(search.missing.count, 2)
        XCTAssertTrue(search.matches.allSatisfy { $0.hits.count == 1 })
        search.cancel()
        let proxy = try CatalogProxy(kind: .http, host: "proxy.example.org", port: 8080)
        probe.routing.select(.proxy(proxy))
        search.open("不应发送的编辑内容", providers: providers, transport: probe)
        XCTAssertFalse(search.running)
        XCTAssertEqual(search.query, "原片名")
        search.retry(only: "失败源", transport: probe)
        try await waitFor { !search.running }
        let second = await probe.stats()
        var expected = first.1
        expected["失败源"] = ["原片名", "原片名"]
        XCTAssertEqual(second.1, expected)
        XCTAssertTrue(search.failed.isEmpty)
        XCTAssertFalse(search.offersProxySettings(for: .proxy(proxy)))
        XCTAssertEqual(search.matches.map(\.id), ["甲", "乙", "失败源", "丙", "丁"])
    }

    func testChangeTitleOnlyForAnEmptySource() async throws {
        let probe = CatalogQueryProbe()
        let providers = try ["甲", "乙", "丙"].map(PlaybackFixture.makeRule)
        let search = SourceSearch()
        search.open("译名", providers: providers, transport: probe)
        try await waitFor { !search.running }
        XCTAssertEqual(search.missing.map(\.id), ["乙"])
        XCTAssertTrue(search.failed.isEmpty)
        let existing = search.matches.map(\.hits)
        search.search("  ", only: "乙", transport: probe)
        search.search("原名", only: "甲", transport: probe)
        XCTAssertFalse(search.running)
        search.search(" 原名 ", only: "乙", transport: probe)
        try await waitFor { !search.running }
        let calls = await probe.stats().1
        XCTAssertEqual(calls, ["甲": ["译名"], "乙": ["译名", "原名"], "丙": ["译名"]])
        XCTAssertEqual(search.query, "译名")
        XCTAssertEqual(search.matches.map(\.id), ["甲", "乙", "丙"])
        XCTAssertEqual(search.matches.filter { $0.id != "乙" }.map(\.hits), existing)
        XCTAssertEqual(search.matches.first { $0.id == "乙" }?.hits.first?.title, "原名")

        search.search("新片名", providers: providers, transport: probe)
        try await waitFor { !search.running }
        let updated = await probe.stats().1
        XCTAssertEqual(updated["乙"], ["译名", "原名", "新片名"])
        XCTAssertTrue(search.matches.allSatisfy { $0.keyword == "新片名" })
    }

    func testChangedTitleSurvivesRetryAndResume() async throws {
        let probe = CatalogQueryProbe()
        let search = SourceSearch()
        search.open("译名", providers: try ["甲", "乙"].map(PlaybackFixture.makeRule), transport: probe)
        try await waitFor { !search.running }
        search.search("备用名", only: "乙", transport: probe)
        try await waitFor { !search.running }
        XCTAssertEqual(search.failed.map(\.id), ["乙"])
        XCTAssertFalse(search.offersProxySettings(for: .system)) // HTTP 503
        search.retry(only: "乙", transport: probe)
        search.cancel()
        XCTAssertEqual(search.pending.map(\.keyword), ["备用名"])
        search.resume(transport: probe)
        try await waitFor { !search.running }
        let calls = await probe.stats().1
        XCTAssertEqual(calls, ["甲": ["译名"], "乙": ["译名", "备用名", "备用名"]])
        XCTAssertEqual(search.matches.last?.hits.first?.title, "备用名")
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
