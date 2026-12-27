import Foundation

/// A batch is shared by the whole home screen. A view update, a progress save or
/// the carousel moving to the next page must never reshuffle the shelves.
public struct HomeRotation: Sendable {
    public let batch: Int

    public init(batch: Int) {
        self.batch = max(0, batch)
    }

    /// Interleave the charts before taking a window. A long trends list would
    /// otherwise keep all seasonal and ranked shows out of the first batches.
    public func featured(trends: [Show], season: [Show], ranking: [Show]) -> [Show] {
        let pools = [trends, season, ranking]
        var seen = Set<Int>()
        var candidates: [Show] = []
        for index in 0..<(pools.map(\.count).max() ?? 0) {
            for pool in pools where pool.indices.contains(index) {
                let show = pool[index]
                guard show.image != nil, seen.insert(show.id).inserted else { continue }
                candidates.append(show)
            }
        }
        return window(candidates).prefix(6).map { candidate in
            season.first { $0.id == candidate.id && $0.image != nil && !$0.summary.isEmpty } ?? candidate
        }
    }

    /// Only the preview moves. The full catalog retains the server's sort order.
    public func preview(_ shows: [Show], avoiding seen: Set<Int>) -> [Show] {
        let items = shows.unique()
        let new = items.filter { !seen.contains($0.id) }
        guard new.count > 1 else { return window(items) }
        return window(new) + window(items.filter { seen.contains($0.id) })
    }

    private func window(_ shows: [Show]) -> [Show] {
        guard shows.count > 1 else { return shows }
        // Move by a screenful where possible, even for lists of exactly six.
        let stride = shows.count <= 6 ? 1 : min(6, shows.count / 2)
        let start = (batch % shows.count) * stride % shows.count
        return Array(shows[start...] + shows[..<start])
    }
}
