import Foundation
import KazumiCore
import XCTest
import UserNotifications
@testable import Kazumi

@MainActor
final class ServiceIntegrationTests: XCTestCase {
    func testShortcutRoutingAndDeferredNavigation() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let actions = ShortcutRequests()
        actions.send(.local)
        let model = AppModel(store: folder.appendingPathComponent("library.json"), shortcuts: actions)
        model.handleShortcut()
        XCTAssertEqual(model.tab, .library)
        XCTAssertEqual(model.libraryPath, [.storage])
        actions.send(.resume)
        model.handleShortcut()
        XCTAssertNotNil(model.notice)
        XCTAssertNil(model.playback)
        model.notice = nil
        let item = Show(id: 250, title: "林间", episodeCount: 6)
        model.library.edit(item) {
            $0.links[3] = URL(string: "https://example.org/3.mp4")
            $0.record(.init(episode: 3, elapsed: 120, duration: 600))
        }
        actions.send(.resume)
        model.handleShortcut()
        XCTAssertEqual(model.playback?.request.number, 3)
        let player = try XCTUnwrap(model.playback?.id)
        actions.send(.resume)
        model.handleShortcut()
        XCTAssertEqual(model.playback?.id, player)
        let resume = try XCTUnwrap(model.resumeRequest)

        // The selected weekday and quarter belong to the old ScheduleView identity.
        let previous = model.scheduleGeneration
        model.schedulePath = [.show(item)]
        actions.send(.todayWatching)
        let watching = try XCTUnwrap(actions.pending?.id)
        model.handleShortcut()
        XCTAssertEqual(model.playback?.id, player)
        XCTAssertEqual(model.resumeRequest, resume)
        XCTAssertEqual(actions.pending?.id, watching)
        model.playback = nil
        model.sheet = .settings
        model.handleShortcut()
        XCTAssertEqual(model.tab, .library)
        XCTAssertEqual(model.scheduleGeneration, previous)
        XCTAssertEqual(model.schedulePath, [.show(item)])
        XCTAssertEqual(actions.pending?.id, watching)
        model.sheet = nil
        model.handleShortcut()
        XCTAssertEqual(model.tab, .schedule)
        XCTAssertTrue(model.schedulePath.isEmpty)
        XCTAssertEqual(model.scheduleGeneration, watching)
        XCTAssertTrue(model.scheduleStartsWatching)
        XCTAssertNil(actions.pending)
        XCTAssertNil(model.sheet)
        XCTAssertNil(model.playback)
        XCTAssertFalse(model.resolving)

