import Foundation

/// Only these fields participate in reconciliation. The original rating is
/// carried in memory so changing type never changes visibility, tags or score.
public struct TrackedSubject: Identifiable, Sendable {
    public let id: Int
    public let show: Show?
    public let rating: BangumiRating
    public let watchedCount: Int
    public let updatedAt: String

    public init(id: Int, show: Show?, rating: BangumiRating, watchedCount: Int, updatedAt: String) {
        self.id = id
        self.show = show
        self.rating = rating
        self.watchedCount = watchedCount
        self.updatedAt = updatedAt
    }

    init(_ node: JSONValue) throws {
        guard let id = node["subject_id"].int, id > 0,
              let count = node["ep_status"].int, (0...100_000).contains(count),
              let stamp = node["updated_at"].text.nonEmpty, stamp.count < 128,
              node["subject"]["id"].int.map({ $0 == id }) ?? true
        else { throw MediaError.unexpectedData }
        self.init(id: id, show: Show(json: node["subject"]), rating: try BangumiRating(node, for: id),
                  watchedCount: count, updatedAt: stamp)
    }
}

public struct TrackedEpisode: Identifiable, Hashable, Sendable {
    public let id: Int
    public let sort: Double
    public let state: Int
    public let updatedAt: Int

    public init(id: Int, sort: Double, state: Int, updatedAt: Int) {
        self.id = id
        self.sort = sort
        self.state = state
        self.updatedAt = updatedAt
    }

    init?(_ node: JSONValue, subject: Int) throws {
        let episode = node["episode"]
        guard let type = episode["type"].int else { throw MediaError.unexpectedData }
        guard type == 0 else { return nil }
        guard let id = episode["id"].int, id > 0,
              episode["subject_id"].int.map({ $0 == subject }) ?? true,
              let sort = episode["sort"].number, sort.isFinite,
              let state = node["type"].int, (0...3).contains(state),
              let updatedAt = node["updated_at"].int, updatedAt >= 0
        else { throw MediaError.unexpectedData }
        self.init(id: id, sort: sort, state: state, updatedAt: updatedAt)
    }
}

/// Allows the account coordinator to be exercised against two isolated
/// libraries and a simulated server without any credentials or network.
public protocol BangumiTracking: Sendable {
    func profile() async throws -> BangumiProfile
    func trackedSubjects(_ profile: BangumiProfile) async throws -> [TrackedSubject]
    func rating(_ id: Int, profile: BangumiProfile) async throws -> BangumiRating?
    func update(_ id: Int, profile: BangumiProfile, from previous: BangumiRating?, to next: BangumiRating) async throws
    func trackedEpisodes(_ id: Int) async throws -> [TrackedEpisode]
    func updateEpisodes(_ id: Int, profile: BangumiProfile, from previous: [TrackedEpisode], watched: Bool) async throws
}

extension BangumiAccount: BangumiTracking {}
