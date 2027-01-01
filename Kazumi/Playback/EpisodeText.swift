import Foundation
import KazumiCore
import Observation

/// Owns the two independent text tracks of one episode. Source changes for the same episode
/// keep these tracks. Switching episodes never displays late results from the previous one.
@MainActor @Observable
final class EpisodeText {
    private(set) var subtitle: SubtitleTrack?
    private(set) var bullets: BulletTrack? {
        didSet { distribution = nil }
    }
    private(set) var remoteSubtitle: URL?
    private(set) var loading = false
    var issue: String?
    var externalSubtitle = false {
        didSet {
            engine.externalCaptions = externalSubtitle && subtitle != nil
            persist(.subtitle)
        }
    }
    var subtitleOffset: Double = 0 { didSet { persist(.subtitle) } }
    var bulletOffset: Double = 0 { didSet { persist(.comments) } }

    // The controls disappear between taps. Keep one result, including an empty one,
    // with the episode rather than the lifetime of the slider.
    struct DistributionKey: Equatable {
        let trackID: UUID
        let duration: Double
        let offset: Double
        let blocked: String
        let hideFixed: Bool
    }
    private(set) var distribution: (key: DistributionKey, counts: [Int])?

    func prepareDistribution(_ key: DistributionKey) async {
        guard distribution?.key != key, let bullets, bullets.id == key.trackID else { return }
        guard
            let counts = try? await bullets.distribution(
                duration: key.duration, offset: key.offset, filtering: key.blocked, hideFixed: key.hideFixed),
            !Task.isCancelled, self.bullets?.id == key.trackID, bulletOffset == key.offset,
            engine.duration == key.duration
        else { return }
        distribution = (key, counts)
    }

    private let engine: any VideoEngine
    private let storage: OverlayFiles
    private var show = 0
    private var number = 0
    private var temporary = false
    private var attachments: [OverlayKind: OverlayInfo] = [:]
    @ObservationIgnored private var applying = false
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var restoreJob: Task<Void, Never>?
    @ObservationIgnored private var updates: Task<Void, Never>?

    init(engine: any VideoEngine, storage: OverlayFiles) { self.engine = engine; self.storage = storage }

    func open(show: Int, number: Int, temporary: Bool, restore: Bool) {
        if self.show == show, self.number == number, self.temporary == temporary { return }
        end()
        self.show = show
        self.number = number
        self.temporary = temporary
        guard !temporary, restore else { return }
        loading = true
        let token = generation, prior = updates
        restoreJob = Task { [weak self, storage] in
            await prior?.value
            for kind in OverlayKind.allCases {
                guard !Task.isCancelled else { return }
                do {
                    let key = OverlayKey(show: show, episode: number, kind: kind)
                    let saved = try await storage.load(key)
                    guard let self, self.generation == token, !Task.isCancelled else { return }
                    if let saved { self.apply(saved, kind: kind, remote: nil) }
                } catch {
                    if let self, self.generation == token { self.issue = "本集的\(kind.label)副本读取失败。请重新导入。" }
                }
            }
            if let self, self.generation == token { self.loading = false }
        }
    }

    func end() {
        generation = UUID()
        restoreJob?.cancel()
        restoreJob = nil
        loading = false
        show = 0
        number = 0
        issue = nil
        attachments = [:]
        reset(.subtitle)
        reset(.comments)
    }

    private func key(_ kind: OverlayKind) -> OverlayKey { .init(show: show, episode: number, kind: kind) }

    private func apply(_ saved: (OverlayInfo, ImportedText), kind: OverlayKind, remote: URL?) {
        applying = true
        defer { applying = false }
        let (info, track) = saved
        attachments[kind] = info
        switch track {
        case .subtitle(let value):
            subtitle = value
            subtitleOffset = info.offset
            remoteSubtitle = remote
            externalSubtitle = info.enabled
        case .comments(let value):
            bullets = value
            bulletOffset = info.offset
        }
    }

    private func reset(_ kind: OverlayKind) {
        applying = true
        defer { applying = false }
        attachments[kind] = nil
        switch kind {
        case .subtitle:
            subtitle = nil
            externalSubtitle = false
            subtitleOffset = 0
            remoteSubtitle = nil
        case .comments:
            bullets = nil
            bulletOffset = 0
        }
    }

    func importTrack(_ url: URL, kind: OverlayKind, encoding: SubtitleEncoding, remember: Bool) async throws {
        let source = url.isFileURL ? nil : url
        try await importBytes(kind: kind, encoding: encoding, remember: remember, source: source) {
            if url.isFileURL {
                return try await Task.detached(priority: .userInitiated) {
                    try LocalFiles.read(url, limit: kind.limit)
                }.value
            }
            guard WebAddress.allowed(url) else { throw MediaError.badAddress }
            let client = HTTPClient(privateSession: true)
            return try await client.data(for: URLRequest(url: url), limit: kind.limit, retry: false, bounded: true)
        }
    }

    func importComments(service: DandanPlay, episodeID: Int, remember: Bool) async throws {
        try await importBytes(kind: .comments, encoding: .automatic, remember: remember, source: nil) {
            try await service.comments(for: episodeID)
        }
    }

    private func importBytes(
        kind: OverlayKind, encoding: SubtitleEncoding, remember: Bool, source: URL?,
        read: @MainActor () async throws -> Data
    ) async throws {
        guard !loading, number > 0 else { throw MediaError.message("请稍后再试。") }
        let token = generation, destination = key(kind)
        loading = true
        defer { if generation == token { loading = false } }
        let data = try await read()
        try Task.checkCancellation()
        guard generation == token else { throw CancellationError() }
        let parsed = try await storage.install(
            data, at: destination, encoding: encoding, remember: remember && !temporary)
        guard generation == token else { return }
        apply(parsed, kind: kind, remote: source)
    }

    func remove(_ kind: OverlayKind) async throws {
        guard let value = attachments[kind], !loading else { return }
        let token = generation
        if !temporary { try await storage.remove(key(kind), id: value.id) }
        guard token == generation, attachments[kind]?.id == value.id else { return }
        reset(kind)
    }

    private func persist(_ kind: OverlayKind) {
        guard !temporary, !applying, var value = attachments[kind] else { return }
        value.offset = kind == .subtitle ? subtitleOffset : bulletOffset
        if kind == .subtitle { value.enabled = externalSubtitle }
        guard value != attachments[kind] else { return }
        attachments[kind] = value
        let destination = key(kind), prior = updates, token = generation
        updates = Task { [weak self, storage] in
            await prior?.value
            do { try await storage.update(value, at: destination) } catch {
                if let self, self.generation == token { self.issue = "本集\(kind.label)设置未能保存。" }
            }
        }
    }

    func waitForChanges() async { await updates?.value; await restoreJob?.value }

    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    func diagnostic(_ captions: String, _ comments: String) {
        guard temporary else { return }
        subtitle = try? SubtitleTrack(data: Data(captions.utf8))
        bullets = try? BulletTrack(data: Data(comments.utf8))
        externalSubtitle = subtitle != nil
    }
    #endif
}
