import Foundation
import XCTest
@testable import Kazumi

final class CacheFilesTests: XCTestCase {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func create(_ name: String, _ size: Int, time: Double = 100) throws -> URL {
        let path = directory.appendingPathComponent(name)
        try Data(repeating: 1, count: size).write(to: path)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: path.path)
        return path
    }

    @MainActor func testDiskUsageRefreshAfterClearingHTTPResponses() async throws {
        // URLCache can still have SQLite connections open after the last read.
        // Keep its database in the test host's isolated cache until process exit.
        let http = LocalFiles.cache.appending(path: "ResponseTest", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: http, withIntermediateDirectories: true)
        let cache = URLCache(memoryCapacity: 6 << 20, diskCapacity: 24 << 20, directory: http)
        defer { cache.removeAllCachedResponses() }
        let data = Data(repeating: 7, count: 128 << 10)
        let root = try XCTUnwrap(URL(string: "https://example.invalid/poster")).appending(path: UUID().uuidString)
        for index in 0..<24 {
            let url = root.appending(path: String(index))
            let response = try XCTUnwrap(
                HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                    headerFields: ["Cache-Control": "max-age=7200", "Content-Length": String(data.count)]))
            let entry = CachedURLResponse(response: response, data: data, storagePolicy: .allowed)
            cache.storeCachedResponse(entry, for: URLRequest(url: url))
        }
        let request = URLRequest(url: root.appending(path: "0"))
        XCTAssertEqual(cache.cachedResponse(for: request)?.data, data)
        for _ in 0..<50 {
            if cache.currentDiskUsage >= data.count * 24 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let before = cache.currentDiskUsage
        XCTAssertGreaterThanOrEqual(before, data.count * 24)
        await cache.clearAndAwaitDiskUsage()
        XCTAssertEqual(cache.diskCapacity, 24 << 20)
        XCTAssertEqual(cache.memoryCapacity, 6 << 20)
        for index in 0..<24 {
            XCTAssertNil(cache.cachedResponse(for: URLRequest(url: root.appending(path: String(index)))))
        }
        XCTAssertLessThan(cache.currentDiskUsage, before)
        let updated = Data([11, 24, 63])
        let response = try XCTUnwrap(
            HTTPURLResponse(
                url: root.appending(path: "0"), statusCode: 200,
                httpVersion: "HTTP/1.1", headerFields: ["Cache-Control": "max-age=7200"]))
        cache.storeCachedResponse(CachedURLResponse(response: response, data: updated), for: request)
        XCTAssertEqual(cache.cachedResponse(for: request)?.data, updated)
    }

    func testByteLimitAndDuplicateWritesKeepNewestEntry() throws {
        var cache = CacheFiles(folder: directory, suffix: "jpg", count: 100, bytes: 300)
        let first = try create("1.jpg", 100)
        cache.didStore(first)
        let second = try create("2.jpg", 100, time: 110)
        cache.didStore(second)
        let third = try create("3.jpg", 99, time: 120)
        cache.didStore(third)
        XCTAssertEqual(try cache.usage(), 299)
        // Protect the newest write even if the system clock moves back.
        let latest = try create("4.jpg", 50, time: 80)
        cache.didStore(latest)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: latest.path))
        XCTAssertEqual(try cache.usage(), 249)
        cache.didStore(try create("3.jpg", 300))
        XCTAssertEqual(try cache.usage(), 300)
        XCTAssertTrue(FileManager.default.fileExists(atPath: third.path))
        cache.didStore(try create("large.jpg", 301))
        XCTAssertEqual(try cache.usage(), 300)
        XCTAssertTrue(FileManager.default.fileExists(atPath: third.path))
    }

    func testCountLimitReopensAnExistingDirectoryAndClearsSearchOnly() throws {
        let first = try create("query-1.json", 50)
        let second = try create("query-2.json", 15, time: 200)
        let detail = try create("show-1.json", 11, time: 300)
        var cache = CacheFiles(folder: directory, suffix: "json", count: 3, bytes: 1000)
        cache.didStore(try create("query-4.json", 77, time: 400))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: detail.path))
        XCTAssertEqual(try cache.usage(), 88)
        XCTAssertTrue(cache.clear(prefix: "query-"))
        XCTAssertEqual(try cache.usage(), 11)
        XCTAssertTrue(cache.clear())
        XCTAssertEqual(try cache.usage(), 0)
    }

    func testClearingNeverTraversesSubfoldersOrLinks() throws {
        let movie = try create("movie.mp4", 90)
        let image = try create("cache.jpg", 12)
        let fm = FileManager.default
        let link = directory.appendingPathComponent("linked.jpg")
        let sub = directory.appending(path: "other.jpg", directoryHint: .isDirectory)
        try fm.createSymbolicLink(at: link, withDestinationURL: movie)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let outside = try create("other.jpg/saved.jpg", 80)
        var cache = CacheFiles(folder: directory, suffix: "jpg", count: 2, bytes: 24)
        cache.didStore(outside)
        XCTAssertEqual(try cache.usage(), 12)
        XCTAssertTrue(cache.clear())
        XCTAssertFalse(fm.fileExists(atPath: image.path))
        XCTAssertTrue(fm.fileExists(atPath: outside.path))
        XCTAssertEqual(try Data(contentsOf: link).count, 90)
        XCTAssertEqual(try Data(contentsOf: movie).count, 90)
        let alias = directory.appending(path: "target", directoryHint: .isDirectory)
        try fm.createSymbolicLink(at: alias, withDestinationURL: sub)
        var redirected = CacheFiles(folder: alias, suffix: "jpg", count: 4, bytes: 100)
        XCTAssertFalse(redirected.clear())
        XCTAssertTrue(fm.fileExists(atPath: outside.path))
    }
}
