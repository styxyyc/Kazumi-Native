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
        try read.move(IndexSet(integer: 2), 0)
        XCTAssertEqual(RuleStore(file: file).rules.first?.id, copy.id)
        try read.remove(copy.id)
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
