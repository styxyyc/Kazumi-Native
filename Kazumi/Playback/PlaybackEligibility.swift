import KazumiCore
import SwiftUI

@MainActor enum PlaybackEligibility {
    #if os(macOS)
    static let foreground = true

    static func allows(_ rules: RuleStore?, recovering: Bool) -> Bool {
        guard let rules else { return false }
        return recovering ? rules.macRecoveryAllowed : rules.macPreviewsAllowed
    }

    static func standby(_ rules: RuleStore?, discovery: Discovery?) -> Bool { false }

    // A later segment can expire while playback still advances.
    static func skipWindow(awaitingFrame: Bool, relay: Bool) -> Bool { !awaitingFrame && !relay }
    #else
    static var foreground: Bool { UIApplication.shared.applicationState == .active }
    static func allows(_ rules: RuleStore?, recovering: Bool) -> Bool { true }

    static func standby(_ rules: RuleStore?, discovery: Discovery?) -> Bool {
        guard let rules, let discovery else { return false }
        let power = ProcessInfo.processInfo
        return rules.standbyPolicy.permits(
            discovery.standbyNetwork, lowPower: power.isLowPowerModeEnabled, thermal: power.thermalState)
    }

    static func skipWindow(awaitingFrame: Bool, relay: Bool) -> Bool { true }
    #endif
}
