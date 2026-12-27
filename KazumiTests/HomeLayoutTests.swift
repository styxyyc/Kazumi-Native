import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

@MainActor
final class HomeLayoutTests: XCTestCase {
    func testRotationOnRelaunchRefreshAndDayChangeButNotShortVisits() throws {
        let suite = "Home-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let day = Calendar.current.startOfDay(for: Date())
        let preferences = HomePreferences(defaults: defaults)
        preferences.rotateIfNeeded(at: day)
        let initial = preferences.batch
        preferences.rotateIfNeeded(at: day.addingTimeInterval(1799))
        XCTAssertEqual(preferences.batch, initial)
        preferences.rotateIfNeeded(at: day.addingTimeInterval(1800))
        XCTAssertEqual(preferences.batch, initial + 1)
        preferences.rotateIfNeeded(at: day.addingTimeInterval(1801), force: true)
        XCTAssertEqual(preferences.batch, initial + 2)
        let restored = HomePreferences(defaults: defaults)
        restored.rotateIfNeeded(at: day.addingTimeInterval(1802))
        XCTAssertEqual(restored.batch, initial + 3)
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: day))
        restored.rotateIfNeeded(at: tomorrow.addingTimeInterval(-1))
        let late = restored.batch
        restored.rotateIfNeeded(at: tomorrow)
        XCTAssertEqual(restored.batch, late + 1)
        XCTAssertFalse(restored.customized)
    }

    func testRotationOnlyChangesPreviewsAndRespectsWeekday() throws {
        let day = Date()
        let today = BroadcastDay.today(day)
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: day))
        let shows = (1...48).map { Show(id: $0, title: "作品 \($0)") }
        let feed = DiscoveryItems(
            trends: shows, season: shows, ranking: shows,
            days: [
                BroadcastDay(id: today, shows: Array(shows.prefix(8))),
                BroadcastDay(id: BroadcastDay.today(tomorrow), shows: Array(shows.suffix(3))),
            ])
        var library = MediaLibrary()
        library.edit(shows[10]) {
            $0.favorite = true; $0.shelf = .watching
        }
        library.edit(shows[11]) {
            $0.favorite = true; $0.record(.init(episode: 1, elapsed: 12))
        }
        func home(_ batch: Int, at date: Date) -> HomeContent {
            HomeContent(
                visible: HomeShelf.allCases, feed: feed, library: library, highlights: .init(),
                batch: batch, day: date)
        }
        let first = home(0, at: day)
        let second = home(1, at: day)
        XCTAssertEqual(first.catalog, second.catalog)
        XCTAssertEqual(first.catalog[.ranking], shows)
        XCTAssertEqual(first.continuing.map(\.id), second.continuing.map(\.id))
        XCTAssertEqual(Set(first.previews.keys), [.today, .season, .popular, .ranking])
        for (shelf, items) in first.previews {
            XCTAssertNotEqual(items.first, second.previews[shelf]?.first)
            XCTAssertEqual(Set(items), Set(first.catalog[shelf] ?? []))
        }
        XCTAssertEqual(home(2, at: tomorrow).catalog[.today], Array(shows.suffix(3)))
        XCTAssertEqual(home(0, at: day).previews, first.previews)
    }

    func testMoveHideRestoreAndMigrate() throws {
        let suite = "Home-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "settings"
        defaults.set(
            Data(#"{"order":["season","season","missing","resume"],"hidden":["today","retired"]}"#.utf8),
            forKey: key)
        let original = HomePreferences(defaults: defaults, key: key)
        XCTAssertEqual(original.order.prefix(2), [.season, .resume])
        XCTAssertEqual(original.order.count, HomeShelf.allCases.count)
        XCTAssertEqual(original.hidden, [.today])
        original.setVisible(false, for: .showcase)
        original.move(from: IndexSet(integer: 0), to: 3)
        let restored = HomePreferences(defaults: defaults, key: key)
        XCTAssertEqual(restored.visible.first, .resume)
        XCTAssertEqual(restored.order[2], .season)
        XCTAssertFalse(restored.visible.contains(.showcase))
        XCTAssertEqual(restored.hidden, [.showcase, .today])
        for shelf in HomeShelf.allCases { restored.setVisible(false, for: shelf) }
        XCTAssertTrue(restored.visible.isEmpty)
        restored.reset()
        XCTAssertFalse(restored.customized)
        XCTAssertEqual(HomePreferences(defaults: defaults, key: key).visible, HomeShelf.allCases)
        defaults.set(Data("malformed".utf8), forKey: key)
        XCTAssertEqual(HomePreferences(defaults: defaults, key: key).visible, HomeShelf.allCases)
    }

    func testHomeKeepsLocalFilesAndCaptionsWithHiddenOnlineShelves() {
        var library = MediaLibrary()
        let local = Show(id: -22, title: "自己的视频")
        library.edit(local) {
            $0.files[1] = SavedFile(name: "own.mp4", displayName: "本地片段", bytes: 2096, downloaded: false)
        }
        let other = Show(id: 2, title: "已收藏")
        library.edit(other) { $0.favorite = true }
        let feed = DiscoveryItems(trends: [other], season: [other])
        let rows = HomeContent(
            visible: [.local, .resume, .favorites], feed: feed, library: library, highlights: HomeHighlights())
        XCTAssertEqual(rows.rows, [.local, .favorites])
        XCTAssertNil(rows.catalog[.popular])
        XCTAssertEqual(rows.catalog[.local], [local])
        XCTAssertEqual(rows.captions[.local]?[local.id], "1 集在本机")
        XCTAssertFalse(rows.rows.contains(where: \.usesCatalog))
        let none = HomeContent(visible: [], feed: feed, library: library, highlights: HomeHighlights())
        XCTAssertTrue(none.rows.isEmpty)
    }

    func testHomeReadsOnlyCachedDetailsForSuggestionsAndDates() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CatalogCache(root: directory)
        let sample = Show(id: 1, title: "公开作品", tags: ["轻松", "日常"], studio: "示例动画")
        let candidate = Show(id: 2, title: "同一制作", studio: "示例动画")
        let feed = DiscoveryItems(season: [sample, candidate])
        var library = MediaLibrary()
        library.edit(Show(id: 1, title: "简略条目")) {
            $0.favorite = true; $0.shelf = .watching
        }
        let day = try XCTUnwrap(
            Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 2, day: 3, hour: 12)))
        let unknown = await cache.homeHighlights(
            library: library, feed: feed, recent: true, suggestions: true, today: day)
        XCTAssertTrue(unknown.recent.isEmpty)
        XCTAssertTrue(unknown.suggestions.isEmpty)
        await cache.store(
            CachedDetail(show: sample, episodes: [Episode(id: 3, number: 7, date: "2026-02-03")], date: day))
        let results = await cache.homeHighlights(
            library: library, feed: feed, recent: true, suggestions: true, today: day)
        XCTAssertEqual(results.recent.first?.caption, "今日 · 第 7 集")
        XCTAssertEqual(results.suggestions.map(\.show), [candidate])
        XCTAssertTrue(library.entries[1]?.show.tags.isEmpty == true)
        let content = HomeContent(
            visible: [.recent, .suggestions, .favorites], feed: feed, library: library, highlights: results)
        XCTAssertEqual(content.rows, [.recent, .suggestions, .favorites])
        XCTAssertEqual(content.captions[.suggestions]?[2], "示例动画 制作")
        let hidden = await cache.homeHighlights(
            library: library, feed: feed, recent: false, suggestions: false, today: day)
        XCTAssertTrue(hidden.recent.isEmpty)
        XCTAssertTrue(hidden.suggestions.isEmpty)
    }
}
