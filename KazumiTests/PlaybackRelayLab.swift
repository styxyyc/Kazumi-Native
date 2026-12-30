#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import AVFoundation
import Foundation
import Synchronization
@testable import Kazumi
@testable import KazumiCore

/// The trusted upstream is replaced, but the player, listener, HTTP framing,
/// playlist parser and all AVFoundation selection/seek operations are real.
private final class OwnedHLS: HLSFetching {
    static let master = "master.example.org"
    static let video = "video.example.org"
    static let parts = "segments.example.org"

    let read: @Sendable (String) async throws -> Data
    let visited = Mutex<Set<String>>([])
    let closed = Mutex(false)

    let expiredRequests = Mutex(0)
    let expires: Bool

    init(_ read: @escaping @Sendable (String) async throws -> Data, expires: Bool = false) {
        self.read = read
        self.expires = expires
    }

    func send(_ request: URLRequest, limit: Int) async throws -> HLSResponse {
        guard !closed.withLock({ $0 }), let url = request.url, url.host() == Self.expectedHost(for: url),
            request.httpMethod == "GET", url.scheme == "https", url.path == "/" + url.lastPathComponent,
            request.value(forHTTPHeaderField: "Referer") == "https://" + PlaybackFixture.host + "/",
            request.value(forHTTPHeaderField: "Origin") == nil,
            request.value(forHTTPHeaderField: "User-Agent") == "KazumiFixture/1.0",
            request.value(forHTTPHeaderField: "Authorization") == nil,
            request.value(forHTTPHeaderField: "Cookie") == nil,
            ["m3u8", "mp4", "m4s", "vtt"].contains(url.pathExtension)
        else { throw PlaybackProbeFailure("测试来源收到错误的地址或请求头") }
        if expires && url.lastPathComponent == "2.m4s" {
            expiredRequests.withLock { $0 += 1 }
            return HLSResponse(data: Data(), status: 410, proxyObserved: true)
        }
        var data = try await read(url.lastPathComponent)
        if url.lastPathComponent == "Tracks.m3u8" {
            let text = String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: "Dusk.m3u8", with: "https://" + Self.video + "/Dusk.m3u8")
            data = Data(text.utf8)
        } else if url.lastPathComponent == "Dusk.m3u8" {
            let text = String(decoding: data, as: UTF8.self)
                .components(separatedBy: "\n")
                .map { $0.hasSuffix(".m4s") ? "https://" + Self.parts + "/" + $0 : $0 }
                .joined(separator: "\n")
            data = Data(text.utf8)
        }
        guard data.count <= limit else { throw MediaError.tooLarge }
        _ = visited.withLock { $0.insert(url.lastPathComponent) }
        // Simulate only the upstream HTTPS transport and its proxy observation.
        return HLSResponse(data: data, status: 200, proxyObserved: true)
    }

    private static func expectedHost(for url: URL) -> String {
        let file = url.lastPathComponent
        if file == "Dusk.m3u8" || file == "init.mp4" { return video }
        if file.hasSuffix(".m4s"), file.first?.isNumber == true { return parts }
        return master
    }

    func stop() { closed.withLock { $0 = true } }
}

