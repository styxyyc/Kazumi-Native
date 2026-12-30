import Foundation
import Testing
@testable import KazumiCore

@Suite struct PlaybackRecoveryPolicyTests {
    let start = ContinuousClock.now

    @Test func shortHandoffsCannotRechargeTheSwitchBudget() {
        var policy = PlaybackRecoveryPolicy(mode: .buffered)
        let first = policy.observe(position: 4, stalled: true, failed: true, prepared: false, now: start)
        #expect(first == .attempt(notBefore: start))
        let initial = policy.takeRefresh(at: start)
        let duplicate = policy.takeRefresh(at: start)
        #expect(initial && !duplicate)
        policy.adopted(switched: false, at: start)
        #expect(policy.switches == 0)
        policy.adopted(switched: true, at: start + .seconds(6))
        policy.interrupt()
        policy.adopted(switched: true, at: start + .seconds(13))
        #expect(!policy.allowsAttempt(at: start + .seconds(18)))
        for i in 0...9 {
            _ = policy.observe(
                position: 5 + Double(i), stalled: false, failed: false, prepared: false,
                now: start + .seconds(19 + i))
            #expect(policy.switches == (i < 9 ? 2 : 0))
        }
        #expect(policy.deadline == nil && !policy.refreshed)
    }

    @Test func twoFailuresBackOffUntilDeliberateSeek() {
        var policy = PlaybackRecoveryPolicy(mode: .sustained)
        func sample(_ seconds: Int, position: Double = 7, failed: Bool = false) -> PlaybackRecoveryPolicy.Action {
            policy.observe(
                position: position, stalled: true, failed: failed, prepared: false, now: start + .seconds(seconds))
        }
        #expect(sample(0) == .playing)
        #expect(sample(1) == .waiting)
        #expect(sample(5) == .attempt(notBefore: start + .seconds(5)))
        policy.failed(at: start + .seconds(5))
        #expect(sample(12) == .playing)
        #expect(sample(16) == .waiting)
        #expect(sample(16, failed: true) == .waiting)
        #expect(sample(17) == .waiting)
        #expect(sample(21) == .attempt(notBefore: start + .seconds(21)))
        policy.failed(at: start + .seconds(21))
        policy.interrupt()
        _ = sample(36)
        #expect(sample(41) == .exhausted)
        #expect(sample(41, failed: true) == .exhausted)
        policy.reset()
        _ = sample(42)
        _ = sample(43)
        #expect(sample(47) == .attempt(notBefore: start + .seconds(47)))

        // A low buffer can still advance. A terminal item needs no second frozen sample.
        policy.reset()
        #expect(sample(48, position: 5) == .playing)
        #expect(sample(49, position: 6) == .playing)
        #expect(sample(50, failed: true) == .attempt(notBefore: start + .seconds(50)))
    }

    @Test func absoluteBudgetSurvivesPauseAndShortRecovery() {
        var policy = PlaybackRecoveryPolicy(mode: .buffered)
        _ = policy.observe(position: 8, stalled: true, failed: true, prepared: true, now: start)
        let end = start + .seconds(45)
        policy.interrupt()
        policy.adopted(switched: true, at: start + .seconds(8))
        #expect(policy.deadline == end)
        #expect(policy.allowsAttempt(at: end - .milliseconds(1)))
        #expect(!policy.allowsAttempt(at: end))
        let late = policy.takeRefresh(at: end)
        #expect(!late)
    }
}
