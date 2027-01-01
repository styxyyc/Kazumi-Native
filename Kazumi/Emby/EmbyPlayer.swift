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
    private let routing: CatalogRouting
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
        self.routing = routing
    }

    func run(_ client: EmbyClient, account: EmbyAccount, item: EmbyItem, choice: EmbyChoice) async {
        let token = PlaybackToken(showID: 0, episode: 0)
        let epoch = routing.snapshot.transportEpoch
        do {
            var plan = try await client.negotiate(account, item: item, source: choice.source,
                audio: choice.audio, subtitle: choice.subtitle, compatible: choice.compatible)
            if plan.direct {
                do {
                    let reader = try await client.openMP4(plan, token: token)
                    try Task.checkCancellation()
                    engine.load(reader, resumeAt: plan.seconds) { $0 == token }
                } catch {
                    try Task.checkCancellation()
                    guard routing.snapshot.transportEpoch == epoch else { throw EmbyFailure.network }
                    plan = try await client.negotiate(account, item: item, source: choice.source,
                        audio: choice.audio, subtitle: choice.subtitle, compatible: true)
                }
            }
            if !plan.direct {
                let relay = try await client.openHLS(plan, token: token)
                guard !Task.isCancelled else { relay.stop(); return }
                engine.load(relay, for: token, resumeAt: plan.seconds)
            }
            status = plan.direct ? "原文件播放" : "服务器兼容流"
            while !Task.isCancelled {
                guard routing.snapshot.transportEpoch == epoch else {
                    status = "网络已切换，请关闭后重新播放。"
                    break
                }
                if engine.problem != nil { status = "无法播放，请切换兼容流或更换版本。"; break }
                if engine.ended { status = "已播完"; break }
                if engine.ready && !engine.isSeeking { sample(client, plan) }
                try await Task.sleep(for: .milliseconds(500))
            }
        } catch {
            if !Task.isCancelled { status = EmbyAccess.explain(error) }
        }
        finish()
    }

    private func sample(_ client: EmbyClient, _ plan: EmbyPlayback) {
        let now = Sample(seconds: engine.position, paused: !engine.playing)
        if !started {
            guard engine.playing else { return }
            started = true
            last = now
            let (stream, continuation) = AsyncStream<Sample>.makeStream(bufferingPolicy: .bufferingNewest(2))
            updates = continuation
            reportTask = Task { [weak self] in
                var final = now
                do { try await client.report(plan, event: .start, seconds: max(plan.seconds, now.seconds), paused: false) }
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
        if let updates {
            let time = engine.ended && engine.duration > 0 ? engine.duration : engine.position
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
            if session.syncError { Text("部分播放进度未同步。") }
        }
        .padding(.vertical)
        .task { await session.run(client, account: account, item: item, choice: choice) }
        .onDisappear { session.finish() }
    }
}