        model.sheet = .reminderList
        actions.send(.schedule)
        model.handleShortcut()
        XCTAssertEqual(model.scheduleGeneration, watching)
        XCTAssertEqual(actions.pending?.action, .schedule)
        model.sheet = nil
        model.handleShortcut()
        XCTAssertEqual(model.tab, .schedule)
        XCTAssertNotEqual(model.scheduleGeneration, watching)
        XCTAssertFalse(model.scheduleStartsWatching)
        XCTAssertNil(actions.pending)
        XCTAssertNil(model.sheet)
        XCTAssertNil(model.playback)
        XCTAssertFalse(model.resolving)
    }

    func testNotificationTapKeepsPlayerOpen() throws {
        let show = Show(id: 844, title: "小岛", weekday: 7)
        let item = try XCTUnwrap(WeeklyReminder(show: show, weekday: 7, hour: 21, minute: 15))
        let request = ReminderDelegate.request(item)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertTrue(trigger.repeats)
        XCTAssertNotNil(trigger.nextTriggerDate())
        XCTAssertEqual(trigger.dateComponents.weekday, 1)
        XCTAssertEqual(ReminderDelegate.parse(request), item)
        let model = AppModel(
            store: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        model.playback = try XCTUnwrap(Playlist.diagnostic())
        model.reminders.opened = item.show
        defer { model.reminders.opened = nil }
        model.openReminderIfReady()
        XCTAssertTrue(model.schedulePath.isEmpty)
        XCTAssertNotNil(model.playback)
        model.playback = nil
        model.openReminderIfReady()
        XCTAssertEqual(model.tab, .schedule)
        XCTAssertEqual(model.schedulePath, [.show(show)])
        XCTAssertNil(model.reminders.opened)
    }

    func testLibraryMergeWaitsForDisk() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "library.json")
        let show = Show(id: 201, title: "风景")
        let model = AppModel(store: path)
        model.library.edit(show) { $0.shelf = .watching }
        var imported = MediaLibrary()
        imported.edit(show) { $0.shelf = .finished }
        let diff = try LibraryComparison(local: model.library, incoming: imported)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        do {
            try await model.applyComparison(diff, selected: [201])
            XCTFail("不应覆盖同名目录")
        } catch { XCTAssertEqual(model.library.entries[201]?.shelf, .watching) }
        try FileManager.default.removeItem(at: path)
        try await model.applyComparison(diff, selected: [201])
        XCTAssertEqual(model.library.entries[201]?.shelf, .finished)
        XCTAssertEqual(try LibraryDisk.load(path).entries[201]?.shelf, .finished)
    }

    #if os(iOS)
    private actor TrackingService: BangumiTracking {
        let show = Show(id: 21, title: "模拟条目")
        private let viewer: BangumiProfile
        private(set) var writes: [BangumiRating] = []
        private var current: BangumiRating {
            writes.last ?? BangumiRating(shelf: .watching, score: 8, isPrivate: false)
        }

        init(_ viewer: BangumiProfile) { self.viewer = viewer }

        func profile() async throws -> BangumiProfile { viewer }
        func trackedSubjects(_ profile: BangumiProfile) async throws -> [TrackedSubject] {
            [.init(id: show.id, show: show, rating: current, watchedCount: 0, updatedAt: "1")]
        }
        func rating(_ id: Int, profile: BangumiProfile) async throws -> BangumiRating? {
            id == show.id ? current : nil
        }
        func update(
            _ id: Int, profile: BangumiProfile, from previous: BangumiRating?, to next: BangumiRating
        ) async throws {
            guard id == show.id, profile == viewer, previous == current else { throw MediaError.unexpectedData }
            writes.append(next)
        }
        func trackedEpisodes(_ id: Int) async throws -> [TrackedEpisode] { throw MediaError.unexpectedData }
        func updateEpisodes(
            _ id: Int, profile: BangumiProfile, from previous: [TrackedEpisode], watched: Bool
        ) async throws { throw MediaError.unexpectedData }
    }

    func testBangumiTrackingRequiresConsentAndStopsOnDisconnect() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(store: folder.appending(path: "library.json"))
        let profile = try JSONDecoder().decode(
            BangumiProfile.self, from: Data(#"{"id":10,"username":"local","nickname":"甲"}"#.utf8))
        let server = TrackingService(profile)
        let accountChanged = try XCTUnwrap(model.services.accountChanged)
        accountChanged(server, profile)
        XCTAssertEqual(model.tracking.accountID, profile.id)
        XCTAssertFalse(model.tracking.enabled)
        XCTAssertNil(model.tracking.request())
        model.setShelf(Show(id: 33, title: "仅本机"), .wish)

        model.tracking.enable(episodes: false)
        let pull = try XCTUnwrap(model.tracking.request())
        await pull.value
        XCTAssertNil(model.tracking.issue)
        XCTAssertEqual(model.library.entries[server.show.id]?.shelf, .watching)

        model.setShelf(server.show, .paused)
        let push = try XCTUnwrap(model.tracking.request())
        await push.value
        XCTAssertNil(model.tracking.issue)
        let writes = await server.writes
        XCTAssertEqual(writes, [BangumiRating(shelf: .paused, score: 8, isPrivate: false)])

        accountChanged(nil, nil)
        XCTAssertNil(model.tracking.accountID)
        XCTAssertFalse(model.tracking.enabled)
        XCTAssertNil(model.tracking.request())
        accountChanged(server, profile)
        XCTAssertFalse(model.tracking.enabled)
        XCTAssertNil(model.tracking.request())
    }
    #endif

    func testUnreadableSeasonLinksSurviveNewSelectionAndReset() throws {
        let key = "app.kazuminative.tests." + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let truncated = Data(#"{"432":{"series":12,"season":2,"offset":12}"#.utf8)
        UserDefaults.standard.set(truncated, forKey: key)
        let services = Integrations(mappingKey: key)
        let selection = try XCTUnwrap(TMDBSeason(series: 13))

        XCTAssertThrowsError(try services.setSeries(selection, for: 433)) { error in
            XCTAssertTrue(readableError(error).contains("无法读取"))
        }
        XCTAssertThrowsError(try services.setSeries(nil, for: 432))
        XCTAssertEqual(UserDefaults.standard.data(forKey: key), truncated)
        XCTAssertTrue(services.links.isEmpty)
    }

    func testIsolatedKeychainLifecycleAndConsent() async throws {
        let namespace = "app.kazuminative.tests." + UUID().uuidString
        let vault = CredentialVault(service: namespace)
        let services = Integrations(vault: vault, mappingKey: namespace)
        defer { UserDefaults.standard.removeObject(forKey: namespace) }

        let none = try await vault.read(String.self, for: .tmdb)
        XCTAssertNil(none)
        try await vault.save("first-fixture", for: .tmdb)
        try await vault.save("replacement-fixture", for: .tmdb)
        let updated = try await CredentialVault(service: namespace).read(String.self, for: .tmdb)
        XCTAssertEqual(updated, "replacement-fixture")
        let untouched = try await vault.read(String.self, for: .bangumi)
        XCTAssertNil(untouched)
        await services.restore()
        XCTAssertNotNil(services.artwork)
        XCTAssertNil(services.profile)
        XCTAssertNil(services.issue)
        try services.setSeries(TMDBSeason(series: 12, season: 2, offset: 12), for: 432)
        let following = Integrations(vault: vault, mappingKey: namespace)
        XCTAssertEqual(following.links[432]?.offset, 12)
        let data = try XCTUnwrap(UserDefaults.standard.data(forKey: namespace))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("fixture"))
        try await services.removeArtwork()
        XCTAssertNil(services.artwork)
        let after = try await vault.read(String.self, for: .tmdb)
        XCTAssertNil(after)
        try await vault.remove(.tmdb)
        await following.restore()
        XCTAssertNil(following.artwork)
    }
}
