import KazumiCore

/// Read afresh on each watchdog tick and after every candidate race.
struct RecoveryWindow {
    let monitor: Bool
    let scrubbing: Bool
    let mayKeepStandbyForSeek: Bool
    let mayRecover: Bool
    let showingSheet: Bool
    let mayPrepareStandby: Bool
    let canAutoSelect: Bool
    let canRefreshAddress: Bool
    let canSkipStallWindow: Bool
}

enum RecoveryEvent {
    case expired(PlaybackFailure)
    case renew(RequestBudget)
    case exhausted(PlaybackFailure)
}

@MainActor protocol RecoveryTarget: AnyObject {
    var playbackToken: PlaybackToken { get }
    var recoveryWindow: RecoveryWindow { get }
    func accepts(_ token: PlaybackToken) -> Bool
    func permitsRule(_ rule: SourceRule) -> Bool
    func recoveryPlan(at position: Double?) -> PlaybackPlan?
    func recover(with candidate: SourceSelection.Candidate, plan: PlaybackPlan) -> Bool
    func receive(_ event: RecoveryEvent)
}
