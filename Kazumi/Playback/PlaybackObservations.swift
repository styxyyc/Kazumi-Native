import Foundation
import KazumiCore
#if DEBUG && targetEnvironment(simulator)
import AVFoundation
#endif

/// A single memory-only summary. It owns no media, player, URL, catalogue
/// object, episode identifier or playback callback. Each opening has its own timeline.
@MainActor final class PlaybackObservations {
    private typealias Row = NetworkDiagnostic
    private var rows: [PlaybackStage: Row] = [:]
    private let clock: PlaybackClock
    private let start: PlaybackClock.Instant
    private let mode: Row.Mode
    private var target: Row.Target
    private var firstPosition: Double?
    #if DEBUG && targetEnvironment(simulator)
    private(set) var firstDisplayedTimeForUITest: Double?
    #endif
    private var finishedObserving = false

    init(
        local: Bool, route: CatalogRoute, since start: PlaybackClock.Instant? = nil, clock: PlaybackClock = .init()
    ) {
        self.clock = clock
        self.start = start ?? clock.now
        mode = local ? .local : .init(route)
        target = local ? .local : .player
    }

    func reached(_ stage: PlaybackStage) {
        guard rows[stage] == nil else { return }
        rows[stage] = record(stage, .observed)
    }

    func acceptedRelay() {
        target = .relay
        reached(.manifest)
    }

    // A ready MP4 item has consumed verified ranges beyond the two-byte probe.
    func receivedMP4Data() {
        guard mode == .proxy, target == .player, rows[.segment] == nil else { return }
        rows[.segment] = Row(
            .playback(.segment), target: .mp4Range, mode: mode, result: .observed,
            proxyObserved: true, elapsed: start.duration(to: clock.now))
    }

    func fail(_ failure: PlaybackFailure?) {
        guard let failure, failure.reason.kind != .cancelled else { return }
        rows[failure.stage] = record(failure.stage, .failed(failure.reason.kind), status: failure.reason.status)
    }

    func update(_ engine: AppleEngine) {
        guard !finishedObserving, engine.playing, !engine.isSeeking, engine.position.isFinite,
            engine.surface.isReadyForDisplay
        else { return }
        if target == .relay { reached(.segment) }
        reached(.decode)
        reached(.firstFrame)
        if let firstPosition {
            if engine.position > firstPosition + 0.01 {
                reached(.progress)
                finishedObserving = true
            } else if engine.position < firstPosition {
                self.firstPosition = engine.position
            }
        } else {
            firstPosition = engine.position
            #if DEBUG && targetEnvironment(simulator)
            // Freeze the clock at the first displayed sample. firstPosition may move back before progress.
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-UITesting"),
                zip(arguments, arguments.dropFirst()).contains(where: { $0.0 == "-TestIntent" && $0.1 == "resume" })
                    || arguments.contains("-observeEpisodeRestart")
            {
                firstDisplayedTimeForUITest = engine.output.currentSeconds
            }
            #endif
        }
    }

    private func record(_ stage: PlaybackStage, _ result: Row.Result, status: Int? = nil) -> Row {
        // Relay evidence applies only to its manifest and media transfers.
        // An audible signal cannot be inferred from a track or player rate.
        let verified =
            target == .relay && mode == .proxy && result == .observed
            && (stage == .manifest || stage == .segment)
        return Row(
            .playback(stage), target: target, mode: mode, result: result, proxyObserved: verified,
            status: status, elapsed: start.duration(to: clock.now))
    }

    var summary: [NetworkDiagnostic] {
        PlaybackStage.allCases.map { stage in
            rows[stage] ?? Row(.playback(stage), target: target, mode: mode, result: .notObserved)
        }
    }
}
