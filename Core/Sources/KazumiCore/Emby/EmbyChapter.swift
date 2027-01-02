import Foundation

struct EmbyChapter: Decodable, Sendable {
    let StartPositionTicks: Int64?
    let ImageTag: String?
}

extension EmbyItem {
    public struct Preview: Equatable, Sendable {
        let item: String
        let index: Int
        public let seconds: Double
    }

    /// Keep the original index including chapters without images. Never
    /// substitute an earlier chapter's still when this one has no picture.
    public func preview(at time: Double) -> Preview? {
        guard time.isFinite, time >= 0, let chapters = Chapters,
              let index = chapters.indices.last(where: {
                  guard let ticks = chapters[$0].StartPositionTicks else { return false }
                  return ticks >= 0 && Double(ticks) / 10_000_000 <= time
              }),
              let ticks = chapters[index].StartPositionTicks, chapters[index].ImageTag?.isEmpty == false
        else { return nil }
        return Preview(item: id, index: index, seconds: Double(ticks) / 10_000_000)
    }
}

extension EmbyClient {
    /// Never ask AVFoundation to seek a second player through the owner's grant.
    public func chapterImage(_ account: EmbyAccount, preview: EmbyItem.Preview) async throws -> Data {
        let snapshot = routing.snapshot
        guard Self.validID(preview.item), let path = snapshot.path, path.status == .satisfied,
              !path.metered, !path.constrained, !path.interfaces.isDisjoint(with: [.wifi, .ethernet])
        else { throw EmbyFailure.network }
        let bytes = try await request(account, "Items/\(preview.item)/Images/Chapter/\(preview.index)",
                                      query: ["MaxWidth":"360","MaxHeight":"220","Format":"jpg"])
        guard bytes.count <= 1 << 20, snapshot.transportEpoch == routing.snapshot.transportEpoch
        else { throw EmbyFailure.network }
        return bytes
    }
}
