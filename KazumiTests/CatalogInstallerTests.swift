import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

private actor SampleCatalog: RuleCatalogProviding {
    nonisolated let base: URL
    let index: RuleCatalogIndex
    let errors: Set<Int>
    let newHost: Set<Int>
    let mismatched: Set<Int>
    let slowAfter: Int?
    private(set) var visited: [Int] = []
    private(set) var active = 0
    private(set) var peak = 0

    init(
        count: Int = 14, version: String = "1.0", errors: Set<Int> = [], changed: Set<Int> = [],
        mismatch: Set<Int> = [], slowAfter: Int? = nil,
        base: URL = URL(string: "https://catalog.example.org/test")!
    ) throws {
        self.base = base
        let descriptions = (0..<count).map { ["name": "r\($0)", "version": version] }
        index = try RuleCatalogIndex(data: JSONEncoder().encode(descriptions))
        self.errors = errors
        self.newHost = changed
        self.mismatched = mismatch
        self.slowAfter = slowAfter
    }

    func catalog() -> RuleCatalogIndex { index }

    func download(_ item: CatalogRule) async throws -> SourceRule {
        guard let i = Int(item.name.dropFirst()) else { throw MediaError.unexpectedData }
        visited.append(i)
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        if let slowAfter, i >= slowAfter {
            try await Task.sleep(for: .seconds(12))
        }
        try await Task.sleep(for: .milliseconds(13 * (3 - i % 3)))
        if errors.contains(i) { throw MediaError.status(503) }
        let host = newHost.contains(i) ? "changed.example.org" : "old.example.org"
        let json = RuleExample.json.replacingOccurrences(of: "本地练习", with: item.name)
            .replacingOccurrences(of: "video.example.invalid", with: host)
            .replacingOccurrences(of: "1.0", with: mismatched.contains(i) ? "0.1" : item.version)
        guard let rule = try SourceRule.importing(json).first else { throw MediaError.unexpectedData }
        return rule
    }
}