extension PlaybackLab {
    func proxyMP4Selection() async throws {
        let previous = CatalogRouting.shared.route
        let proxy = try CatalogProxy(kind: .http, host: "127.0.0.1", port: 18374)
        CatalogRouting.shared.select(.proxy(proxy))
        defer { CatalogRouting.shared.select(previous) }

        // Road A starts with a trailer. Road B lists the episodes backwards.
        let seed = try await automaticQueue()
        let attempts = Mutex<[PlaybackToken]>([])
        let denied = PlaybackFailure(.manifest, .init(.policy, proxy: true))
        let open: PlaybackStartupCoordinator.OpenRelay = { grant in
            guard grant.snapshot.route == .proxy(proxy), grant.root.path == "/b/2.m3u8" else {
                throw PlaybackProbeFailure("回环收到了错误的剧集或代理配置")
            }
            attempts.withLock { $0.append(grant.token) }
            // A real policy denial after selection must still stop immediately.
            throw denied
        }
        let session = PlaybackSession(queue: seed, openRelay: open)
        defer { session.stop() }
        session.start(app)
        try await Self.wait("未处理首条 MP4") { session.failure != nil }
        try Self.check(
            session.currentRoad == 1 && session.track.number == 2 && session.failure == denied
                && session.mp4ToConfirm == nil && attempts.withLock({ $0 }) == [session.playbackToken]
                && session.engine.player.currentItem == nil,
            "未按集号选中 HLS，或代理拒绝后仍在播放")

        var unconfirmed = seed
        unconfirmed.lookup = nil
        let selected = PlaybackSession(queue: unconfirmed, openRelay: open)
        defer { selected.stop() }
        selected.start(app)
        try await Self.wait("未手选且有多条线路时未提示代理限制") { selected.failure != nil }
        try Self.check(
            selected.currentRoad == 0 && selected.failure == PlaybackFailure(.preparing, .init(.policy, proxy: true))
                && selected.mp4ToConfirm == nil && attempts.withLock({ $0.count }) == 1
                && selected.engine.player.currentItem == nil,
            "清空查找记录不等于手选，也不应替换来源或绕过代理")

        // Extend only road A so the owned clip can finish and advance from episode 2 to 3.
        let track = seed.tracks[seed.initial]
        guard let rule = track.rule, let binding = seed.binding else {
            throw PlaybackProbeFailure("缺少测试线路")
        }
        let road = seed.roads[0]
        let third = SourceEpisode(name: "第 3 集", url: try WebAddress.checked("/a/3.mp4", relativeTo: rule.base))
        var only = try Playlist.provider(
            seed.request, rule: rule, match: binding,
            roads: [.init(name: road.name, episodes: road.episodes + [third])])
        only.lookup = seed.lookup
        app.library.edit(show) { $0.record(.init(episode: 2, elapsed: 11.5, duration: 40)) }
        let original = app.resolveTrack
        defer { app.resolveTrack = original }
        var requests: [PlayTrack] = []
        app.resolveTrack = { [sample] track in
            let first = !requests.contains(track)
            requests.append(track)
            return first ? track.url : sample
        }
        let match = PlaybackSession(queue: only, openRelay: open)
        defer { match.stop() }
        match.start(app)
        match.play(false)
        try await Self.wait("唯一 MP4 未等待确认") { match.issue != nil }
        guard let token = match.mp4ToConfirm else { throw PlaybackProbeFailure("未能确认原集") }
        try Self.check(
            requests == [track] && match.engine.player.currentItem == nil && match.resolvedURL == nil
                && match.issue?.contains(track.episodeLabel) == true && match.issue?.contains(track.provider) == true
                && !match.queue.manualRuleSelection && match.recoveryPosition == 11.5,
            "确认前已请求播放、未注明本集来源或丢失进度")
        match.confirmMP4(token)
        let current = match.playbackToken
        match.confirmMP4(token)
        try await Self.wait("确认后未就绪") { match.engine.ready && !match.engine.isSeeking || match.failure != nil }
        try Self.check(
            current != token && match.playbackToken == current && match.mp4ToConfirm == nil
                && match.queue.id == only.id && match.queue.manualRuleSelection && match.queue.lookup == nil
                && requests == [track, track] && attempts.withLock({ $0.count }) == 1
                && match.engine.ready && !match.engine.intendsPlayback && abs(match.engine.position - 11.5) < 0.15,
            "确认后重复请求、切换来源或丢失暂停和进度")

        match.seek(to: 39)
        match.play(true)
        try await Self.wait("片尾未自动进入第 3 集") { match.track.number == 3 && !match.resolving }
        guard let next = match.mp4ToConfirm else { throw PlaybackProbeFailure("第 3 集未等待单独确认") }
        let nextTrack = match.track
        match.confirmMP4(token)
        try Self.check(
            next.episode == 3 && match.mp4ToConfirm == next && !match.queue.manualRuleSelection
                && match.issue?.contains("第 3 集") == true && match.issue?.contains(nextTrack.provider) == true
                && nextTrack.url == third.url && requests == [track, track, nextTrack]
                && match.engine.player.currentItem == nil && match.resolvedURL == nil,
            "连播沿用了上集授权、显示错误的线路或提前打开媒体")
        match.confirmMP4(next)
        let started = match.playbackToken
        match.confirmMP4(next)
        try await Self.wait("第 3 集确认后未播放") { match.engine.playing || match.failure != nil }
        try Self.check(
            match.engine.playing && started != next && match.playbackToken == started
                && match.track == nextTrack && match.queue.id == only.id
                && match.mp4ToConfirm == nil && match.queue.manualRuleSelection && match.queue.lookup == nil
                && requests == [track, track, nextTrack, nextTrack] && attempts.withLock({ $0.count }) == 1,
            "本集确认后重复打开、重查来源或播放了其他集")
    }

