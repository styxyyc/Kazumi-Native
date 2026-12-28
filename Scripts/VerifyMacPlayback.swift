// Link only the Debug library. No NSApplication, test host, windows,
// remote commands, audio output or on-disk user library. Only explicit
// --loopback, --verify-rule-index and --verify-mac-picks checks use the network.
import AVFoundation
import Foundation
import KazumiCore
import QuartzCore
@testable import Kazumi

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

@main @MainActor
struct VerifyMacPlayback {
    static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message) }
    }

    private static func eventually(_ message: String, seconds: Int = 6, until predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !predicate() {
            if ContinuousClock.now >= deadline { throw Failure(message) }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    private static func settings() throws {
        let suite = "MacPlaybackCheck-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw Failure("无法隔离偏好设置") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = URL.temporaryDirectory.appending(path: suite + ".json")
        let store = RuleStore(file: file, defaults: defaults)
        try check(!store.macPreviewsAllowed, "试播应默认关闭")
        try check(store.macRecoveryAllowed, "卡顿恢复应独立启用")
        store.automaticMatching = true
        store.macCompareSources = true
        try check(RuleStore(file: file, defaults: defaults).macPreviewsAllowed, "未保存试播偏好")
        store.automaticMatching = false
        try check(!store.macPreviewsAllowed && !store.macRecoveryAllowed, "停用自动匹配后仍允许试播")
        store.macCompareSources = false
        store.automaticMatching = true
        try check(!store.macPreviewsAllowed, "关闭试播后仍允许试播")
        try check(RuleStore(file: file, defaults: defaults).macRecoveryAllowed, "关闭起播比较影响了卡顿恢复")
        store.macAutoRecovery = false
        try check(!RuleStore(file: file, defaults: defaults).macRecoveryAllowed, "没有保存卡顿恢复偏好")
        defaults.removeObject(forKey: "macAutoRecovery")
        try check(!RuleStore(file: file, defaults: defaults).macRecoveryAllowed, "忽略了旧版本明确关闭的选择")
    }

    // Reading the player's own decode output needs no screen recording.
    // A moving time counter alone does not rule out a black frame.
    private static func decodedFrame(_ engine: AppleEngine, after seconds: Double) async throws -> [UInt8] {
        guard let item = engine.player.currentItem else { throw Failure("没有可采样的视频") }
        let format = CVPixelFormatType(rawValue: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: .init(pixelFormatTypes: [format]))
        output.suppressesPlayerRendering = false
        item.add(output)
        defer { item.remove(output) }
        let deadline = ContinuousClock.now + .seconds(4)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(35))
            let point = item.currentTime()
            guard point.isNumeric, point.seconds > seconds, output.hasNewPixelBuffer(forItemTime: point) else { continue }
            let frame = output.pixelBufferAndDisplayTime(forItemTime: point)
            guard let buffer = frame.pixelBuffer, frame.itemTimeForDisplay.isNumeric,
                abs(frame.itemTimeForDisplay.seconds - point.seconds) < 0.5 else { continue }
            let samples: [UInt8] = try buffer.withUnsafeBuffer { raw in
                guard CVPixelBufferGetWidth(raw) == 1280, CVPixelBufferGetHeight(raw) == 720,
                    CVPixelBufferLockBaseAddress(raw, .readOnly) == kCVReturnSuccess
                else { throw Failure("视频帧尺寸或格式异常") }
                defer { CVPixelBufferUnlockBaseAddress(raw, .readOnly) }
                guard let plane = CVPixelBufferGetBaseAddressOfPlane(raw, 0) else { throw Failure("没有视频亮度数据") }
                let bytes = CVPixelBufferGetBytesPerRowOfPlane(raw, 0)
                var values: [UInt8] = []
                for y in stride(from: 30, to: 720, by: 60) {
                    for x in stride(from: 40, to: 1280, by: 80) {
                        values.append(plane.load(fromByteOffset: bytes * y + x, as: UInt8.self))
                    }
                }
                return values
            }
            try check(samples.count == 192 && Set(samples).count > 8 && (samples.max() ?? 0) > 40, "只读到了空白或黑色画面")
            return samples
        }
        throw Failure("换线后无法读取与播放器时钟对应的解码画面")
    }

    static func isolatedApp(_ file: URL, rules: RuleStore? = nil,
                                    transport: any RuleTransport = PlaybackFixture()) -> AppModel {
        let offline = Discovery(cache: nil, observePath: false) { _ in throw URLError(.notConnectedToInternet) }
        return AppModel(store: file, rules: rules ?? RuleStore(), transport: transport, discovery: offline)
    }

    private static func exerciseNavigation() throws {
        let app = isolatedApp(LocalFiles.root.appending(path: "navigation.json"))
        let workspace = MacWorkspace(app: app)
        let item = Destination.show(Show.personal(title: "导航测试"))
        workspace.show(.home)
        let home = workspace.browserPath
        home.wrappedValue = [item]
        app.sheet = .open
        workspace.goBack(in: home)
        try check(workspace.homePath == [item], "弹窗后面的详情页被返回")
        app.sheet = nil
        workspace.goBack(in: nil)
        try check(workspace.homePath == [item], "非浏览窗口接管了返回")
        workspace.goBack(in: home)
        try check(workspace.homePath.isEmpty, "关闭弹窗后不能返回")
        home.wrappedValue = [item]
        app.openLibrary(.history)
        let history = workspace.browserPath
        history.wrappedValue = [item]
        home.wrappedValue = []
        try check(workspace.homePath == [item], "后台页面的迟到更新清空了首页路径")
        workspace.goBack(in: history)
        workspace.goBack(in: history)
        try check(app.libraryPath == [.history], "返回丢失了侧栏历史入口")
        app.openLibrary(.group("片单"))
        history.wrappedValue = [item]
        try check(app.libraryPath == [.group("片单")], "旧的返回操作改动了当前片单")
        for tab: MainTab in [.search, .schedule, .library] {
            workspace.show(tab)
            let path = workspace.browserPath
            path.wrappedValue = [item, item]
            workspace.goBack(in: path)
            try check(path.wrappedValue == [item], "单次返回越过了一层")
        }
        print("导航逻辑通过。弹窗、失焦、关闭后返回、保留历史入口、切换片单与延迟回写。")
    }

    private static func exerciseLibrary(_ url: URL) async throws {
        let store = LocalFiles.root.appending(path: "exercise.json")
        let workspace = MacWorkspace(app: isolatedApp(store))
        let app = workspace.app
        let show = Show.personal(title: "暮色湖畔", count: 2)
        let source = LocalFiles.root.appending(path: "originals", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let files = [1, 2].map { source.appending(path: "第 \($0) 集.mp4") }
        for f in files { try FileManager.default.copyItem(at: url, to: f) }
        try await app.importFiles(files, to: show, from: 1)
        app.play(show, episode: 1)
        if app.playback == nil { app.sheetClosed() }
        guard let queue = app.playback else { throw Failure("未生成本地队列") }
        workspace.play(queue)
        defer { workspace.closePlayer() }
        guard let session = workspace.player else { throw Failure("没有播放会话") }
        workspace.play(queue)
        try check(workspace.player === session, "重复打开产生了第二个会话")
        try await eventually("本地首集未就绪") { session.engine.playing }
        try check(!session.engine.player.allowsExternalPlayback && session.engine.player.isMuted &&
            !session.engine.player.preventsDisplaySleepDuringVideoPlayback, "后台检查不应接管系统媒体")
        session.play(false)
        session.seek(to: 11.5)
        session.select(1)
        try await eventually("切换到第二集失败") { session.track.number == 2 && session.engine.playing }
        session.play(false)
        session.seek(to: 17)
        session.modal(true)
        session.modal(false)
        try check(!session.engine.intendsPlayback, "关闭面板不应恢复已经暂停的视频")
        workspace.closePlayer()
        workspace.closePlayer()
        try await app.flushLibrary()
        try check(workspace.player == nil && app.playback == nil, "关闭后仍存在播放会话")
        let reopened = MacWorkspace(app: isolatedApp(store))
        guard let entry = reopened.app.library.entries[show.id], let one = entry.progress[1], let two = entry.progress[2]
        else { throw Failure("无法从新媒体库读回两集进度") }
        try check(abs(one.elapsed - 11.5) <= 0.5 && abs(two.elapsed - 17) <= 0.5 && entry.nextEpisode == 2,
                  "进度写入了错误的分集")
        reopened.app.play(show)
        guard let resume = reopened.app.playback else { throw Failure("未生成续播队列") }
        reopened.play(resume)
        defer { reopened.closePlayer() }
        guard let resumed = reopened.player else { throw Failure("无法续播") }
        try await eventually("续播未回到第二集的 17 秒") {
            resumed.engine.playing && resumed.track.number == 2 && (16.5...19).contains(resumed.engine.position)
        }
        resumed.play(false)
        resumed.seek(to: 23)
        resumed.save()
        try await reopened.app.flushLibrary()
        let refreshed = try LibraryDisk.load(store).entries[show.id]
        try check(abs((refreshed?.progress[2]?.elapsed ?? 0) - 23) < 0.5, "退出前没有等待进度落盘")
        reopened.closePlayer()
        try await reopened.app.flushLibrary()
        let original = try Data(contentsOf: url)
        for f in files { try check(try Data(contentsOf: f) == original, "导入改动了视频原件") }
        let damaged = LocalFiles.root.appending(path: "unreadable.json")
        let bytes = Data("{".utf8)
        try bytes.write(to: damaged)
        let protected = isolatedApp(damaged)
        protected.edit(show) { $0.favorite = true }
        do { try await protected.flushLibrary(); throw Failure("写入损坏媒体库时没有报错") }
        catch is MediaError {}
        try check(try Data(contentsOf: damaged) == bytes, "读取失败时覆盖了原件")
        print("播放会话通过。导入两集、切集、暂停、关窗、重读 11.5/17 秒、续播、退出前保存 23 秒及损坏原文件保护。")
    }

    private static func exerciseSources(_ url: URL) async throws {
        let rules = RuleStore(file: LocalFiles.root.appending(path: "fixture-rules.json"))
        try rules.install([PlaybackFixture.makeRule()])
        rules.automaticMatching = true
        let show = Show(id: 42, title: PlaybackFixture.title, episodeCount: 2)
        let request = PlayRequest(show, number: 2)
        let file = LocalFiles.root.appending(path: "sources.json")
        let app = isolatedApp(file, rules: rules)
        let workspace = MacWorkspace(app: app)
        defer { workspace.closePlayer() }

        func newQueue() async throws -> Playlist {
            let search = PlaybackLookup(
                request: request, binding: nil, store: rules, transport: PlaybackFixture(), lastSuccessful: nil)
            guard let queue = try await search.next(), queue.roads.count == 2,
                queue.binding?.requiresExplicitNumbers == true, queue.tracks[queue.initial].number == 2
            else { throw Failure("受控来源未识别两条同集线路") }
            return queue
        }
        func start(_ queue: Playlist) throws -> PlaybackSession {
            app.start(queue)
            workspace.play(queue)
            guard let session = workspace.player else { throw Failure("未创建选源会话") }
            return session
        }

        // The fixture only parses in-memory responses. Every media request
        // is resolved to the same verified, local, silent file.
        var paths: [String] = []
        app.resolveTrack = { track in
            guard track.number == 2 else { throw Failure("试播选中了错误的分集") }
            paths.append(track.url.path)
            if track.url.path.hasPrefix("/a/") { try await Task.sleep(for: .seconds(3)) }
            return url
        }
        app.edit(show) { $0.record(PlaybackMark(episode: 2, elapsed: 9, duration: 40)) }
        rules.macCompareSources = true
        let selected = try start(try await newQueue())
        try await eventually("反序备用线路没有接管") { selected.engine.playing && selected.sourcePerformance != nil }
        try check(selected.track.number == 2 && selected.track.url.path == "/b/2.m3u8", "换线时集号偏移")
        try check(Set(paths) == ["/a/2.mp4", "/b/2.m3u8"], "试播越过两条已确认的线路")
        try check((8.5...12).contains(selected.engine.position), "试播没有在第 2 集的续播位置出画")
        try check(app.playback?.id == selected.queue.id, "会话切换线路后资料库仍持有旧队列")
        selected.play(false)
        workspace.closePlayer()
        try check(app.playback == nil, "换源后关窗未清除队列")

        paths.removeAll()
        app.resolveTrack = { track in
            paths.append(track.url.path)
            if paths.count <= 2 { try await Task.sleep(for: .seconds(4)) }
            return url
        }
        let changing = try start(try await newQueue())
        try await eventually("没有开始两路试播") { paths.count == 2 }
        rules.macCompareSources = false
        changing.macPreviewSettingChanged()
        try await eventually("关闭试播后没有回到原线路") { changing.engine.playing }
        try check(!changing.comparingSources && changing.sourcePerformance == nil && paths.count == 3,
                  "停用试播后仍使用了过期测量结果")
        workspace.closePlayer()

        paths.removeAll()
        app.resolveTrack = { track in paths.append(track.url.path); return url }
        let single = try start(try await newQueue())
        try await eventually("单线路无法起播") { single.engine.playing }
        try check(paths.count == 1 && single.sourcePerformance == nil, "关闭试播没有限制为单线路")
        workspace.closePlayer()
        rules.macCompareSources = true
        var manual = try await newQueue()
        manual.lookup = nil
        paths.removeAll()
        let manualSession = try start(manual)
        try await eventually("指定线路无法起播") { manualSession.engine.playing }
        try check(paths.count == 1 && manualSession.sourcePerformance == nil, "手选来源仍触发试播")
        workspace.closePlayer()

        paths.removeAll()
        app.resolveTrack = { track in
            paths.append(track.url.path)
            try? await Task.sleep(for: .seconds(1))
            return url
        }
        let closing = try start(try await newQueue())
        try await eventually("关闭前没有开始比较") { paths.count == 2 }
        workspace.closePlayer()
        try await Task.sleep(for: .milliseconds(180))
        try check(workspace.player == nil && app.playback == nil && closing.engine.player.currentItem == nil,
                  "关闭后的迟到结果重新启动了播放")
        try await app.flushLibrary()
        print("离线选源通过。反序线路仍选第 2 集，续播 9 秒，覆盖关闭试播、手选、关闭窗口和取消后的迟到结果。")
    }

    private struct RecoveryTransport: RuleTransport {
        static let backup = "回归 · 第二来源"
        func load(_ request: URLRequest, for rule: SourceRule) async throws -> Data {
            guard rule.name == Self.backup else { throw MediaError.unexpectedData }
            if request.url?.path == "/show/42" {
                return Data("""
                    <html><body><ul>
                    <li><a href="/other/wrong.mp4">预告</a></li>
                    <li><a href="/other/2.mp4">第 2 集</a></li>
                    <li><a href="/other/1.mp4">第 1 集</a></li>
                    </ul></body></html>
                    """.utf8)
            }
            return try await PlaybackFixture().load(request, for: PlaybackFixture.makeRule())
        }
    }

    private enum Scenario: String { case stall, resume, provider, pause, scrub, unavailable, wrongCut, disable }

    private static func exerciseRecovery(port: UInt16, scenario: Scenario) async throws {
        guard let base = URL(string: "http://127.0.0.1:\(port)/") else { throw Failure("回环地址无效") }
        let name = scenario.rawValue
        let originalResumes = scenario == .resume
        let crossSource = scenario == .provider
        let expected = crossSource ? "/other/2.mp4" : "/b/2.m3u8"
        let rules = RuleStore(file: LocalFiles.root.appending(path: name + "-rules.json"))
        try rules.install([PlaybackFixture.makeRule()])
        rules.automaticMatching = true
        rules.macCompareSources = false
        try check(rules.macRecoveryAllowed && !rules.macPreviewsAllowed, "两种试播放在了一起")
        let show = Show(id: 42, title: PlaybackFixture.title, episodeCount: 2)
        let file = LocalFiles.root.appending(path: name + "-history.json")
        let app = isolatedApp(file, rules: rules, transport: RecoveryTransport())
        let workspace = MacWorkspace(app: app)
        let search = PlaybackLookup(
            request: PlayRequest(show, number: 2), binding: nil, store: rules, transport: PlaybackFixture(),
            lastSuccessful: nil)
        guard var queue = try await search.next() else { throw Failure("无法构建断流测试队列") }
        if crossSource {
            queue.roads = Array(queue.roads.prefix(1))
            try rules.install([PlaybackFixture.makeRule(RecoveryTransport.backup)])
        }
        @MainActor final class RecoveryProbe {
            var started = false
            var attempts = 0
            var cancelled = false
        }
        let probe = RecoveryProbe()
        app.resolveTrack = { track in
            guard track.number == 2 else { throw Failure("备用线路越过目标集号") }
            if track.url.path == "/a/2.mp4" { return base.appending(path: name + ".m3u8") }
            guard probe.started, track.url.path == expected else { throw MediaError.status(503) }
            probe.attempts += 1
            if originalResumes || scenario == .disable || scenario == .pause || scenario == .scrub {
                do { try await Task.sleep(for: .seconds(7)) } catch { probe.cancelled = true; throw error }
            }
            if scenario == .unavailable || scenario == .wrongCut {
                try await Task.sleep(for: .milliseconds(250))
                if scenario == .unavailable { throw MediaError.status(503) }
                return base.appending(path: "short.m3u8")
            }
            return base.appending(path: "Dusk.m3u8")
        }
        app.start(queue)
        workspace.play(queue)
        guard let session = workspace.player else { throw Failure("断流测试无法起播") }
        let host = MacVideoLayerHost()
        let container = CALayer()
        container.bounds = CGRect(x: 0, y: 0, width: 960, height: 540)
        defer { workspace.closePlayer(); host.detach() }
        let engine = session.engine
        let original = engine.player
        let old = engine.surface
        host.display(old, player: original, in: container, fill: false)
        do {
            try await eventually("断流前的媒体未起播", seconds: 12) { session.engine.playing }
        } catch {
            print(name, "ready", engine.ready, "clock", engine.position, "duration", engine.duration,
                  "status", original.timeControlStatus.rawValue, "range", original.currentItem?.loadedTimeRanges ?? [],
                  "issue", session.issue ?? "none", "track", session.track.url.path)
            throw error
        }
        try check(session.sourcePerformance == nil && probe.attempts == 0, "未卡顿就抢先试播")
        probe.started = true
        let before = try await decodedFrame(engine, after: 1)
        try await eventually("未在第 3 个分片遇到预期断流", seconds: 16) {
            engine.position > 6 && original.timeControlStatus == .waitingToPlayAtSpecifiedRate
        }
        let firstWait = original.currentTime().seconds
        try await eventually("断流后未比较备用线路", seconds: 10) { probe.attempts == 1 }
        let checkpoint = original.currentTime().seconds
        let loadedEnd = original.currentItem?.loadedTimeRanges.last?.timeRangeValue.end.seconds ?? 0
        print("首次等待", firstWait, "冻结点", checkpoint, "上次采样", engine.position, "缓冲末端", loadedEnd)
        // The player may advance past the segment boundary before reporting
        // a stall. Verify the actual clock and the saved position separately.
        try check(checkpoint.isFinite && checkpoint > 6 && abs(engine.position - checkpoint) < 0.3 &&
            original.timeControlStatus == .waitingToPlayAtSpecifiedRate && session.recoveringSource,
            "试播没有保留卡顿现场")
        if scenario == .unavailable || scenario == .wrongCut {
            try await eventually("失败的备用线路没有结束", seconds: 15) { !session.recoveringSource }
            try await Task.sleep(for: .seconds(1))
            try check(engine.player === original && engine.surface === old && probe.attempts == 1,
                      "不可用或剪辑不符的源接管了原视频")
            print(scenario == .wrongCut ? "已拒绝时长相差 20 秒的不同剪辑。" : "备用源失败，保留原播放器并避免立即重试。")
            return
        } else if scenario == .pause || scenario == .scrub {
            if scenario == .pause { session.play(false) } else { session.scrubbing(true) }
            try await eventually("手动操作后仍在试播") { probe.cancelled }
            try check(engine.player === original && !session.recoveringSource && original.rate == 0,
                      "暂停或拖动后自动切换或恢复了播放")
            print(scenario == .pause ? "手动暂停已取消试播，播放器保持暂停。" : "开始拖动后已取消试播，保持原进度。")
            return
        } else if scenario == .disable {
            rules.macAutoRecovery = false
            session.macPreviewSettingChanged()
            try await eventually("关闭自动恢复后仍在试播") { probe.cancelled }
            try check(engine.player === original && !session.recoveringSource, "关闭设置后切换了线路")
            print("试播中关闭卡顿恢复，已停止查找并保留原播放器。")
            return
        } else if originalResumes {
            let config = URLSessionConfiguration.ephemeral
            config.urlCredentialStorage = nil
            config.httpCookieStorage = nil
            let client = URLSession(configuration: config)
            defer { client.invalidateAndCancel() }
            let (data, _) = try await client.data(from: base.appending(path: "release"))
            try check(data == Data("ok".utf8), "恢复回环分片失败")
            try await eventually("原线路恢复后仍在尝试切换") {
                probe.cancelled && engine.playing && engine.position > checkpoint + 0.4
            }
            try check(engine.player === original && engine.surface === old && !session.recoveringSource,
                      "原线路恢复后仍被备用线路替换")
        } else {
            try await eventually("备用线路未从断流位置接管", seconds: 12) {
                engine.player !== original && engine.playing && engine.position > checkpoint + 0.25
            }
            print("备用线路开始推进", engine.position, "已保存", app.library.entries[show.id]?.progress[2]?.elapsed ?? 0)
            try check(abs(engine.position - checkpoint) < 0.95, "实际换线点偏离冻结点")
            try check(abs((app.library.entries[show.id]?.progress[2]?.elapsed ?? 0) - checkpoint) < 1,
                      "换线时没有保存冻结点")
            host.display(engine.surface, player: engine.player, in: container, fill: false)
            try check(session.track.url.path == expected && old.superlayer == nil, "没有切换到正确的备用视频层")
            if crossSource {
                try check(session.track.rule?.name == RecoveryTransport.backup, "没有切换到第二来源")
                print("原站仅一条线路，已从第二来源按集号找到第 2 集。")
            }
        }
        let after = try await decodedFrame(engine, after: checkpoint + 0.25)
        try check(before != after && engine.position < checkpoint + 4 && session.track.number == 2 && probe.attempts == 1,
                  "恢复后黑屏、跳集、重复尝试或丢失进度")
        session.play(false)
        workspace.closePlayer()
        try await app.flushLibrary()
        let saved = try LibraryDisk.load(file).entries[show.id]
        try check((saved?.progress[2]?.resume ?? 0) > checkpoint && saved?.progress[1] == nil, "断流恢复后没有写回第 2 集")
        print(originalResumes ? "原线路恢复后已取消试播，保留原播放器和视频层。" : "第 2 集第三分片断流，已从原进度切换到备用线路并继续解码。")
    }

    private static func verify(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        try check(url.isFileURL && url.lastPathComponent == "Dusk.mp4", "只能使用随包样片")
        try check(try await asset.loadTracks(withMediaType: .audio).isEmpty, "测试资源必须没有音轨")
        try settings()
        try exerciseNavigation()
        let engine = AppleEngine(preferences: MediaPreferences(audio: .automatic, subtitles: .off))
        let host = MacVideoLayerHost()
        let container = CALayer()
        container.bounds = CGRect(x: 0, y: 0, width: 960, height: 540)
        defer { engine.stop(); host.detach() }
        engine.player.preventsDisplaySleepDuringVideoPlayback = false
        engine.player.allowsExternalPlayback = false
        engine.player.volume = 0.375
        engine.player.isMuted = true
        engine.speed = 1.25
        try check(host.display(engine.surface, player: engine.player, in: container, fill: false), "未装入初始画面")
        var frames: [[UInt8]] = []
        for seconds in [7.0, 19.0] {
            let old = engine.surface
            let target = MediaPreview.Target(position: seconds, previousDuration: 0, intro: 0, heightLimit: 0, speed: 1.25)
            let preview = try await MediaPreview.prepare(url: url, userAgent: nil, target: target, began: .now)
            try check(preview.layer.isReadyForDisplay && preview.player.isMuted, "静音试播没有出画")
            try check(engine.adopt(preview, referer: nil), "无法接管试播")
            engine.player.allowsExternalPlayback = false
            try check(host.display(engine.surface, player: engine.player, in: container, fill: false), "未替换画面")
            try check(old.superlayer == nil && container.sublayers?.count == 1, "上一条线路的画面未卸载")
            try check(host.video === preview.layer && host.video?.player === engine.player, "播放器与画面不同步")
            try check(engine.player.isMuted && engine.player.volume == 0.375, "静音或音量丢失")
            try check(engine.player.defaultRate == 1.25 && !engine.player.preventsDisplaySleepDuringVideoPlayback,
                      "倍速或播放偏好丢失")
            try await eventually("接管后画面或播放时钟未推进") {
                engine.ready && engine.position > seconds + 0.35 && engine.surface.isReadyForDisplay
            }
            frames.append(try await decodedFrame(engine, after: seconds))
            engine.setPlaying(false)
            try check(engine.position < seconds + 3, "接管时丢失续播位置")
            container.bounds = CGRect(x: 0, y: 0, width: 650, height: 366)
            host.layout()
            try check(host.video?.frame == container.bounds, "视频层没有跟随尺寸更新")
            try check(!host.display(engine.surface, player: engine.player, in: container, fill: true),
                      "只更换裁切模式时不应替换视频层")
            try check(host.video?.videoGravity == .resizeAspectFill && !engine.intendsPlayback, "裁切改变了暂停状态")
            try check(!engine.adopt(preview, referer: nil), "不应重复接管同一个播放器")
        }
        try check(frames[0] != frames[1], "两次接管的解码画面完全相同")
        let replacement = MacVideoLayerHost()
        let other = CALayer()
        replacement.display(engine.surface, player: engine.player, in: other, fill: false)
        host.detach()
        try check(engine.surface.superlayer === other, "旧视图卸载时移除了新视图的画面")
        replacement.detach()
        try check(engine.surface.superlayer == nil, "最终画面没有卸载")
        print("离线试播通过。7 秒和 19 秒各采样 192 个亮度点，画面不同，缩放、音量、倍速和暂停状态正确。")
        try await exerciseLibrary(url)
        try await exerciseSources(url)
    }

    static func main() async {
        do {
            let arguments = CommandLine.arguments
            guard arguments.count >= 3, LocalFiles.verifyingPlayback, LocalFiles.hostsUnitTests,
                LocalFiles.root.deletingLastPathComponent().standardizedFileURL == URL.temporaryDirectory.standardizedFileURL,
                LocalFiles.root.lastPathComponent.hasPrefix("KazumiUnit-"),
                UserDefaults.kazumi !== UserDefaults.standard
            else { throw Failure("未隔离测试环境") }
            let root = LocalFiles.root
            defer {
                try? FileManager.default.removeItem(at: root)
                let domain = (Bundle.main.bundleIdentifier ?? "app.kazuminative.viewer") + ".tests." + root.lastPathComponent
                UserDefaults.kazumi.removePersistentDomain(forName: domain)
            }
            if arguments.count == 4, arguments[2] == "--loopback", let port = UInt16(arguments[3]), port > 1023 {
                for scenario in [Scenario.stall, .provider, .resume, .pause, .scrub, .unavailable, .wrongCut, .disable] {
                    try await exerciseRecovery(port: port, scenario: scenario)
                }
            } else if arguments.count == 3, arguments[2] == "--verify-rule-index" {
                try await verifyRuleIndex()
            } else if arguments.count == 4, arguments[2] == "--verify-mac-picks", let bundle = Bundle(path: arguments[3]) {
                try await liveRulePicks(bundle: bundle)
            } else if arguments.count == 4, let bundle = Bundle(path: arguments[3]) {
                try await verifyTracking()
                try await verifyBrowsing(bundle: bundle)
                try await verify(URL(fileURLWithPath: arguments[2]))
            } else {
                throw Failure("检查参数错误")
            }
        } catch {
            print("播放器后台验证失败", error)
            exit(1)
        }
    }
}
