import Foundation
import Testing
@testable import KazumiCore

private actor TrackingTape {
    var calls: [URLRequest] = []
    func append(_ request: URLRequest) { calls.append(request) }
}

private let viewer = Data(#"{"id":61,"username":"viewer"}"#.utf8)
private let title =
    #"{"subject_id":41,"subject_type":2,"type":3,"rate":7,"private":false,"updated_at":"2026-11-01T12:00:00Z","ep_status":1,"subject":{"id":41,"name":"测试"}} "#
private let episodes = Data(
    """
    {"total":3,"data":[
    {"type":0,"updated_at":0,"episode":{"subject_id":41,"type":0,"id":72,"sort":14}},
    {"type":2,"updated_at":1,"episode":{"subject_id":41,"type":1,"id":70,"sort":1}},
    {"type":2,"updated_at":101,"episode":{"subject_id":41,"type":0,"id":71,"sort":13}}]}
    """.utf8)

@Test func syncRequestsUseEpisodeIDsAndOnlyChangedFields() async throws {
    let tape = TrackingTape()
    let api = BangumiAccount(token: "fixture") { req in
        await tape.append(req)
        if req.httpMethod == "PATCH" { return Data() }
        switch req.url?.path {
        case "/v0/me": return viewer
        case "/v0/users/viewer/collections/41": return Data(title.utf8)
        case "/v0/users/viewer/collections":
            return Data("{\"total\":1,\"offset\":0,\"data\":[\(title)]}".utf8)
        case "/v0/users/-/collections/41/episodes":
            #expect(req.url?.query?.contains("episode_type=0") == true)
            return episodes
        default: throw MediaError.unexpectedData
        }
    }
    let profile = try await api.profile()
    let row = try #require(try await api.trackedSubjects(profile).first)
    #expect(row.id == 41 && row.watchedCount == 1)
    #expect(row.rating == BangumiRating(shelf: .watching, score: 7, isPrivate: false))
    var next = row.rating
    next.shelf = .paused
    try await api.update(41, profile: profile, from: row.rating, to: next)
    let list = try await api.trackedEpisodes(41)
    #expect(list.map(\.id) == [71, 72])
    try await api.updateEpisodes(41, profile: profile, from: [list[1]], watched: true)
    try await api.updateEpisodes(41, profile: profile, from: [list[0]], watched: false)
    let requests = await tape.calls
    #expect(
        requests.allSatisfy {
            $0.value(forHTTPHeaderField: "Cache-Control") == "no-store"
                && $0.url?.host == "api.bgm.tv" && $0.value(forHTTPHeaderField: "Authorization") == "Bearer fixture"
        })
    let mutations = requests.filter { $0.httpMethod == "PATCH" }
    #expect(
        mutations.compactMap { $0.url?.path } == [
            "/v0/users/-/collections/41",
            "/v0/users/-/collections/41/episodes", "/v0/users/-/collections/41/episodes",
        ])
    #expect(
        try mutations.map { try JSONValue(data: #require($0.httpBody)) } == [
            .object(["type": .int(4)]),
            .object(["type": .int(2), "episode_id": .array([.int(72)])]),
            .object(["type": .int(0), "episode_id": .array([.int(71)])]),
        ])
}

@Test func invalidSnapshotsOrStaleEpisodesStopBeforeSubmitting() async throws {
    let tape = TrackingTape()
    let api = BangumiAccount(token: "fixture") { req in
        await tape.append(req)
        switch req.url?.path {
        case "/v0/me": return viewer
        case "/v0/users/viewer/collections/41": return Data(title.utf8)
        case "/v0/users/viewer/collections":
            return Data("{\"total\":2,\"data\":[\(title),\(title)]}".utf8)
        case "/v0/users/-/collections/41/episodes": return episodes
        default: throw MediaError.unexpectedData
        }
    }
    let profile = try await api.profile()
    await #expect(throws: MediaError.self) { try await api.trackedSubjects(profile) }
    for old in [
        TrackedEpisode(id: 74, sort: 15, state: 0, updatedAt: 0),
        TrackedEpisode(id: 71, sort: 13, state: 0, updatedAt: 0),
        TrackedEpisode(id: 72, sort: 14, state: 1, updatedAt: 0),
    ] {
        await #expect(throws: MediaError.self) {
            try await api.updateEpisodes(41, profile: profile, from: [old], watched: true)
        }
    }
    await #expect(throws: MediaError.self) { try await api.trackedEpisodes(-8) }
    #expect(await tape.calls.allSatisfy { $0.httpMethod == "GET" })
}