    func relayPlayback(expiring: Bool = false, read: @escaping @Sendable (String) async throws -> Data) async throws
    {
        var fields = try PlaybackFixture.makeRule("本机分轨").raw.object
        let base = "https://" + PlaybackFixture.host + "/"
        fields["useWebview"] = .bool(true)
        fields["referer"] = .string(base)
        fields["userAgent"] = .string("KazumiFixture/1.0")
        let rule = try SourceRule(.object(fields))
        try app.ruleStore.install([rule])
        let number = expiring ? 2 : 1
        let page = try WebAddress.checked(base + "play/" + String(number))
        let url = try WebAddress.checked("https://" + OwnedHLS.master + "/Tracks.m3u8")
        let previous = CatalogRouting.shared.route
        let resolve = app.resolveTrack
        let proxy = try CatalogProxy(kind: .http, host: "127.0.0.1", port: 18374)
        CatalogRouting.shared.select(.proxy(proxy))
        defer {
            app.resolveTrack = resolve
            CatalogRouting.shared.select(previous)
        }
        let resolutions = Mutex(0)
        app.resolveTrack = { track in
            if track.url.isFileURL { return track.url }
            guard track.url == page, track.number == number, track.rule == rule else { throw MediaError.badAddress }
            guard expiring else { return url }
            let revision = resolutions.withLock {
                $0 += 1; return $0
            }
            return try WebAddress.checked("https://" + OwnedHLS.video + "/Dusk.m3u8?r=" + String(revision))
        }
        guard
            let cookie = HTTPCookie(properties: [
                .domain: PlaybackFixture.host, .path: "/", .name: "fixture", .value: "site", .secure: "TRUE",
            ])
        else { throw PlaybackProbeFailure("未能创建站内验证状态") }
        let count = try await RuleConnections.shared.acceptVerification(
            [cookie], for: rule, at: page, epoch: CatalogRouting.shared.snapshot.transportEpoch)
        try Self.check(count == 1, "未写入站内验证状态")
        var tracks = [PlayTrack(number: number, name: "测试分轨", url: page, rule: rule, provider: rule.name)]
        if !expiring {
            tracks.append(PlayTrack(number: 2, name: "本地文件", url: sample, rule: nil, provider: "本机"))
        }
        var queue = Playlist(request: PlayRequest(show, number: number), tracks: tracks, initial: 0)
        if expiring {
            var binding = RuleBinding(ruleID: rule.id, source: "/show/1", title: show.title, road: 0)
            binding.requiresExplicitNumbers = true
            queue.binding = binding
            queue.lookup = lookup()
        }
        let fixture = OwnedHLS(read, expires: expiring)
        let replacement = OwnedHLS(read)
        let session = PlaybackSession(
            queue: queue,
            openRelay: { grant in
                guard grant.snapshot.route == .proxy(proxy) else {
                    throw PlaybackProbeFailure("回环未使用指定代理策略")
                }
                let client = fixture.closed.withLock { $0 } ? replacement : fixture
                return try await PlaybackRelay.open(
                    origin: HLSOrigin(grant: grant, routing: .shared, client: client))
            })
        let engine = session.engine
        engine.player.isMuted = true
        defer { session.stop() }
        #if os(macOS)
        let host = MacVideoLayerHost()
        let container = CALayer()
        container.bounds = CGRect(x: 0, y: 0, width: 960, height: 540)
        host.display(engine.surface, player: engine.player, in: container, fill: false)
        defer { host.detach() }
        #else
        engine.surface.player = engine.player
        #endif
        session.start(app)
        if expiring {
            let old = session.playbackToken
            try await Self.wait("分片过期后未能刷新同一集", timeout: .seconds(30)) {
                fixture.closed.withLock { $0 } && engine.usesRelay && engine.ready && !engine.isSeeking
                    && engine.playing
            }
            let resumed = engine.position
            let saved = app.library.entries[show.id]?.progress[number]?.elapsed ?? 0
            try Self.check(
                saved >= 7 && abs(resumed - saved) < 1.5 && session.track.number == number && !session.accepts(old)
                    && session.resolvedURL?.query == "r=2" && fixture.expiredRequests.withLock { $0 } == 1,
                "分片失效后提前重开、重复请求或丢失续播点")
            try await Self.wait("刷新后没有越过失效分片") { engine.playing && engine.position > max(10, resumed + 0.5) }
            try Self.check(resolutions.withLock { $0 } == 2, "重复解析同一次故障")
            print("KAZUMI_EXPIRY saved=\(saved) resumed=\(resumed) expired=1 refresh=1 retired=1")
            return
        }
        try await Self.wait("未进入受控播放", timeout: .seconds(12)) {
            session.issue != nil || (engine.playing && engine.subtitles.count == 2 && engine.audio.count == 2)
        }
        if let failure = session.failure {
            throw PlaybackProbeFailure("回环失败 " + failure.stage.rawValue + " " + failure.reason.kind.rawValue)
        }
        guard engine.usesRelay, !session.allowsExport, session.castURL == nil,
            !engine.player.allowsExternalPlayback,
            let asset = engine.player.currentItem?.asset as? AVURLAsset, asset.url.host() == "127.0.0.1",
            session.resolvedURL == url
        else { throw PlaybackProbeFailure("媒体出口或外发边界错误") }
        let current = engine.player.currentItem
        current?.preferredForwardBufferDuration = 1
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: ProcessInfo.processInfo)
        try await Self.wait("电源状态变化后未刷新缓冲目标") {
            let power = ProcessInfo.processInfo
            let target = PlaybackNetwork.forwardBuffer(
                CatalogRouting.shared.snapshot.path, lowPower: power.isLowPowerModeEnabled,
                thermal: power.thermalState)
            return current?.preferredForwardBufferDuration == target
        }
        try Self.check(engine.player.currentItem === current && engine.usesRelay, "更新缓冲时替换了播放项")
        engine.select(1, subtitles: false)
        engine.select(0, subtitles: true)
        session.seek(to: 8)
        try await Self.wait("定位后未播放音轨与字幕") {
            !engine.isSeeking && engine.position > 8 && engine.audioIndex == 1 && engine.subtitleIndex == 0
        }
        let frame = try await Self.decodedTime(engine, after: 8)
        try await Self.wait("回环未收到独立音轨、视频与字幕请求") {
            let paths = fixture.visited.withLock { $0 }
            return paths.contains("init.mp4") && paths.contains("silence.mp4")
                && paths.contains(where: { $0.hasPrefix("audio") && $0.hasSuffix(".m4s") })
                && paths.contains(where: { $0.hasSuffix(".vtt") })
        }
        let diagnostics = app.network.playback
        let rows = diagnostics?.summary ?? []
        for stage in [PlaybackStage.manifest, .segment, .firstFrame, .progress] {
            try Self.check(
                rows.contains { $0.step == .playback(stage) && $0.result == .observed },
                "缺少回环诊断阶段 " + stage.rawValue)
        }
        try Self.check(
            rows.contains { $0.step == .playback(.audio) && $0.result == .notObserved },
            "静音样片不能确认声音")
        let connection = CatalogRouting(.proxy(proxy))
        session.play(false)
        session.scrubbing(true)
        let confirmed = engine.position
        let length = engine.duration
        session.seeking = 4
        connection.observe(.init(status: .unsatisfied, interfaces: []))
        session.networkChanged(configurationChanged: false, snapshot: connection.snapshot)
        session.cancelScrubbing()
        try Self.check(
            fixture.closed.withLock { $0 } && !engine.ready && engine.player.currentItem == nil
                && engine.duration == length && session.recoveryPosition == confirmed && !session.allowsExport,
            "切网后取消拖动改变了续播点或未注销旧回环")

