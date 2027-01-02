import Foundation
import KazumiCore
import Observation

/// Owns the current playlist, lookup lease and progress writes across decoder changes.
@MainActor @Observable
final class PlaybackEpisode {
    let preparation = PlaybackPreparation()
    let coordinator: PlaybackRecoveryCoordinator
    let engine: AppleEngine
    let renderer: RendererSession
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private(set) var observations: PlaybackObservations?
    @ObservationIgnored private var checkpoints: PlaybackCheckpoint
    @ObservationIgnored private(set) var closed = false
    @ObservationIgnored var automaticSource: Bool
    var finished = false
    var started: Bool { lookupOwner != nil }
    var due: Bool { checkpoints.isDue }
    @ObservationIgnored private var lookupOwner: UUID?
    var queue: Playlist {
        didSet {
            if let lookupOwner, oldValue.lookup !== queue.lookup {
                oldValue.lookup?.releasePending(lookupOwner, cancel: !coordinator.retains(oldValue.lookup))
                queue.lookup?.claimPending(lookupOwner)
            }
            model?.updatePlayingQueue(queue, replacing: oldValue.id)
        }
    }
    var index: Int
    var playbackToken: PlaybackToken {
        PlaybackToken(showID: show.id, episode: track.number, generation: preparation.timeline.generation)
    }
    func accepts(_ token: PlaybackToken) -> Bool { !closed && token == playbackToken }

    var show: Show { queue.show }
    var track: PlayTrack { queue.tracks[index] }
    var hasNext: Bool { queue.tracks.indices.contains(index + 1) }
    var nextNumber: Int? { hasNext ? queue.tracks[index + 1].number : nil }
    var nextIsAdjacent: Bool { hasNext && queue.tracks[index + 1].number == track.number + 1 }
    var hasPrevious: Bool { index > 0 }
    var currentEpisodeLabel: String { queue.request.episodeLabel(track.number) }
    var chapter: String {
        if queue.isTest || (show.isPersonal && show.episodeCount == 1) { return track.name }
        return queue.request.episodeCaption(track)
    }
    var request: PlayRequest {
        if track.number == queue.request.number, let search = queue.lookup { return search.manualRequest }
        return .init(show, number: track.number, episodes: queue.request.episodes)
    }
    var currentRoad: Int? { queue.binding?.road }
    var entry: LibraryEntry? { model?.library.entries[show.id] }
    var timing: EpisodeTiming {
        EpisodeTiming(duration: engine.duration, intro: entry?.intro ?? 0, outro: entry?.outro ?? 0)
    }

    init(queue: Playlist, engine: AppleEngine, renderer: RendererSession, clock: PlaybackClock, routing: CatalogRouting) {
        self.queue = queue
        index = queue.initial
        self.engine = engine
        self.renderer = renderer
        automaticSource = queue.lookup != nil && queue.binding?.requiresExplicitNumbers == true
        coordinator = PlaybackRecoveryCoordinator(clock: clock, engine: engine, routing: routing)
        checkpoints = PlaybackCheckpoint(clock: clock)
    }

    func start(_ app: AppModel) {
        let owner = UUID()
        lookupOwner = owner
        queue.lookup?.claimPending(owner)
        model = app
    }

    func bind() {
        observations = model?.network.beginPlayback(playlist: queue.id, local: track.url.isFileURL)
        checkpoints.begin(playbackToken)
    }

    func close() {
        closed = true
        checkpoints.end()
        coordinator.stop()
        if let lookupOwner { queue.lookup?.releasePending(lookupOwner) }
        lookupOwner = nil
    }

    func rememberSource() {
        let current = track
        let binding = queue.binding
        model?.edit(show) { item in
            if let binding {
                item.binding = binding
                item.remember(.provider, episode: current.number)
            } else if current.url.isFileURL {
                item.remember(.file, episode: current.number)
            } else {
                item.links[current.number] = current.url
                item.remember(.link, episode: current.number)
            }
        }
    }

    func save(completed: Bool = false, playbackPosition: Double? = nil) {
        let elapsed = renderer.active ? renderer.position : (playbackPosition ?? engine.position)
        let duration = renderer.active ? renderer.duration : engine.duration
        let done =
            completed || (renderer.active && renderer.state == .stopped && duration > 0 && elapsed >= duration)
        guard
            let mark = checkpoints.checkpoint(
                for: playbackToken, elapsed: elapsed, duration: duration, completed: done,
                diagnostic: queue.isTest, ready: engine.hasTimeline || renderer.active,
                closed: closed, finished: finished, previous: entry?.progress[track.number])
        else { return }
        model?.edit(show) { $0.record(mark) }
    }
}