@Test func episodePaginationDoesNotReassignAmbiguousNumbers() async throws {
    let api = BangumiAccount(token: "fixture") { req in
        let id = req.url?.query?.contains("offset=0") == true ? 78 : 79
        return Data(
            """
            {"total":2,"data":[{"type":0,"updated_at":0,"episode":{"subject_id":41,"type":0,"id":\(id),"sort":15}}]}
            """.utf8)
    }
    await #expect(throws: MediaError.self) { try await api.trackedEpisodes(41) }
}

@Test func accountJournalNeverUploadsAnUnrelatedLibraryOrOverwritesAConflict() throws {
    var journal = TrackingJournal(accountID: 61)
    journal.edited(11, shelf: .watching)
    #expect(journal.pending.isEmpty)
    journal.enabled = true
    journal.episodes = true
    journal.edited(-4, shelf: .watching)
    journal.mark(-4, number: 1, episodeID: nil, watched: true)
    #expect(journal.pendingCount == 0)
    #expect(journal.reconcile(11, local: .watching, remote: nil) == .skip)
    #expect(journal.reconcile(11, local: .watching, remote: .wish) == .conflict)
    journal.resolve(11, conflict: try #require(journal.conflicts[11]), useLocal: true)
    #expect(journal.reconcile(11, local: .watching, remote: .wish) == .send(.watching))
    journal.sent(11, shelf: .watching)
    journal.edited(11, shelf: .paused)
    #expect(journal.reconcile(11, local: .paused, remote: .finished) == .conflict)
    let conflict = try #require(journal.conflicts[11])
    journal.resolve(11, conflict: conflict, useLocal: false)
    #expect(journal.pending.isEmpty && journal.base[11] == .finished)
    journal.mark(11, number: 2, episodeID: 233, watched: true)
    journal.edited(11, shelf: .dropped)
    let data = try JSONEncoder().encode(journal)
    var restored = try JSONDecoder().decode(TrackingJournal.self, from: data)
    #expect(restored.pendingCount == 2 && restored.accountID == 61)
    restored.edited(11, shelf: .wish)
    restored.sent(11, shelf: .dropped)
    #expect(restored.reconcile(11, local: .wish, remote: .dropped) == .send(.wish))
    restored.edited(11, shelf: nil)
    #expect(restored.reconcile(11, local: nil, remote: .watching) == .skip)
    #expect(restored.pendingCount == 0 && restored.suppressed.contains(11))
    restored.acknowledge(12, shelf: .paused)
    restored.edited(12, shelf: nil)
    restored.restoreSuppressed([12])
    #expect(restored.suppressed == [11] && restored.base[11] == .watching)
    #expect(restored.reconcile(12, local: nil, remote: .finished) == .accept(.finished))
    restored.restoreSuppressed([12])
    #expect(restored.reconcile(12, local: .finished, remote: nil) == .accept(nil))
    #expect(restored.reconcile(11, local: nil, remote: .watching) == .skip)
    restored.restoreSuppressed()
    #expect(restored.reconcile(11, local: nil, remote: .watching) == .accept(.watching))
    #expect(restored.reconcile(11, local: .watching, remote: nil) == .accept(nil))
    #expect(restored.base.isEmpty)
}

@Test func removingAShowElsewhereDoesNotDiscardPendingEpisodeChanges() throws {
    var journal = TrackingJournal(accountID: 11)
    journal.enabled = true
    journal.episodes = true
    journal.acknowledge(21, shelf: .watching)
    journal.mark(21, number: 7, episodeID: 88, watched: true)
    #expect(journal.reconcile(21, local: .watching, remote: nil) == .conflict)
    let conflict = try #require(journal.conflicts[21])
    var remove = journal
    remove.resolve(21, conflict: conflict, useLocal: false)
    #expect(remove.pendingCount == 0 && remove.base.isEmpty)
    journal.resolve(21, conflict: conflict, useLocal: true)
    #expect(journal.reconcile(21, local: .watching, remote: nil) == .send(.watching))
    #expect(journal.changes[21]?[7]?.watched == true)
}
