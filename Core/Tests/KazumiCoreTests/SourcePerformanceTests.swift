import Foundation
import Testing
@testable import KazumiCore

@Test func firstFrameAndMeasuredThroughputBothAffectSelection() {
    func sample(_ delay: Double, _ mbps: Double?, _ rate: Double? = 2) -> SourcePerformance {
        .init(startup: delay, throughput: mbps.map { $0 * 1e6 }, mediaRate: rate.map { $0 * 1e6 })
    }
    #expect(sample(0.7, 18).preferred(over: sample(0.1, 2.2), speed: 1))
    #expect(sample(0.2, 16).preferred(over: sample(2, 40), speed: 1))
    #expect(sample(0.5, 10, nil).preferred(over: sample(0.5, 4, nil), speed: 1))
    #expect(sample(1, 6).preferred(over: sample(0.1, 3), speed: 2))
    #expect(sample(1, 6).preferred(over: sample(0.1, 8, 10), speed: 1))
    #expect(sample(0.1, 10).preferred(over: sample(0.1, nil, 0.01), speed: 1))
    #expect(sample(0.2, .nan).throughput == nil)
    #expect(sample(0.2, -1).throughput == nil)
    #expect(sample(.nan, 100).cost(speed: 1).isInfinite)
}

@Test func stallRequiresSustainedOrRepeatedBuffering() {
    let start = ContinuousClock.now
    var window = BufferingWindow()
    func record(waiting: Bool, now: ContinuousClock.Instant) -> Bool {
        window.update(waiting: waiting, now: now)
    }
    #expect(!record(waiting: true, now: start))
    #expect(!record(waiting: true, now: start + .seconds(3)))
    #expect(record(waiting: true, now: start + .seconds(4)))
    #expect(!record(waiting: false, now: start + .seconds(5)))
    #expect(!record(waiting: true, now: start + .seconds(40)))
    #expect(!record(waiting: false, now: start + .seconds(42)))
    #expect(!record(waiting: true, now: start + .seconds(45)))
    #expect(!record(waiting: false, now: start + .seconds(47)))
    #expect(!record(waiting: true, now: start + .seconds(49)))
    #expect(record(waiting: true, now: start + .seconds(51)))
}

@Test func recoveryRejectsMismatchedCutsAndUnseekableStreams() {
    #expect(SourcePerformance.canResume(at: 120, duration: 1441, previous: 1440))
    #expect(!SourcePerformance.canResume(at: 120, duration: 800, previous: 1440))
    #expect(!SourcePerformance.canResume(at: 1439, duration: 1438, previous: 1440))
    #expect(!SourcePerformance.canResume(at: 1, duration: .infinity, previous: 1440))
}
