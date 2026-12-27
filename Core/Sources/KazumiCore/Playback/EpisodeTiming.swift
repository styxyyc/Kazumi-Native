import Foundation

/// Opening and closing lengths belong to a show. Validate them against each
/// individual asset because trailers, specials and credits can be shorter.
public struct EpisodeTiming: Equatable, Sendable {
    public let duration: Double
    public let opening: Int
    public let closing: Int
    public var transition: Double { duration - Double(closing) }

    public init(duration: Double, intro: Int, outro: Int) {
        self.duration = duration.isFinite && (0..<1_000_000_000).contains(duration) ? duration : 0
        self.opening = (1...3600).contains(intro) && Double(intro) + 5 < self.duration ? intro : 0
        self.closing = (1...3600).contains(outro) && Double(outro + self.opening) + 5 < self.duration ? outro : 0
    }

    /// Use the media clock, not a sleeping task. Stalling or pausing stops the
    /// countdown, and changing playback speed immediately changes the estimate.
    public func secondsToNext(position: Double, speed: Double) -> Int? {
        guard duration > 0, position.isFinite, position >= 0, position < duration,
            (0.25...4).contains(speed)
        else { return nil }
        let remaining = (transition - position) / speed
        let promptLength = min(8, (transition - Double(opening)) / (speed * 3))
        guard remaining <= promptLength else { return nil }
        return max(0, Int(remaining.rounded(.up)))
    }

    public static func limitsFit(duration: Double, intro: Int, outro: Int) -> Bool {
        guard (0...3600).contains(intro), (0...3600).contains(outro) else { return false }
        if intro + outro == 0 { return true }
        return duration.isFinite && duration > Double(intro + outro) + 5
    }
}
