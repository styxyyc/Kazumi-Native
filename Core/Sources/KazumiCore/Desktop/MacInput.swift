#if os(macOS)
/// All window state is supplied by the Mac adapter. No event monitor or
/// application singleton is needed to exercise keyboard behavior.
public enum MacPlayerKey: Equatable, Sendable {
    case toggle, back, forward, quieter, louder, mute, fullScreen, escape

    public static func resolve(_ code: UInt16, text: String?) -> Self? {
        switch code {
        case 49: .toggle
        case 53: .escape
        case 123: .back
        case 124: .forward
        case 125: .quieter
        case 126: .louder
        default:
            switch text?.lowercased() {
            case "m": .mute
            case "f": .fullScreen
            default: nil
            }
        }
    }

    public enum Action: Equatable, Sendable {
        case revealControls, toggleFullScreen, closePlayer, playback
    }

    public func action(locked: Bool, fullScreen: Bool, transportAvailable: Bool) -> Action? {
        if locked { return .revealControls }
        switch self {
        case .escape: return fullScreen ? .toggleFullScreen : .closePlayer
        case .fullScreen: return .toggleFullScreen
        default: return transportAvailable ? .playback : nil
        }
    }
}

public struct MacInputContext: Equatable, Sendable {
    public var playerIsKey: Bool
    public var editing: Bool
    public var modal: Bool
    public var voiceOver: Bool

    public init(playerIsKey: Bool, editing: Bool, modal: Bool, voiceOver: Bool) {
        self.playerIsKey = playerIsKey
        self.editing = editing
        self.modal = modal
        self.voiceOver = voiceOver
    }

    public var allowsShortcuts: Bool { playerIsKey && !editing && !modal && !voiceOver }

    public enum Route: Equatable, Sendable {
        case passThrough, suppressRepeat, perform(MacPlayerKey)
    }

    public func route(_ key: MacPlayerKey?, modified: Bool, repeating: Bool) -> Route {
        guard allowsShortcuts, !modified, let key else { return .passThrough }
        switch key {
        case .back, .forward, .louder, .quieter: return .perform(key)
        default: return repeating ? .suppressRepeat : .perform(key)
        }
    }
}
#endif
