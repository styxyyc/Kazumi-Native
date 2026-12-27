import Foundation

/// Matroska stores blocks in decode order with presentation timestamps.
/// Reconstruct a strictly increasing decoder clock without changing display time.
public struct MatroskaVideoTimeline: Sendable {
    private let times: [Int64]
    private let delay: Int64
    private let lastDuration: Int64

    public init(track: MatroskaMovie.Track) throws {
        let times = track.packets.map(\.time).sorted()
        guard let start = times.first, track.packets.first?.time == start else { throw MatroskaIssue.timing }
        var delay: Int64 = 0
        for i in times.indices {
            if i > 0, times[i] - times[i - 1] < 100_000 { throw MatroskaIssue.timing }
            delay = max(delay, times[i] - track.packets[i].time)
        }
        guard delay <= 5_000_000_000 else { throw MatroskaIssue.timing }
        self.delay = delay
        self.times = times
        let declared = track.packets.last?.duration ?? 0
        lastDuration =
            declared > 0
            ? declared : (times.count > 1 ? times[times.count - 1] - times[times.count - 2] : 41_666_667)
    }

    public func clock(at index: Int) throws -> (decode: Int64, duration: Int64) {
        guard times.indices.contains(index) else { throw MatroskaIssue.timing }
        let length = index + 1 == times.count ? lastDuration : times[index + 1] - times[index]
        return (times[index] - delay, length)
    }
}
