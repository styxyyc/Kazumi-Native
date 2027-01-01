import KazumiCore

@MainActor protocol PlaybackPathObserver: AnyObject {
    func updatePlaybackBuffer(_ path: NetworkPathFingerprint?)
    func networkChanged(configurationChanged: Bool, snapshot: NetworkSnapshot)
}

@MainActor final class PlaybackPathMonitor {
    private let routing: CatalogRouting
    private var task: Task<Void, Never>?

    init(routing: CatalogRouting = .shared) { self.routing = routing }

    func observe(_ session: any PlaybackPathObserver, change: @escaping (NetworkSnapshot) -> Bool?) {
        stop()
        let events = routing.changes()
        task = Task { [weak session, routing] in
            for await _ in events {
                guard !Task.isCancelled, let session else { break }
                let snapshot = routing.snapshot
                session.updatePlaybackBuffer(snapshot.path)
                if let changed = change(snapshot) {
                    session.networkChanged(configurationChanged: changed, snapshot: snapshot)
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    isolated deinit { stop() }
}