        session.scrubbing(true)
        session.seeking = 4
        session.scrubbing(false)
        try Self.check(
            session.failure?.reason.kind == .offline && session.recoveryPosition == 4
                && app.library.entries[show.id]?.progress[1]?.elapsed == 4
                && !engine.isSeeking && !engine.intendsPlayback && engine.player.currentItem == nil,
            "离线拖动丢失了离线提示、定位或暂停状态")
        connection.observe(.init(status: .satisfied, interfaces: [.wifi]))
        session.networkChanged(configurationChanged: false, snapshot: connection.snapshot)
        try Self.check(
            session.issue == nil && engine.waitingForConnection && !session.resolving
                && !engine.intendsPlayback && engine.player.currentItem == nil
                && session.track.number == number && session.recoveryPosition == 4,
            "重连后仍提示离线，或未保持原集、定位和暂停状态")
        session.toggle()
        try Self.check(session.recoveryPosition == 4, "打开新回环时丢失了定位")
        var firstReady: Double?
        var firstSettled: Double?
        var firstPlaying: Double?
        do {
            try await Self.wait("新回环未从确认的位置续播", timeout: .seconds(12)) {
                guard engine.usesRelay, engine.ready else { return false }
                if firstReady == nil { firstReady = engine.position }
                guard !engine.isSeeking else { return false }
                if firstSettled == nil { firstSettled = engine.position }
                guard engine.playing else { return false }
                if firstPlaying == nil { firstPlaying = engine.position }
                return session.track.number == number && abs(engine.position - 4) < 1.5
            }
        } catch {
            print(
                "KAZUMI_REOPEN ready=\(firstReady ?? -1) settled=\(firstSettled ?? -1) playing=\(firstPlaying ?? -1)"
                    + " position=\(engine.position) media=\(engine.player.currentTime().seconds)"
                    + " seek=\(engine.isSeeking) status=\(engine.player.timeControlStatus.rawValue)"
                    + " failure=\(session.failure?.reason.kind.rawValue ?? "-")")
            throw error
        }
        let resumedFrame = try await Self.decodedTime(engine, after: 4)
        let old = session.playbackToken
        session.select(1, fromBeginning: true)
        try await Self.wait("切集后本地文件未播放") { session.engine.playing && session.track.number == 2 }
        try Self.check(
            !session.accepts(old) && !engine.usesRelay && replacement.closed.withLock { $0 },
            "旧回环未随切集注销")
        try Self.check(
            app.network.playback !== diagnostics
                && app.network.playback?.summary.allSatisfy { $0.target == .local && !$0.proxyObserved } == true,
            "上一集的诊断记录污染本地播放")
        print(
            "KAZUMI_RELAY decoded=\(frame) audio=2 text=2 scoped=1 cdn=1 simulated_proxy=1 retired=1"
                + " resumed=\(firstPlaying ?? -1) resumed_frame=\(resumedFrame)")
    }
}
#endif
