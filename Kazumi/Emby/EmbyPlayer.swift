import AVKit
import KazumiCore
import SwiftUI

@MainActor
protocol EmbyEngine: VideoEngine {
    var problem: String? { get }
    var ended: Bool { get }
    var ready: Bool { get }
    var isSeeking: Bool { get }
    var audio: [String] { get }
    var audioIndex: Int? { get }
    var subtitles: [String] { get }
    var subtitleIndex: Int? { get }
    func load(_ relay: PlaybackRelay, for token: PlaybackToken, resumeAt seconds: Double)
    func load(_ reader: MP4RangeReader, resumeAt seconds: Double, permits: @escaping (PlaybackToken) -> Bool)
}

extension AppleEngine: EmbyEngine {}

struct EmbyChoice: Identifiable {
    let id = UUID()
    let source: String
    let audio: Int?
    let subtitle: Int?
    let compatible: Bool
}

@MainActor @Observable
final class EmbySession {
    private let engine: any EmbyEngine
    private let openFile: (EmbyClient, EmbyPlayback, PlaybackToken) async throws -> MP4RangeReader
    private let openStream: (EmbyClient, EmbyPlayback, PlaybackToken) async throws -> PlaybackRelay
    let recovery: EmbyRecovery
    private let routing: CatalogRouting
    private let epoch: NetworkEpoch
    private var attempted = false
    private var original: EmbyPlayback?
    private var audio: Int?
    private var subtitle: Int?
    private var reportTask: Task<Void, Never>?
    private var updates: AsyncStream<Sample>.Continuation?
    private var started = false
    private var last = Sample(seconds: 0, paused: true)
    private(set) var status = "正在协商播放…"
    private(set) var syncError = false
    let input: EmbyInput?
    private var platformStarted = false
    private var pending: (EmbyClient, EmbyPlayback)?

    private struct Sample: Sendable {
        let seconds: Double
        let paused: Bool
        var stopping = false
    }

    init(engine: any EmbyEngine = AppleEngine(), routing: CatalogRouting = .shared,
         openFile: @escaping (EmbyClient, EmbyPlayback, PlaybackToken) async throws -> MP4RangeReader = {
             try await $0.openMP4($1, token: $2)
         },
         openStream: @escaping (EmbyClient, EmbyPlayback, PlaybackToken) async throws -> PlaybackRelay = {
             try await $0.openHLS($1, token: $2)
         }) {
        self.openFile = openFile
        self.openStream = openStream
        self.routing = routing
        epoch = routing.snapshot.transportEpoch
        self.engine = engine
        let recovery = EmbyRecovery(routing: routing)
        self.recovery = recovery
        input = (engine as? AppleEngine).map { EmbyInput(engine: $0, recovery: recovery) }
    }

    func run(_ client: EmbyClient, account: EmbyAccount, item: EmbyItem, choice: EmbyChoice) async {
        guard !attempted || (recovery.requested && original != nil) else { return }
        attempted = true
        do {
            try recovery.check()
            let token = PlaybackToken(showID: 0, episode: 0)
            if let input, !platformStarted {
                platformStarted = true
                SessionPlatform.start(input.engine) { [weak input] in input?.flash("无法启用播放音频") }
            }
            var plan: EmbyPlayback
            if let original {
                status = "正在切换到兼容流…"
                plan = try await recovery.switchPlan(client: client, previous: original, item: item,
                    audio: audio, subtitle: subtitle, after: reportTask)
                self.original = nil
                reportTask = nil
            } else {
                plan = try await client.negotiate(account, item: item, source: choice.source,
                    audio: choice.audio, subtitle: choice.subtitle, compatible: choice.compatible)
            }
            try recovery.check()
            pending = (client, plan)
            recovery.remember(plan.seconds)
            input?.begin(token)
            if plan.direct {
                do {
                    let reader = try await openFile(client, plan, token)
                    do { try recovery.check() } catch { reader.stop(); throw error }
                    engine.load(reader, resumeAt: plan.seconds) { [weak self] key in
                        guard let self, self.recovery.current else { return false }
                        return key == token && (self.input?.accepts(key) ?? true)
                    }
                    engine.externalCaptions = choice.subtitle == -1
                } catch {
                    try recovery.check()
                    try await stopBeforeFallback()
                    plan = try await client.negotiate(account, item: item, source: choice.source,
                        audio: choice.audio, subtitle: choice.subtitle, compatible: true, resumeAt: recovery.seconds)
                    try recovery.check()
                    pending = (client, plan)
                }
            }
            if !plan.direct {
                try recovery.check()
                let relay: PlaybackRelay
                do { relay = try await openStream(client, plan, token) }
                catch {
                    try recovery.check()
                    recovery.remember(plan.seconds)
                    failed(plan, source: nil)
                    return
                }
                do { try recovery.check() } catch { relay.stop(); throw error }
                engine.load(relay, for: token, resumeAt: plan.seconds)
                engine.externalCaptions = choice.subtitle == -1
            }
            recovery.remember(plan.seconds)
            status = plan.direct ? "原文件播放" : (plan.preferredStream ? "服务器播放流" : "服务器兼容流")
            guard try await monitor(client, plan, item: item, source: choice.source) else { return }
        } catch {
            if !Task.isCancelled {
                status = recovery.current ? EmbyAccess.explain(error) : "网络已切换，请关闭后重新播放。"
            }
        }
        endAttempt()
    }

