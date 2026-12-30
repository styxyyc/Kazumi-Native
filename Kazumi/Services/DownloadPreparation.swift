import Foundation
import KazumiCore

/// A fresh snapshot is checked again when the user confirms. The library and
/// other transfers may have changed while the list was on screen.
struct OfflineEpisodes {
    enum Availability: Equatable {
        case available, retry, local, queued, unavailable
        var canSelect: Bool { self == .available || self == .retry }
    }

    private let files: Set<Int>
    private var waiting = Set<Int>()
    private var failures = Set<Int>()

    init(showID: Int, library: MediaLibrary, jobs: [DownloadJob]) {
        files = Set(library.entries[showID]?.files.keys.map { $0 } ?? [])
        for job in jobs where job.show.id == showID {
            if job.state == .failed { failures.insert(job.number) } else { waiting.insert(job.number) }
        }
    }

    func availability(_ track: PlayTrack) -> Availability {
        let number = track.number
        guard (1...100_000).contains(number) else { return .unavailable }
        if files.contains(number) || track.url.isFileURL { return .local }
        if waiting.contains(number) { return .queued }
        if !WebAddress.allowed(track.url) { return .unavailable }
        return failures.contains(number) ? .retry : .available
    }

    func eligible(_ tracks: [PlayTrack]) -> [PlayTrack] {
        var unique = Set<Int>()
        return tracks.filter { availability($0).canSelect && unique.insert($0.number).inserted }
    }

    func retrySelection(in tracks: [PlayTrack]) -> (numbers: Set<Int>, firstIndex: Int)? {
        guard !failures.isEmpty else { return nil }
        var numbers = Set<Int>()
        var firstIndex: Int?
        for (index, track) in tracks.enumerated() where failures.contains(track.number) {
            guard availability(track) == .retry else { continue }
            if firstIndex == nil { firstIndex = index }
            numbers.insert(track.number)
            if numbers.count == failures.count { break }
        }
        return firstIndex.map { (numbers, $0) }
    }
}

/// Resolving a source may start a WKWebView. Keep a small FIFO for this work.
/// Once a URL is handed to the system, URLSession manages the transfer itself.
@MainActor
final class DownloadPreparation {
    typealias Operation = @MainActor () async -> Void
    // Keep the operation in FIFO order until handoff, even across a pause.
    private var pending: [(id: UUID, operation: Operation, paused: Bool)] = []
    private var running: [UUID: Task<Void, Never>] = [:]
    private let limit = 2

    func add(_ id: UUID, operation: @escaping Operation) {
        pending.append((id, operation, false))
        drain()
    }

    func setPaused(_ paused: Bool, ids: Set<UUID>) -> Set<UUID> {
        var changed = Set<UUID>()
        for index in pending.indices where ids.contains(pending[index].id) {
            let id = pending[index].id
            pending[index].paused = paused
            changed.insert(id)
            if paused { running[id]?.cancel() }
        }
        if !paused { drain() }
        return changed
    }

    func cancel(_ id: UUID) {
        pending.removeAll { $0.id == id }
        running[id]?.cancel()
    }

    private func drain() {
        for (id, operation, paused) in pending {
            guard running.count < limit else { break }
            guard !paused, running[id] == nil else { continue }
            running[id] = Task { [weak self] in
                if !Task.isCancelled { await operation() }
                // A quick resume must wait for the cancelled resolver to leave its slot.
                if !Task.isCancelled { self?.pending.removeAll { $0.id == id } }
                self?.running[id] = nil
                self?.drain()
            }
        }
    }
}
