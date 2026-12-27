/// Inclusive numbers missing *between* two items. A partial season starting
/// at a high number is valid and doesn't imply earlier files are missing.
public struct EpisodeGap: Equatable, Sendable {
    public let range: ClosedRange<Int>

    public init?(after previous: Int, before next: Int) {
        guard previous > 0, next > previous, next - previous > 1 else { return nil }
        range = previous + 1...next - 1
    }

    public var label: String {
        if range.lowerBound == range.upperBound { return "第 \(range.lowerBound) 集" }
        return "第 \(range.lowerBound)–\(range.upperBound) 集"
    }
}