    private func monitor(_ client: EmbyClient, _ plan: EmbyPlayback, item: EmbyItem, source: String) async throws -> Bool {
        while !Task.isCancelled {
            try recovery.check()
            if engine.problem != nil {
                failed(plan, source: item.MediaSources?.first { $0.id == source })
                return false
            }
            if engine.ended { status = "已播完"; break }
            if engine.ready && !engine.isSeeking { sample(client, plan) }
            try await Task.sleep(for: .milliseconds(500))
        }
        return true
    }

    private func failed(_ plan: EmbyPlayback, source: EmbySource?) {
        if plan.canRecover {
            original = plan
            let embedded = plan.direct ? source : nil
            audio = embedded?.embeddedIndex(type: "Audio", selected: engine.audioIndex, count: engine.audio.count)
            subtitle = embedded?.embeddedIndex(type: "Subtitle", selected: engine.subtitleIndex, count: engine.subtitles.count)
            status = "播放失败，可请求服务器兼容流。"
        } else {
            status = "兼容流播放失败，请关闭后更换版本或检查服务器权限。"
        }
        endAttempt()
        recovery.offer(for: plan)
    }

    private func stopBeforeFallback() async throws {
        stopPending()
        await reportTask?.value
        try recovery.check()
        reportTask = nil
    }

    // Transfer ownership to the stream on the first playing tick. Before
    // that tick, failure, close and preflight fallback consume this slot once.
    private func stopPending() {
        guard let (client, plan) = pending else { return }
        pending = nil
        guard recovery.current else { return }
        let seconds = recovery.seconds
        reportTask = Task { [weak self, routing, epoch] in
            guard routing.snapshot.transportEpoch == epoch else { return }
            do { try await client.report(plan, event: .stop, seconds: seconds, paused: true) }
            catch { self?.syncError = true }
        }
    }

    private func sample(_ client: EmbyClient, _ plan: EmbyPlayback) {
        if (started && engine.playing) || engine.position > 0 { recovery.remember(engine.position) }
        let now = Sample(seconds: recovery.seconds, paused: !engine.playing)
        if !started {
            guard engine.playing else { return }
            pending = nil
            input?.armDismissal()
            started = true
            last = now
            let (stream, continuation) = AsyncStream<Sample>.makeStream(bufferingPolicy: .bufferingNewest(2))
            updates = continuation
            reportTask = Task { [weak self, routing, epoch] in
                guard routing.snapshot.transportEpoch == epoch else { return }
                var final = now
                do { try await client.report(plan, event: .start, seconds: now.seconds, paused: false) }
                catch { self?.syncError = true }
                for await point in stream {
                    guard routing.snapshot.transportEpoch == epoch else { return }
                    final = point
                    if point.stopping { break }
                    do { try await client.report(plan, event: .progress, seconds: point.seconds, paused: point.paused) }
                    catch { self?.syncError = true }
                }
                guard routing.snapshot.transportEpoch == epoch else { return }
                do { try await client.report(plan, event: .stop, seconds: final.seconds, paused: true) }
                catch { self?.syncError = true }
            }
        } else if now.paused != last.paused || now.seconds < last.seconds || now.seconds - last.seconds >= 10 {
            last = now
            updates?.yield(now)
        }
    }

    func waitForStop() async {
        finish()
        await reportTask?.value
    }

    func finish() {
        endAttempt()
        recovery.close()
        input?.onClose = nil
        if platformStarted { SessionPlatform.stop(); platformStarted = false }
    }

    private func endAttempt() {
        if engine.ended && engine.duration > 0 {
            recovery.remember(engine.duration)
        } else if engine.ready && !engine.isSeeking && engine.position > 0 {
            recovery.remember(engine.position)
        }
        stopPending()
        input?.stop()
        started = false
        if let updates {
            let time = recovery.seconds
            updates.yield(Sample(seconds: time, paused: true, stopping: true))
            updates.finish()
            self.updates = nil
        }
        engine.stop()
    }

    isolated deinit { updates?.finish(); engine.stop() }
}
