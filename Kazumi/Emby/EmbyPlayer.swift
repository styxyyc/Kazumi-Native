import AVKit
import KazumiCore
import SwiftUI

@MainActor
protocol EmbyEngine: VideoEngine {
    var screen: VideoPlayer<EmptyView> { get }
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

extension AppleEngine: EmbyEngine {
    var screen: VideoPlayer<EmptyView> { VideoPlayer(player: player) }
}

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
    let recovery: EmbyRecovery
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
    var screen: VideoPlayer<EmptyView> { engine.screen }

    private struct Sample: Sendable {
        let seconds: Double
        let paused: Bool
        var stopping = false
    }

    init(engine: any EmbyEngine = AppleEngine(), routing: CatalogRouting = .shared) {
        self.engine = engine
        recovery = EmbyRecovery(routing: routing)
    }

    func run(_ client: EmbyClient, account: EmbyAccount, item: EmbyItem, choice: EmbyChoice) async {
        guard !attempted || (recovery.requested && original != nil) else { return }
        attempted = true
        do {
            try recovery.check()
            let token = PlaybackToken(showID: 0, episode: 0)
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
            if plan.direct {
                do {
                    let reader = try await client.openMP4(plan, token: token)
                    do { try recovery.check() } catch { reader.stop(); throw error }
                    engine.load(reader, resumeAt: plan.seconds) { $0 == token }
                } catch {
                    try recovery.check()
                    plan = try await client.negotiate(account, item: item, source: choice.source,
                        audio: choice.audio, subtitle: choice.subtitle, compatible: true)
                }
            }
            if !plan.direct {
                try recovery.check()
                let relay: PlaybackRelay
                do { relay = try await client.openHLS(plan, token: token) }
                catch {
                    try recovery.check()
                    guard plan.preferredStream else { throw error }
                    recovery.remember(plan.seconds)
                    failed(client, plan, source: nil)
                    return
                }
                do { try recovery.check() } catch { relay.stop(); throw error }
                engine.load(relay, for: token, resumeAt: plan.seconds)
            }
            recovery.remember(plan.seconds)
            status = plan.direct ? "原文件播放" : (plan.preferredStream ? "服务器播放流" : "服务器兼容流")
            while !Task.isCancelled {
                try recovery.check()
                if engine.problem != nil {
                    failed(client, plan, source: item.MediaSources?.first { $0.id == choice.source })
                    return
                }
                if engine.ended { status = "已播完"; break }
                if engine.ready && !engine.isSeeking { sample(client, plan) }
                try await Task.sleep(for: .milliseconds(500))
            }
        } catch {
            if !Task.isCancelled {
                status = recovery.current ? EmbyAccess.explain(error) : "网络已切换，请关闭后重新播放。"
            }
        }
        endAttempt()
    }

    private func failed(_ client: EmbyClient, _ plan: EmbyPlayback, source: EmbySource?) {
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
        if plan.canRecover && reportTask == nil {
            // A decoder may fail before the first playing tick. Release this server session too.
            let seconds = recovery.seconds
            reportTask = Task { [weak self] in
                do { try await client.report(plan, event: .stop, seconds: seconds, paused: true) }
                catch { self?.syncError = true }
            }
        }
        recovery.offer(for: plan)
    }

    private func sample(_ client: EmbyClient, _ plan: EmbyPlayback) {
        if (started && engine.playing) || engine.position > 0 { recovery.remember(engine.position) }
        let now = Sample(seconds: recovery.seconds, paused: !engine.playing)
        if !started {
            guard engine.playing else { return }
            started = true
            last = now
            let (stream, continuation) = AsyncStream<Sample>.makeStream(bufferingPolicy: .bufferingNewest(2))
            updates = continuation
            reportTask = Task { [weak self] in
                var final = now
                do { try await client.report(plan, event: .start, seconds: now.seconds, paused: false) }
                catch { self?.syncError = true }
                for await point in stream {
                    final = point
                    if point.stopping { break }
                    do { try await client.report(plan, event: .progress, seconds: point.seconds, paused: point.paused) }
                    catch { self?.syncError = true }
                }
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
    }

    private func endAttempt() {
        if engine.ended && engine.duration > 0 {
            recovery.remember(engine.duration)
        } else if engine.ready && !engine.isSeeking && engine.position > 0 {
            recovery.remember(engine.position)
        }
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

struct EmbyPlayer: View {
    let client: EmbyClient
    let account: EmbyAccount
    let item: EmbyItem
    let choice: EmbyChoice
    let session: EmbySession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            HStack {
                Text(item.Name).lineLimit(1)
                Spacer()
                Button("关闭") { session.finish(); dismiss() }
            }.padding(.horizontal)
            session.screen.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(session.status).font(.caption)
            if session.recovery.offered {
                Button("切换到兼容流 · 从 \(MediaTime.string(session.recovery.seconds)) 继续") {
                    session.recovery.request()
                }
                .buttonStyle(.borderedProminent)
            }
            if session.syncError { Text("部分播放进度未同步。") }
        }
        .padding(.vertical)
        .task(id: session.recovery.requested) { await session.run(client, account: account, item: item, choice: choice) }
        .onDisappear { session.finish() }
    }
}
