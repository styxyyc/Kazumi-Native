import Foundation

/// One episode's timeline before the decoder has a trustworthy clock.
public struct PlaybackOpening: Sendable {
    public private(set) var generation = UUID()
    public private(set) var waitID = UUID()
    public private(set) var position = 0.0
    public private(set) var needsIntro = false
    public private(set) var awaitingFrame = false

    public init() {}

    public mutating func begin(resume: Double?, saved: Double, intro: Int) {
        advanceSource()
        needsIntro = resume == nil && saved <= 0 && intro > 0
        position = resume ?? max(0, saved)
    }

    /// A different provider invalidates callbacks but inherits the current seek target.
    public mutating func advanceSource() {
        generation = UUID()
        waitID = generation
        awaitingFrame = false
    }

    public mutating func extendWait() { waitID = UUID() }

    public mutating func checkpoint(_ point: Double) { position = point }

    /// Only the ready asset can bound the opening credit skip.
    public mutating func ready(opening: Double, needsFrame: Bool) -> Double? {
        awaitingFrame = needsFrame
        guard needsIntro else { return nil }
        needsIntro = false
        position = opening
        return opening > 0 ? opening : nil
    }

    public mutating func confirmFrame(playing: Bool, displayed: Bool, at point: Double) -> Bool {
        guard awaitingFrame, playing, displayed, point > position + 0.01 else { return false }
        awaitingFrame = false
        return true
    }

    /// Commit after the decoder transfer succeeds. An initial race still belongs
    /// to the opening request. A recovery retires the old decoder's callbacks.
    public mutating func adopted(at point: Double, recovering: Bool) {
        if recovering { advanceSource() }
        position = point
        needsIntro = false
        awaitingFrame = false
    }
}
