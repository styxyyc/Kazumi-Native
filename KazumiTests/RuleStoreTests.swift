import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

@MainActor
final class RuleStoreTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString, isDirectory: true)
    private var file: URL { folder.appending(path: "rules.json") }

    private func make(
        _ name: String = "练习", host: String = "rules.example.org", version: String = "1.0"
    ) throws -> SourceRule {
        let value = RuleExample.json.replacingOccurrences(of: "本地练习", with: name)
            .replacingOccurrences(of: "video.example.invalid", with: host)
            .replacingOccurrences(of: "1.0", with: version)
        return try XCTUnwrap(SourceRule.importing(value).first)
    }

    #if os(iOS)
    func testBundledPicksInstallOnlyMissingRules() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let picks = try BundledRulePick.load()
        let first = try XCTUnwrap(picks.first)
        let second = try XCTUnwrap(picks.dropFirst().first)
        let existing = try make(first.rule.name)
        let store = RuleStore(file: file)
        try store.install([existing], sources: [existing.id: .gitCode])
        try store.enable(existing.id, false)

        XCTAssertEqual(try store.installPicks([first, second, second]), 1)
        XCTAssertEqual(try store.installPicks([first, second]), 0)
        let reopened = RuleStore(file: file)
        XCTAssertEqual(reopened.rules.map(\.rule), [existing, second.rule])
        XCTAssertEqual(reopened.rules.first?.repositorySource, .gitCode)
        XCTAssertEqual(reopened.rules.last?.origin, .local)
        XCTAssertEqual(reopened.enabled, [second.rule])
    }

    func testStandbyRespectsNetworkAndPowerAndPersistsIndependently() throws {
        let domain = "standby-" + folder.lastPathComponent
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = RuleStore(file: file, defaults: defaults)
        XCTAssertEqual(store.standbyPolicy, .unmetered)
        XCTAssertTrue(store.standbyPolicy.permits(.unmetered, lowPower: false, thermal: .fair))
        XCTAssertFalse(store.standbyPolicy.permits(.metered, lowPower: false, thermal: .nominal))
        store.standbyPolicy = .all
        XCTAssertTrue(store.standbyPolicy.permits(.metered, lowPower: false, thermal: .nominal))
        XCTAssertFalse(store.standbyPolicy.permits(.unavailable, lowPower: false, thermal: .nominal))
        XCTAssertFalse(store.standbyPolicy.permits(.unmetered, lowPower: true, thermal: .nominal))
        XCTAssertFalse(store.standbyPolicy.permits(.unmetered, lowPower: false, thermal: .serious))
        XCTAssertEqual(RuleStore(file: file, defaults: defaults).standbyPolicy, .all)
        store.standbyPolicy = .off
        let after = RuleStore(file: file, defaults: defaults)
        XCTAssertTrue(after.automaticMatching)
        XCTAssertFalse(after.standbyPolicy.permits(.unmetered, lowPower: false, thermal: .nominal))
    }
    #endif
    func testConfirmedFileKeepsActualSourceAndRestoreFollowsVersion() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let initial = try make()
        let newer = try make(version: "2.0")
        let index = try RuleCatalogIndex(data: Data(#"[{"name":"练习","version":"2.0"}]"#.utf8))
        let item = try XCTUnwrap(index.rules.first)
        let store = RuleStore(file: file)
        try store.install([initial], sources: [initial.id: .ghFast])
        XCTAssertThrowsError(
            try CatalogInstaller.installPreview(
                newer, source: .gitCode, item: item, origin: .official,
                expected: nil, store: store))
        XCTAssertEqual(store.rules.first?.repositorySource, .ghFast)
        try CatalogInstaller.installPreview(
            newer, source: .gitCode, item: item, origin: .official, expected: store.rules.first?.revision, store: store)
        try store.install([newer])
        let reopened = RuleStore(file: file)
        XCTAssertEqual(reopened.rules.first?.origin, .official)
        XCTAssertEqual(reopened.rules.first?.repositorySource, .gitCode)
        try reopened.restore(initial.id)
        XCTAssertEqual(reopened.rules.first?.rule, initial)
        XCTAssertEqual(reopened.rules.first?.repositorySource, .ghFast)
    }

    func testLegacyOnlyRecognizesOfficialEndpointsAndRejectsStaleOrigin() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let initial = try make()
        let unknown = try make("旧规则")
        let legacy = try JSONEncoder().encode([
            InstalledRule(rule: initial, enabled: true, repositorySource: .ghProxy),
            InstalledRule(rule: unknown, enabled: true),
        ])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try legacy.write(to: file)
        let store = RuleStore(file: file)
        XCTAssertEqual(try Data(contentsOf: file), legacy)
        XCTAssertEqual(store.rules.map(\.origin), [.official, nil])
        let index = try RuleCatalogIndex(
            data: Data(#"[{"name":"练习","version":"2.0"},{"name":"旧规则","version":"2.0"}]"#.utf8))
        let plan = CatalogPlan(.update, from: index.rules, base: try RuleRepository().base, installed: store.rules)
        XCTAssertEqual(plan.items.map(\.id), [initial.id])
        XCTAssertEqual(plan.reviewCount, 1)

        // Same bytes, different owner by the time the preview is confirmed.
        try store.install([make(version: "1.1")], replacing: initial.id)
        try store.install([initial])
        XCTAssertEqual(store.rules[0].origin, .local)
        XCTAssertThrowsError(
            try CatalogInstaller.installPreview(
                make(version: "2.0"), source: .raw, item: plan.items[0], origin: plan.origin,
                expected: plan.previous[initial.id], store: store))
        XCTAssertEqual(store.rules[0].rule, initial)
    }

    func testUnreadableRepositoryBookmarksPreserveOriginalDataOnAdd() throws {
        let domain = "bookmarks-" + folder.lastPathComponent
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let key = "ruleRepositoryBookmarks"
        let truncated = Data(#"[{"url":"https://catalog.example.org/old","name":"原仓库"}"#.utf8)
        defaults.set(truncated, forKey: key)
        let bookmarks = RuleBookmarks(defaults: defaults)
        XCTAssertThrowsError(try bookmarks.remember("https://catalog.example.org/new", name: "新仓库")) { error in
            XCTAssertTrue(readableError(error).contains("无法读取"))
        }
        XCTAssertEqual(defaults.data(forKey: key), truncated)
        XCTAssertTrue(bookmarks.entries.isEmpty)
    }

    func testRepositoryBookmarksKeepSelectionAndInstalledRulesIndependent() throws {
        let domain = "bookmarks-" + folder.lastPathComponent
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "catalog.example.org"
        let host = try XCTUnwrap(components.url)
        let old = host.appendingPathComponent("Rules")
        let other = host.appendingPathComponent("rules")
        defaults.set(old.absoluteString, forKey: "ruleRepository")
        let store = RuleStore(file: file, defaults: defaults)
        let list = store.bookmarks
        XCTAssertTrue(list.entries.isEmpty)
        let owner = try XCTUnwrap(list.origin(for: old.absoluteString))
        XCTAssertEqual(list.label(owner), components.host)
        try store.install([make()], origin: owner)
        let installed = try Data(contentsOf: file)

        try list.remember(old.absoluteString, name: "练习")
        XCTAssertThrowsError(try list.remember(old.absoluteString + "/", name: "重复"))
        XCTAssertThrowsError(try list.remember(other.absoluteString + "?page=2", name: "带参数"))
        try list.remember(other.absoluteString, name: "练习")
        XCTAssertTrue(defaults.string(forKey: "ruleRepository") == old.absoluteString)
        let second = try XCTUnwrap(list.entries.last)
        XCTAssertTrue(list.label(owner).hasPrefix("练习 · catalog.example.org · "))
        XCTAssertNotEqual(list.label(owner), list.label(second.id))
        list.select(second)

        let reopened = RuleStore(file: file, defaults: defaults)
        let saved = reopened.bookmarks
        XCTAssertEqual(saved.entries.count, 2)
        XCTAssertTrue(defaults.string(forKey: "ruleRepository") == other.absoluteString)
        try saved.rename(second, to: "备选")
        XCTAssertTrue(saved.label(second.id).contains("备选"))
        try saved.remove(second)
        XCTAssertTrue(defaults.string(forKey: "ruleRepository") == other.absoluteString)
        XCTAssertTrue(saved.label(second.id).hasPrefix("catalog.example.org · "))
        XCTAssertEqual(saved.entries.map(\.id), [owner])
        XCTAssertEqual(try Data(contentsOf: file), installed)
        let index = try RuleCatalogIndex(data: Data(#"[{"name":"练习","version":"2.0"}]"#.utf8))
        XCTAssertEqual(CatalogPlan(.update, from: index.rules, base: other, installed: reopened.rules).reviewCount, 1)
        XCTAssertEqual(CatalogPlan(.update, from: index.rules, base: old, installed: reopened.rules).items.count, 1)
        saved.select(.official)
        XCTAssertEqual(defaults.string(forKey: "ruleRepository"), "")
        XCTAssertTrue(saved.label(second.id).hasPrefix("自选仓库 · "))
    }

    func testInstallRestoreAndCopy() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RuleStore(file: file)
        let initial = try make()
        let sample = try make("示例", host: "test.invalid")
        try store.install([initial, sample])
        XCTAssertEqual(store.enabled, [initial])
        XCTAssertThrowsError(try store.enable(sample.id, true))
        try store.enable(initial.id, false)
        let newer = try make(version: "1.1")
        try store.install([newer], replacing: initial.id)
        XCTAssertTrue(store.enabled.isEmpty)
        let read = RuleStore(file: file)
        XCTAssertEqual(read.rules.first?.previous, initial)
        try read.restore(initial.id)
        XCTAssertEqual(read.rules.first?.rule, initial)
        XCTAssertEqual(read.rules.first?.previous, newer)
        try read.enable(initial.id, true)
        try read.install([newer])
        XCTAssertEqual(read.enabled, [newer])
        let changed = try make(host: "next.example.org", version: "2")
        try read.install([changed], replacing: initial.id)
        XCTAssertTrue(read.enabled.isEmpty)
        try read.restore(initial.id)
        let copy = try make("另一份")
        try read.install([copy], replacing: initial.id)
        XCTAssertEqual(read.rules.map(\.id), [initial.id, sample.id, copy.id])
        XCTAssertThrowsError(try read.install([copy], replacing: initial.id))
        XCTAssertEqual(read.rules.first?.rule, newer)
        try read.enable(initial.id, true)
        try read.move(IndexSet(integer: 2), 0)
        XCTAssertEqual(read.enabled, [copy, newer])
        XCTAssertEqual(RuleStore(file: file).enabled, [copy, newer])
        try read.remove(copy.id)
        XCTAssertEqual(read.enabled, [newer])
        XCTAssertFalse(read.rules.contains { $0.id == copy.id })
    }

    func testUnreadableRulesArePreserved() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let invalid = Data("corrupted fixture".utf8)
        try invalid.write(to: file)
        let store = RuleStore(file: file)
        XCTAssertNotNil(store.loadError)
        XCTAssertThrowsError(try store.install([make()]))
        XCTAssertEqual(try Data(contentsOf: file), invalid)
        try store.recover()
        let path = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        XCTAssertEqual(try Data(contentsOf: path), invalid)
        try store.install([make()])
        XCTAssertEqual(RuleStore(file: file).enabled.count, 1)
    }
}
