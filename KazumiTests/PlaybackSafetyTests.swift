#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import Foundation
import XCTest

extension PlaybackLab {
    static func withSample(_ work: (PlaybackLab) async throws -> Void) async throws {
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        let lab = try PlaybackLab(sample: sample)
        do {
            try await work(lab)
        } catch {
            if let failure = error as? PlaybackProbeFailure { print("KAZUMI_ASSERT", failure.label) }
            try? await lab.clean()
            throw error
        }
        try await lab.clean()
    }

}

@MainActor final class PlaybackSafetyTests: XCTestCase {
    func testThirtySwitchesRetireTheirItemsObserversAndSessions() async throws {
        try await PlaybackLab.withSample { try await $0.switchThirty() }
    }

    func testWarmHandoffAndDeadlineBoundaries() async throws {
        try await PlaybackLab.withSample { try await $0.controlledDeadlines() }
    }

    func testDragEpisodeSheetAndGraceRaces() async throws {
        try await PlaybackLab.withSample { try await $0.exerciseRaces() }
    }

    func testManualRoadRecoveryUsesCurrentEpisode() async throws {
        try await PlaybackLab.withSample { try await $0.manualRoadAfterEpisodeChange() }
    }

    func testFineSwipeCancelsWithoutSavingPreview() async throws {
        try await PlaybackLab.withSample { try await $0.fineSwipeCancellation() }
    }
}

@MainActor final class PlaybackLoopbackTests: XCTestCase {
    func testControlledHLSBatches() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let port = environment["KAZUMI_TRIAL_PORT"].flatMap(UInt16.init),
            let count = environment["KAZUMI_TRIAL_COUNT"].flatMap(Int.init)
        else { throw XCTSkip("请通过 Scripts/PlaybackTrials.py 启动隔离的回环 HLS 服务") }
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        try await PlaybackLab.streamTrials(sample: sample, port: port, count: count)
    }
}
#endif