@MainActor
final class CatalogInstallerTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString, isDirectory: true)
    private var file: URL { folder.appending(path: "rules.json") }
    private func clean() { try? FileManager.default.removeItem(at: folder) }

    private func run(
        _ kind: CatalogPlan.Kind, _ source: SampleCatalog, store: RuleStore
    ) async throws -> CatalogResult {
        let installer = CatalogInstaller()
        let plan = CatalogPlan(kind, from: source.index.rules, base: source.base, installed: store.rules)
        let task = try XCTUnwrap(installer.run(plan, repository: source, store: store))
        XCTAssertTrue(installer.busy)
        XCTAssertNil(installer.run(plan, repository: source, store: store))
        await task.value
        XCTAssertFalse(installer.busy)
        XCTAssertTrue(installer.downloading.isEmpty)
        return try XCTUnwrap(installer.result)
    }

    func testMixedResultsPreserveOrderAndLimitConcurrency() async throws {
        defer { clean() }
        let original = try SampleCatalog(errors: [1], mismatch: [4])
        let store = RuleStore(file: file)
        let report = try await run(.install, original, store: store)
        let peak = await original.peak
        XCTAssertEqual(peak, 3)
        XCTAssertEqual(report.installed, 12)
        XCTAssertEqual(Set(report.failed.keys), ["r1", "r4"])
        XCTAssertEqual(report.remaining, 0)
        XCTAssertEqual(store.enabled.map(\.name), (0..<14).filter { ![1, 4].contains($0) }.map { "r\($0)" })
        let working = try SampleCatalog()
        let retry = try await run(.retry, working, store: store)
        XCTAssertEqual(retry.installed, 2)
        XCTAssertEqual(retry.skipped, 12)
        let visited = await working.visited
        XCTAssertEqual(Set(visited), [1, 4])
        XCTAssertEqual(RuleStore(file: file).enabled.count, 14)
        let unnecessary = CatalogPlan(
            .update, from: working.index.rules, base: working.base, installed: store.rules)
        XCTAssertTrue(unnecessary.items.isEmpty)
    }

    func testSelectedRulesKeepCatalogOrderAndRecheckEligibility() async throws {
        defer { clean() }
        let store = RuleStore(file: file)
        let source = try SampleCatalog(count: 4)
        let installer = CatalogInstaller()
        let empty = CatalogPlan(
            .install, from: source.index.rules, base: source.base, installed: store.rules, selectedIDs: [])
        XCTAssertNil(installer.run(empty, repository: source, store: store))

        let plan = CatalogPlan(
            .install, from: source.index.rules, base: source.base, installed: store.rules, selectedIDs: ["r3", "r1"])
        XCTAssertEqual(plan.items.map(\.id), ["r1", "r3"])
        XCTAssertEqual(plan.skipped, 0)
        let task = try XCTUnwrap(installer.run(plan, repository: source, store: store))
        await task.value
        let visited = await source.visited
        XCTAssertEqual(visited.sorted(), [1, 3])
        XCTAssertEqual(store.rules.map(\.id), ["r1", "r3"])

        try store.install(SourceRule.importing(RuleExample.json.replacingOccurrences(of: "本地练习", with: "r0")))
        let next = try SampleCatalog(count: 4, version: "2.0")
        let update = CatalogPlan(
            .update, from: next.index.rules, base: next.base, installed: store.rules, selectedIDs: ["r3", "r2", "r0"])
        XCTAssertEqual(update.reviewCount, 1)
        XCTAssertEqual(update.items.map(\.id), ["r3"])
    }

    func testOnlyNewerVersionsAndChangedHostsStayOff() async throws {
        defer { clean() }
        let store = RuleStore(file: file)
        let first = try SampleCatalog(count: 3, version: "1.9")
        _ = try await run(.install, first, store: store)
        try store.enable("r0", false)
        let next = try SampleCatalog(count: 4, version: "1.10", changed: [1])
        let result = try await run(.update, next, store: store)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(result.installed, 3)
        XCTAssertEqual(result.paused, ["r0", "r1"])
        XCTAssertEqual(store.enabled.map(\.id), ["r2"])
        XCTAssertEqual(store.rules.map(\.rule.version), ["1.10", "1.10", "1.10"])
        XCTAssertNotNil(store.rules.first?.previous)
        let downgrade = CatalogPlan(.update, from: first.index.rules, base: first.base, installed: store.rules)
        XCTAssertTrue(downgrade.items.isEmpty)
        try store.restore("r1")
        XCTAssertEqual(store.rules[1].rule.version, "1.9")
        XCTAssertFalse(store.rules[1].enabled)
        let added = try await run(.install, next, store: store)
        XCTAssertEqual(added.installed, 1)
        XCTAssertEqual(store.rules.map(\.id), ["r0", "r1", "r2", "r3"])
        XCTAssertEqual(store.rules[1].rule.version, "1.9")
    }

    func testOtherRepositoryAndLocalEditRequireReviewUntilConfirmed() async throws {
        defer { clean() }
        let first = try SampleCatalog(count: 2, base: URL(string: "https://catalog.example.org/Test/")!)
        let store = RuleStore(file: file)
        _ = try await run(.install, first, store: store)
        try store.enable("r0", false)
        let edit = try SourceRule.importing(RuleExample.json.replacingOccurrences(of: "本地练习", with: "r1"))
        try store.install(edit, replacing: "r1")

        let second = try SampleCatalog(count: 3)
        _ = try await run(.install, second, store: store)
        let next = try SampleCatalog(count: 3, version: "2.0")
        let oldOrigin = RuleOrigin(repository: first.base)
        let newOrigin = RuleOrigin(repository: next.base)
        XCTAssertNotEqual(oldOrigin, newOrigin)
        XCTAssertEqual(newOrigin, RuleOrigin(repository: URL(string: "https://CATALOG.example.org:443/test/")!))
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("catalog.example.org"))
        let reopened = RuleStore(file: file)
        XCTAssertEqual(reopened.rules.map(\.origin), [oldOrigin, .local, newOrigin])
        let retry = CatalogPlan(.retry, from: next.index.rules, base: next.base, installed: reopened.rules)
        XCTAssertEqual(retry.reviewCount, 2)
        XCTAssertEqual(retry.items.map(\.id), ["r2"])
        let report = try await run(.update, next, store: reopened)
        let requests = await next.visited
        XCTAssertEqual(requests, [2])
        XCTAssertEqual(report.installed, 1)
        XCTAssertEqual(reopened.rules[1].rule, edit.first)

        let item = try XCTUnwrap(next.index.rules.first)
        let existing = reopened.rules[0].revision
        let replacement = try await next.download(item)
        try CatalogInstaller.installPreview(
            replacement, source: nil, item: item, origin: newOrigin, expected: existing, store: reopened)
        let restored = RuleStore(file: file)
        XCTAssertEqual(restored.rules[0].origin, newOrigin)
        XCTAssertEqual(restored.rules[0].rule, replacement)
        XCTAssertFalse(restored.rules[0].enabled)
        try restored.restore(item.id)
        XCTAssertEqual(restored.rules[0].revision, existing)
        XCTAssertFalse(restored.rules[0].enabled)
    }

    func testSingleSuccessfulInstallDoesNotMoveRowsForAResultBanner() async throws {
        defer { clean() }
        let store = RuleStore(file: file)
        let source = try SampleCatalog(count: 1)
        let installer = CatalogInstaller()
        let plan = CatalogPlan(.install, from: source.index.rules, base: source.base, installed: [], single: true)
        let job = try XCTUnwrap(installer.run(plan, repository: source, store: store))
        await job.value
        XCTAssertEqual(installer.result?.installed, 1)
        XCTAssertEqual(installer.result?.displaySummary, false)
        let second = try SampleCatalog(count: 1, version: "2.1", changed: [0])
        let update = CatalogPlan(
            .update, from: second.index.rules, base: second.base, installed: store.rules, single: true)
        let updateJob = try XCTUnwrap(installer.run(update, repository: second, store: store))
        await updateJob.value
        XCTAssertEqual(installer.result?.displaySummary, true)
        XCTAssertEqual(installer.result?.paused, ["r0"])
        XCTAssertEqual(RuleStore(file: file).rules.first?.rule.version, "2.1")
    }

    func testCancelStopsTheQueueAndKeepsExactlyCompletedGroups() async throws {
        defer { clean() }
        let store = RuleStore(file: file)
        let source = try SampleCatalog(slowAfter: 3)
        let installer = CatalogInstaller()
        let plan = CatalogPlan(.install, from: source.index.rules, base: source.base, installed: [])
        let task = try XCTUnwrap(installer.run(plan, repository: source, store: store))
        let deadline = Date().addingTimeInterval(5)
        while await source.visited.count < 6, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        installer.cancel()
        await task.value
        let persisted = RuleStore(file: file)
        XCTAssertEqual(persisted.rules.map(\.id), ["r0", "r1", "r2"])
        XCTAssertEqual(installer.result?.installed, 3)
        XCTAssertEqual(installer.result?.remaining, 11)
        XCTAssertEqual(installer.result?.failed.count, 0)
        XCTAssertFalse(installer.busy)
        let started = await source.visited
        XCTAssertEqual(Set(started), [0, 1, 2, 3, 4, 5])
        let inFlight = await source.active
        XCTAssertEqual(inFlight, 0)
    }

    func testLocalChangesWinAndWrongRootNeverStarts() async throws {
        defer { clean() }
        let store = RuleStore(file: file)
        let source = try SampleCatalog(count: 2)
        let installer = CatalogInstaller()
        let invalid = CatalogPlan(
            .install, from: source.index.rules, base: source.base.appending(path: "other"), installed: [])
        XCTAssertNil(installer.run(invalid, repository: source, store: store))
        let plan = CatalogPlan(.install, from: source.index.rules, base: source.base, installed: [])
        let accepted = try XCTUnwrap(installer.run(plan, repository: source, store: store))
        let raw = RuleExample.json.replacingOccurrences(of: "本地练习", with: "r0")
            .replacingOccurrences(of: "1.0", with: "9.0")
        try store.install(SourceRule.importing(raw))
        await accepted.value
        XCTAssertEqual(installer.result?.skipped, 1)
        XCTAssertEqual(installer.result?.installed, 1)
        XCTAssertEqual(store.rules.map(\.rule.version), ["9.0", "1.0"])
    }

    func testHandoverBeforeConfirmationUsesCurrentNetworkAndOldBatchCannotCommit() async throws {
        defer { clean() }
        let router = CatalogRouting()
        let installer = CatalogInstaller(routing: router)
        let store = RuleStore(file: file)
        let repo = try SampleCatalog(count: 2)
        let plan = CatalogPlan(.install, from: repo.index.rules, base: repo.base, installed: [])
        router.resetHealth()
        let first = try XCTUnwrap(installer.run(plan, repository: repo, store: store))
        router.resetHealth()
        await first.value
        XCTAssertEqual(installer.result?.remaining, 2)
        XCTAssertEqual(installer.result?.networkChanged, true)
        XCTAssertTrue(store.rules.isEmpty)
        let next = try XCTUnwrap(installer.run(plan, repository: repo, store: store))
        await next.value
        XCTAssertEqual(installer.result?.installed, 2)
        XCTAssertEqual(installer.result?.networkChanged, false)
    }
}
