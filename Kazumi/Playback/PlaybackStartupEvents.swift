import Foundation
import KazumiCore

struct StartupState {
    let track: PlayTrack
    let queue: Playlist
    let relayFailure: PlaybackFailure?
    let position: Double
    let keepSpare: Bool
    let proxyRequired: Bool
    let canAdvance: Bool
}

enum StartupEvent {
    case page
    case media(URL, PlaybackRelay?)
    case reader(MP4RangeReader, SourceRule)
    case confirm(SourceRule, NetworkEpoch)
    case replace(Playlist, RequestBudget?)
    case failure(PlaybackFailure)
    case relayFailure(PlaybackFailure)
    case retry(PlaybackFailure)
}

@MainActor protocol StartupTarget: AnyObject {
    var playbackToken: PlaybackToken { get }
    var startupState: StartupState { get }
    func accepts(_ token: PlaybackToken) -> Bool
    func permitsRule(_ rule: SourceRule) -> Bool
    func compared(_ plan: PlaybackPlan, result: SourceSelection.Candidate?) -> Bool
    func beginProxyMP4(rule: SourceRule) -> Bool
    func receive(_ event: StartupEvent)
}
