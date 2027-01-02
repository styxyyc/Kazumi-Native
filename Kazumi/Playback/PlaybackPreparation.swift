import Foundation
import KazumiCore
import Observation

/// Owns resolution, first-frame evidence and the fallback position until a timeline exists.
@MainActor @Observable
final class PlaybackPreparation {
    @ObservationIgnored private(set) var timeline = PlaybackOpening() {
        didSet {
            if oldValue.waitID != timeline.waitID { waitID = timeline.waitID }
            if oldValue.position != timeline.position { position = timeline.position }
        }
    }
    private(set) var waitID: UUID
    private(set) var position = 0.0

    init() { waitID = timeline.waitID }

    private(set) var url: URL?
    private(set) var performance: SourcePerformance?
    private(set) var failure: PlaybackFailure?
    private(set) var resolving = false
    private(set) var comparing = false
    private static let offline = PlaybackFailure(.segment, .init(.offline))

    func begin(track: PlayTrack, entry: LibraryEntry?, resume: Double?, restore: Bool) {
        let saved = restore ? entry?.progress[track.number]?.resume ?? 0 : 0
        timeline.begin(resume: resume, saved: saved, intro: entry?.intro ?? 0)
        performance = nil
        failure = nil
        url = nil
        comparing = false
        resolving = true
    }

    func retrySource() {
        timeline.advanceSource()
        url = nil
        resolving = true
        comparing = false
    }

    func compare(_ active: Bool) { comparing = active }
    func extendWait() { timeline.extendWait() }
    func checkpoint(_ point: Double) { timeline.checkpoint(point) }

    func resolved(_ address: URL?) {
        url = address
        resolving = false
        comparing = false
    }

    func adopted(_ preview: MediaPreview, recovering: Bool) {
        timeline.adopted(at: preview.point, recovering: recovering)
        performance = preview.performance
        resolved(preview.url)
    }

    func end(failure: PlaybackFailure?, checkpoint: Double?) {
        if let checkpoint { timeline.checkpoint(checkpoint) }
        if let failure { self.failure = failure }
        resolving = false
        comparing = false
    }

    func suspend() {
        url = nil
        end(failure: nil, checkpoint: nil)
    }

    func connectionChanged(_ path: NetworkPathFingerprint?) {
        if path?.status == .unsatisfied, failure == nil {
            failure = Self.offline
        } else if path?.status == .satisfied, failure == Self.offline {
            failure = nil
        }
    }

    func ready(bound: Bool, opening: Double) -> Double? {
        timeline.ready(opening: opening, needsFrame: performance == nil && bound)
    }

    /// Relay data must cover the saved point before an advancing clock counts.
    func observe(_ engine: AppleEngine, refreshed: Bool, observations: PlaybackObservations?)
        throws(PlaybackFailure) -> Frame
    {
        if timeline.awaitingFrame, refreshed, engine.usesRelay {
            guard try engine.relayResumeReady(at: timeline.position) else { return .waitingForData }
        }
        observations?.update(engine)
        guard timeline.awaitingFrame, timeline.confirmFrame(
            playing: engine.playing, displayed: engine.output.frameVisible, at: engine.position)
        else { return .tick }
        return .first
    }

    enum Frame { case waitingForData, tick, first }
}
