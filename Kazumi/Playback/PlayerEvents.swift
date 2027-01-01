import AVFoundation
import KazumiCore
import Observation

@MainActor final class PlayerEvents {
    enum Event: Sendable { case status, control, selection, tick, access, end, failure }
    private weak var player: AVPlayer?
    private var observers: [NSKeyValueObservation] = []
    private var notifications: [NSObjectProtocol] = []
    private var timer: Any?
    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    /// The probes retain only weak references after returning from this accessor.
    var observationTokensForTesting: [(String, AnyObject)] {
        var tokens: [(String, AnyObject)] = observers.map { ("kvo", $0) }
        tokens += notifications.map { ("notification", $0 as AnyObject) }
        if let timer { tokens.append(("periodic", timer as AnyObject)) }
        return tokens
    }
    #endif

    func watchPower(_ changed: @escaping @MainActor @Sendable () -> Void) {
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            observe(name, item: nil, changed)
        }
    }

    private func observe(
        _ name: Notification.Name, item: AVPlayerItem?, _ action: @escaping @MainActor @Sendable () -> Void
    ) {
        notifications.append(NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) { _ in
            // Avoid re-entering the engine during an AVFoundation state change.
            DispatchQueue.main.async { action() }
        })
    }

    func bind(
        _ player: AVPlayer, item: AVPlayerItem, watchStream: Bool,
        _ send: @escaping @MainActor @Sendable (Event) -> Void
    ) {
        self.player = player
        // KVO can arrive off-main. Keep the initial status deferred until mount finishes.
        observers.append(item.observe(\.status, options: [.new, .initial]) { _, _ in
            DispatchQueue.main.async { send(.status) }
        })
        observers.append(player.observe(\.timeControlStatus, options: [.new]) { _, _ in
            DispatchQueue.main.async { send(.control) }
        })
        if watchStream { observe(AVPlayerItem.newAccessLogEntryNotification, item: item) { send(.access) } }
        observe(AVPlayerItem.mediaSelectionDidChangeNotification, item: item) { send(.selection) }
        observe(AVPlayerItem.didPlayToEndTimeNotification, item: item) { send(.end) }
        observe(AVPlayerItem.failedToPlayToEndTimeNotification, item: item) { send(.failure) }
        timer = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { _ in MainActor.assumeIsolated { send(.tick) } }
    }

    func stop() {
        observers.removeAll()
        for token in notifications { NotificationCenter.default.removeObserver(token) }
        notifications.removeAll()
        if let timer { player?.removeTimeObserver(timer) }
        timer = nil
        player = nil
    }

    isolated deinit { stop() }
}
