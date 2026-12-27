import Foundation

/// All rates are bits per second. An advertised stream bitrate describes demand,
/// never download speed. Missing measurements are distinct from a slow transfer.
public struct SourcePerformance: Sendable, Equatable {
    public let startup: Double
    public let throughput: Double?
    public let mediaRate: Double?

    public init(startup: Double, throughput: Double?, mediaRate: Double?) {
        self.startup = startup.isFinite && startup >= 0 ? startup : .infinity
        self.throughput = throughput.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.mediaRate = mediaRate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    public func headroom(speed: Double) -> Double? {
        guard let throughput, let mediaRate else { return nil }
        return throughput / (mediaRate * speed)
    }

    /// Estimate time to first frame plus the next three seconds of video.
    /// When the stream's rate isn't known, compare a common 750 kB payload.
    public func cost(speed: Double) -> Double {
        guard let throughput else { return startup + 2 }
        let ratio = (mediaRate ?? 2_000_000) * speed / throughput
        return startup + 3 * ratio
    }

    public func preferred(over other: Self, speed: Double) -> Bool {
        let short = (headroom(speed: speed) ?? 1) < 1
        let otherShort = (other.headroom(speed: speed) ?? 1) < 1
        if short != otherShort { return !short }
        return cost(speed: speed) < other.cost(speed: speed)
    }

    /// A different cut or a shorter recording may seek to the end or start at zero.
    public static func canResume(at position: Double, duration: Double, previous: Double) -> Bool {
        guard position.isFinite, position >= 0, duration.isFinite, duration > position + 0.5 else { return false }
        return previous <= 0 || abs(previous - duration) <= max(3, previous * 0.03)
    }
}

/// Called by a wall-clock watchdog. Player time observers stop firing when
/// AVPlayer is starved, so neither stall duration nor cooldown uses media time.
public struct BufferingWindow: Sendable {
    private var current: ContinuousClock.Instant?
    private var recent: [(start: ContinuousClock.Instant, end: ContinuousClock.Instant)] = []

    public init() {}

    public mutating func update(waiting: Bool, now: ContinuousClock.Instant = .now) -> Bool {
        let cutoff = now - .seconds(30)
        recent.removeAll { $0.end <= cutoff }
        guard waiting else {
            if let current, now - current >= .seconds(1) { recent.append((current, now)) }
            current = nil
            return false
        }
        let start = current ?? now
        current = start
        let elapsed = now - start
        if elapsed >= .seconds(4) { return true }
        guard elapsed >= .milliseconds(1500) else { return false }
        return recent.reduce(elapsed) { $0 + ($1.end - max($1.start, cutoff)) } >= .seconds(6)
    }
}
