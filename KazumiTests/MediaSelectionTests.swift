#if DEBUG && targetEnvironment(simulator)
import AVFoundation
import KazumiCore
import Metal
import SwiftUI
import XCTest
@testable import Kazumi

@MainActor
final class MediaSelectionTests: XCTestCase {
    private func fixture(_ path: String) throws -> URL {
        try XCTUnwrap(URL(string: "http://127.0.0.1:18374/" + path))
    }

    private func requireFixture() async throws {
        let url = try fixture("ready")
        let data = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 2)).0
        try XCTSkipUnless(data == Data("kazumi-local-v1".utf8), "需要本机 OfflineFixture 服务")
    }

    func testOnlineEnhancementFollowsTheNativeSurface() async throws {
        try await requireFixture()
        let unified = MTLCreateSystemDefaultDevice()?.hasUnifiedMemory == true
        let url = try fixture("Master.m3u8")
        let track = PlayTrack(number: 1, name: "样片", url: url, rule: nil, provider: "回环样片")
        let session = PlaybackSession(queue: Playlist(request: PlayRequest(show), tracks: [track], initial: 0))
        let engine = session.engine
        engine.player.isMuted = true
        let rotation = PlaybackRotation()
        func surface() -> VideoSurface {
            VideoSurface(
                player: engine.player, video: engine.surface, fill: session.fill, picture: session.picture,
                resolution: engine.resolution, enhanceOnline: session.enhanceOnlineVideo,
                rotation: rotation, handleKey: nil)
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = try XCTUnwrap(scenes.compactMap(\.keyWindow).first)
        let host = UIHostingController(rootView: surface())
        host.view.frame = CGRect(x: 0, y: 0, width: 800, height: 450)
        window.addSubview(host.view)
        defer {
            host.view.removeFromSuperview()
            session.picture.stop()
            engine.stop()
        }
        engine.load(url)
        try await PlaybackLab.wait("等待回环样片") { engine.ready && engine.playing }
        let item = try XCTUnwrap(engine.player.currentItem)
        let layer = engine.surface
        let parent = try XCTUnwrap(layer.superlayer)
        let view = try XCTUnwrap(parent.delegate as? VideoSurface.LayerView)
        func extraOutputs() -> Int { item.outputs.filter { $0 is AVPlayerItemVideoOutput }.count }
        let before = extraOutputs()
        XCTAssertFalse(engine.resolution.enhanceOnline)
        XCTAssertEqual(engine.resolution.onlineDisplay, .original)
        XCTAssertFalse(session.enhanceOnlineVideo)
        XCTAssertFalse(view.subviews.contains { $0 is SDRVideoSurface })

        engine.resolution.enhanceOnline = true
        XCTAssertTrue(session.enhanceOnlineVideo)
        session.fill.toggle()
        host.rootView = surface()
        try await PlaybackLab.wait("等待切换画幅") {
            layer.videoGravity == (session.fill ? .resizeAspectFill : .resizeAspect)
        }
        func overlays() -> [SDRVideoSurface] { view.subviews.compactMap { $0 as? SDRVideoSurface } }
        if unified {
            try await PlaybackLab.wait("等待增强视图挂载") { !overlays().isEmpty }
            XCTAssertEqual(overlays().count, 1)
            XCTAssertLessThanOrEqual(extraOutputs(), before + 1)
            let overlay = try XCTUnwrap(overlays().first)
            let frame = host.view.frame
            host.view.frame.size = CGSize(width: 256, height: 144)
            host.view.layoutIfNeeded()
            try await PlaybackLab.wait("小窗口未报告无需放大") { engine.resolution.onlineDisplay == .noScale }
            XCTAssertEqual(overlay.alpha, 0)
            XCTAssertEqual(extraOutputs(), before)
            XCTAssertTrue(engine.resolution.enhanceOnline)

            host.view.frame = frame
            host.view.layoutIfNeeded()
            try await PlaybackLab.wait("恢复画幅后显示状态与增强层不符") {
                switch engine.resolution.onlineDisplay {
                case .noScale: false
                case .enhanced: overlay.alpha == 1
                default: overlay.alpha == 0
                }
            }
            if case let .enhanced(source, surface) = engine.resolution.onlineDisplay {
                XCTAssertEqual(source, item.presentationSize)
                XCTAssertEqual(surface, overlay.drawableSize)
            }
        } else {
            XCTAssertTrue(overlays().isEmpty)
            XCTAssertEqual(extraOutputs(), before)
            XCTAssertEqual(engine.resolution.onlineDisplay, .original)
        }
        print("HLS 统一内存", unified, "增强视图", overlays().count, "取帧输出增量", extraOutputs() - before,
              "实际显示", engine.resolution.onlineDisplay)
        XCTAssertTrue(engine.player.currentItem === item)
        XCTAssertNil(item.videoComposition)

        engine.resolution.enhanceOnline = false
        host.rootView = surface()
        try await PlaybackLab.wait("等待移除额外输出") {
            overlays().isEmpty && extraOutputs() == before
        }
        XCTAssertTrue(layer.superlayer === parent)
        XCTAssertTrue(engine.player.currentItem === item)
        XCTAssertEqual(engine.resolution.onlineDisplay, .original)

        engine.resolution.enhanceOnline = true
        host.rootView = surface()
        if unified { try await PlaybackLab.wait("等待重新挂载") { !overlays().isEmpty } }
        engine.load(try fixture("Dusk.mp4"))
        host.rootView = surface()
        try await PlaybackLab.wait("等待切换普通视频") {
            engine.ready && engine.player.currentItem !== item && extraOutputs() == before && overlays().isEmpty
        }
        XCTAssertFalse(session.enhanceOnlineVideo)
        XCTAssertTrue(engine.resolution.enhanceOnline)
        XCTAssertEqual(engine.resolution.onlineDisplay, .original)
    }

    func testFirstFrameAndMeasuredRateAtResumePoint() async throws {
        try await requireFixture()
        let target = MediaPreview.Target(position: 14, previousDuration: 40, intro: 0, heightLimit: 720, speed: 1)
        let view = VideoSurface.LayerView(frame: CGRect(x: 0, y: 0, width: 352, height: 198))
        for path in ["Dusk.mp4", "Master.m3u8"] {
            let url = try fixture(path)
            let preview = try await MediaPreview.prepare(url: url, userAgent: nil, target: target, began: .now)
            XCTAssertTrue(preview.player.isMuted)
            XCTAssertEqual(preview.player.rate, 0)
            XCTAssertEqual(preview.player.currentTime().seconds, 14, accuracy: 0.5)
            XCTAssertGreaterThan(preview.performance.startup, 0)
            XCTAssertGreaterThan(preview.performance.throughput ?? 0, 0)
            XCTAssertGreaterThan(preview.performance.mediaRate ?? 0, 0)
            XCTAssertTrue(preview.canTakeOver(target))
            // A decoded, buffered frame is still unsafe when the stream
            // cannot sustain playback or belongs to a different cut.
            let limited = MediaPreview(
                player: preview.player, layer: preview.layer, url: url, point: preview.point,
                performance: SourcePerformance(startup: 0.1, throughput: 1_800_000, mediaRate: 2_000_000))
            XCTAssertFalse(limited.canTakeOver(target))
            let otherCut = MediaPreview.Target(
                position: 14, previousDuration: 80, intro: 0, heightLimit: 720, speed: 1)
            XCTAssertFalse(preview.canTakeOver(otherCut))
            let engine = AppleEngine()
            defer { engine.stop() }
            XCTAssertTrue(preview.layer.isReadyForDisplay)
            XCTAssertTrue(engine.adopt(preview, referer: nil))
            XCTAssertTrue(engine.surface === preview.layer)
            XCTAssertTrue(engine.surface.player === preview.player)
            XCTAssertTrue(engine.player === preview.player)
            let old = view.video
            view.install(engine.surface)
            view.layoutIfNeeded()
            XCTAssertNil(old?.superlayer)
            XCTAssertTrue(view.video === preview.layer)
            XCTAssertEqual(view.video?.frame, view.bounds)
            XCTAssertTrue(view.video?.isReadyForDisplay == true)
            XCTAssertFalse(engine.player.isMuted)
            let deadline = ContinuousClock.now + .seconds(4)
            while engine.position < 14.2 && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertTrue(engine.playing)
            XCTAssertGreaterThan(engine.position, 14)
        }
    }

    private struct FixtureRules: RuleTransport {
        let twoRoads: Bool
        func load(_ request: URLRequest, for rule: SourceRule) async throws -> Data {
            let url = try XCTUnwrap(request.url)
            guard url.host() == PlaybackFixture.host else { throw MediaError.badAddress }
            switch url.path {
            case "/search":
                return Data(RuleExample.results.utf8)
            case "/show/42":
                let roads =
                    twoRoads
                    ? RuleExample.episodes
                    : "<html><ul><li><a href='/a/1.mp4'>EP01</a></li><li><a href='/a/2.mp4'>EP02</a></li></ul></html>"
                return Data(roads.utf8)
            default: throw MediaError.badAddress
            }
        }
    }

    private let show = Show(id: 15364, title: PlaybackFixture.title, episodeCount: 2)
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    private func makeApp(_ names: [String], roads: Bool = false) throws -> AppModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: folder.lastPathComponent))
        let store = RuleStore(file: folder.appending(path: "rules.json"), defaults: defaults)
        try store.install(names.map(PlaybackFixture.makeRule))
        return AppModel(
            store: folder.appending(path: "library.json"), rules: store, transport: FixtureRules(twoRoads: roads),
            discovery: Discovery(cache: nil, observePath: false))
    }

    private func clean() {
        UserDefaults.standard.removePersistentDomain(forName: folder.lastPathComponent)
        try? FileManager.default.removeItem(at: folder)
    }

    private func wait(_ label: String, seconds: Int = 10, until condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(seconds)
        while !condition() {
            guard ContinuousClock.now < end else { throw MediaError.message("超时：" + label) }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func begin(_ app: AppModel, episode: Int = 2) async throws -> PlaybackSession {
        app.play(show, episode: episode)
        try await wait("分集匹配") { !app.resolving }
        let queue = try XCTUnwrap(app.playback)
        XCTAssertEqual(queue.binding?.ruleID, app.ruleStore.enabled.first?.id)
        let session = PlaybackSession(queue: queue)
        session.start(app)
        return session
    }

    func testFirstSegmentFailureLosesToPlayableGETDespiteHEADStatus() async throws {
        try await requireFixture()
        let broken = try fixture("NoOpening.m3u8")
        let playable = try fixture("GetOnly.m3u8")
        for (url, expected) in [(broken, 200), (playable, 405)] {
            var request = URLRequest(url: url, timeoutInterval: 2)
            request.httpMethod = "HEAD"
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, expected)
        }

        let app = try makeApp(["首段失效", "可播线路"])
        defer { clean() }
        app.resolveTrack = { $0.rule?.id == "首段失效" ? broken : playable }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("首段失败后同集备用线路出画") {
            session.engine.playing && session.engine.surface.isReadyForDisplay && session.engine.position > 0.2
        }
        XCTAssertEqual(session.track.number, 2)
        XCTAssertEqual(session.resolvedURL, playable)
        XCTAssertEqual(app.ruleStore.lastSuccessfulID, "可播线路")
        XCTAssertNotNil(session.sourcePerformance)
    }

    func testBandwidthCanOutweighSmallFirstFrameAdvantage() async throws {
        try await requireFixture()
        let paced = try fixture("Paced.mp4"), fast = try fixture("Dusk.mp4")
        let target = MediaPreview.Target(position: 0, previousDuration: 0, intro: 0, heightLimit: 0, speed: 1)
        let first = try await MediaPreview.prepare(url: paced, userAgent: nil, target: target, began: .now)
        first.player.replaceCurrentItem(with: nil)
        let measured = try XCTUnwrap(first.performance.throughput)
        print("限速试播", first.performance)
        XCTAssertGreaterThan(measured, 0.5e6)
        XCTAssertLessThan(measured, 4e6)

        let app = try makeApp(["先出画", "高带宽"])
        defer { clean() }
        app.resolveTrack = { track in
            if track.rule?.id == "先出画" { return paced }
            try await Task.sleep(for: .milliseconds(400))
            return fast
        }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("比较不同下载带宽") { session.engine.playing }
        let winner = try XCTUnwrap(session.sourcePerformance)
        print("带宽优先", winner)
        XCTAssertEqual(session.track.rule?.id, "高带宽")
        XCTAssertGreaterThan(winner.throughput ?? 0, measured)
        XCTAssertGreaterThan(winner.startup, 0.4)
    }

    func testDecoderStillMeasuringBandwidthIsReusedWithoutResolvingAgain() async throws {
        try await requireFixture()
        let app = try makeApp(["前台", "备选"])
        defer { clean() }
        let primary = try fixture("Dusk.mp4"), backup = try fixture("Paced.mp4")
        var resolutions = 0
        app.resolveTrack = { track in
            if track.rule?.id == "前台" { return primary }
            resolutions += 1
            try await Task.sleep(for: .milliseconds(220))
            return backup
        }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("主线路先交付") { session.engine.playing }
        XCTAssertEqual(session.track.rule?.id, "前台")
        XCTAssertTrue(session.standby.active)
        try await wait("保留仍在测速的播放器") { session.standby.ready != nil }
        let preview = try XCTUnwrap(session.standby.ready?.preview)
        XCTAssertEqual(resolutions, 1)
        XCTAssertTrue(preview.player.isMuted)
        XCTAssertEqual(preview.player.rate, 0)
        XCTAssertEqual(preview.url, backup)
        XCTAssertTrue(session.engine.playing)
    }

    func testSlowerMatchWithFasterVideoWinsAtSavedPosition() async throws {
        try await requireFixture()
        let app = try makeApp(["先匹配", "快视频"])
        defer { clean() }
        let slow = try fixture("Slow.mp4"), fast = try fixture("Dusk.mp4")
        app.resolveTrack = { $0.rule?.id == "先匹配" ? slow : fast }
        app.library.edit(show) { $0.record(.init(episode: 2, elapsed: 14, duration: 40)) }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("首帧") { session.engine.playing && session.engine.position > 14 }
        XCTAssertEqual(session.track.rule?.id, "快视频")
        XCTAssertEqual(session.resolvedURL, fast)
        XCTAssertEqual(session.track.number, 2)
        XCTAssertLessThan(session.engine.position, 16)
        XCTAssertGreaterThan(session.sourcePerformance?.throughput ?? 0, 0)
        XCTAssertEqual(app.ruleStore.lastSuccessfulID, "快视频")
        XCTAssertEqual(app.library.entries[show.id]?.binding?.ruleID, "快视频")
    }

    func testAutomaticRoadSelectionAndManualOverride() async throws {
        try await requireFixture()
        let app = try makeApp(["两路"], roads: true)
        defer { clean() }
        let slow = try fixture("Slow.mp4"), fast = try fixture("Dusk.mp4")
        app.resolveTrack = { $0.url.path.hasPrefix("/a") ? slow : fast }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("选择更快的线路") { session.engine.playing }
        XCTAssertEqual(session.currentRoad, 1)
        XCTAssertEqual(session.track.number, 2)
        session.play(false)
        session.seek(to: 12)
        app.resolveTrack = { _ in fast }
        session.switchRoad(0)
        try await wait("切回手选线路") { session.engine.ready }
        XCTAssertEqual(session.currentRoad, 0)
        XCTAssertEqual(session.engine.position, 12, accuracy: 0.3)
        XCTAssertNil(session.sourcePerformance)
        XCTAssertFalse(session.engine.intendsPlayback)
    }

    func testThreeStuckMediaResolversLeaveTimeForFourthSource() async throws {
        let app = try makeApp(["甲", "乙", "丙", "可用"])
        defer { clean() }
        let local = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        var active = 0
        var peak = 0
        var cancelled = 0
        app.resolveTrack = { track in
            active += 1
            peak = max(active, peak)
            defer { active -= 1 }
            if track.rule?.id != "可用" {
                do { try await Task.sleep(for: .seconds(20)) } catch {
                    cancelled += 1
                    throw error
                }
            }
            return local
        }
        let start = ContinuousClock.now
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("第四路可用") { session.engine.playing }
        XCTAssertEqual(session.track.rule?.id, "可用")
        XCTAssertEqual(session.track.number, 2)
        XCTAssertEqual(peak, 3)
        XCTAssertEqual(cancelled, 3)
        XCTAssertEqual(active, 0)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(8))
    }

    func testRotationKeepsAnAlmostReadyCandidateAndTriesTheFourth() async throws {
        let app = try makeApp(["即将就绪", "超时甲", "超时乙", "无效"])
        defer { clean() }
        let local = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        var started: [String] = []
        var active = 0
        var peak = 0
        app.resolveTrack = { track in
            let name = try XCTUnwrap(track.rule?.id)
            started.append(name)
            active += 1
            peak = max(peak, active)
            defer { active -= 1 }
            switch name {
            case "即将就绪":
                try await Task.sleep(for: .milliseconds(4290))
                return local
            case "无效": throw MediaError.status(503)
            default:
                try await Task.sleep(for: .seconds(20))
                throw URLError(.timedOut)
            }
        }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("保留四秒后才出画的候选") { session.engine.playing }
        XCTAssertEqual(peak, 3)
        XCTAssertEqual(active, 0)
        XCTAssertTrue(started.contains("无效"))
        XCTAssertEqual(started.filter { $0 == "即将就绪" }.count, 1)
        XCTAssertEqual(session.track.rule?.id, "即将就绪")
        XCTAssertGreaterThan(try XCTUnwrap(session.sourcePerformance).startup, 4)
    }

    func testRotationDoesNotRestartLastWorkingSiteAfterLateMatch() async throws {
        let app = try makeApp(["先匹配", "上次成功", "无响应", "无效甲", "无效乙"])
        defer { clean() }
        let request = PlayRequest(show, number: 2)
        let lookup = PlaybackLookup(
            request: request, binding: nil, store: app.ruleStore, transport: app.ruleTransport,
            lastSuccessful: "上次成功")
        let first = try XCTUnwrap(app.ruleStore.enabled.first)
        let initial = try await lookup.attempt(first)
        let seed = try XCTUnwrap(initial)
        let movie = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        var starts: [String] = []
        let selection = SourceSelection(
            search: lookup,
            resolve: { track in
                let id = try XCTUnwrap(track.rule?.id)
                starts.append(id)
                if id == "上次成功" {
                    try await Task.sleep(for: .milliseconds(4250))
                    return movie
                }
                if !id.hasPrefix("无效") { try await Task.sleep(for: .seconds(20)) }
                throw MediaError.badAddress
            },
            target: .init(position: 0, previousDuration: 0, intro: 0, heightLimit: 0, speed: 1),
            excluding: [], blocked: [])
        let result = try await selection.best(seed: seed)
        XCTAssertEqual(result?.queue.binding?.ruleID, "上次成功")
        XCTAssertEqual(starts.filter { $0 == "上次成功" }.count, 1)
        XCTAssertTrue(starts.contains("无效甲"))
    }

    func testStaleStandbyRetriesItsExactRoadOnceAheadOfUnprovenSites() async throws {
        let app = try makeApp(["主站", "未试甲", "未试乙", "未试丙", "已出画"], roads: true)
        defer { clean() }
        let request = PlayRequest(show, number: 2)
        let lookup = PlaybackLookup(
            request: request, binding: nil, store: app.ruleStore, transport: app.ruleTransport, lastSuccessful: nil)
        let rules = app.ruleStore.enabled
        let first = try await lookup.attempt(rules[0])
        let seed = try XCTUnwrap(first)
        let last = try await lookup.attempt(rules[4])
        let original = try XCTUnwrap(last)
        var binding = try XCTUnwrap(original.binding)
        binding.road = 1
        binding.roadName = nil
        let queue = try Playlist.provider(request, rule: rules[4], match: binding, roads: original.roads)
        let route = try XCTUnwrap(SourceSelection.Route(queue.binding))
        let movie = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        func target(_ position: Double) -> MediaPreview.Target {
            .init(position: position, previousDuration: 40, intro: 0, heightLimit: 720, speed: 1)
        }
        let standby = PlaybackStandby()
        standby.start()
        let old = try await MediaPreview.prepare(url: movie, userAgent: nil, target: target(4), began: .now)
        standby.keepForRetry(.init(queue: queue, preview: old))
        // Lose the old decoder during an advance seek, leaving just its road.
        old.player.replaceCurrentItem(with: nil)
        standby.prepare(inherited: true) {
            guard let next = try? await old.aligned(to: target(21)) else { return nil }
            return .init(queue: queue, preview: next)
        }
        let work = try XCTUnwrap(standby.pending)
        let failed = await work.value
        XCTAssertNil(failed)
        XCTAssertFalse(standby.active)
        let retry = try XCTUnwrap(standby.takeRetry())
        XCTAssertNil(standby.takeRetry())
        XCTAssertNil(retry.lookup)
        var tried: [String] = []
        func race(blocked: Set<SourceSelection.Route> = []) -> SourceSelection {
            SourceSelection(
                search: lookup,
                resolve: { track in
                    tried.append(track.provider)
                    guard track.rule?.id == "已出画", track.url.path == "/b/2.m3u8" else {
                        throw MediaError.status(503)
                    }
                    return movie
                }, target: target(21), excluding: [], blocked: blocked)
        }
        let result = try await race().best(seed: seed, prefetch: true, avoiding: [route], retry: retry)
        let recovered = try XCTUnwrap(result)
        XCTAssertEqual(recovered.queue.binding?.road, 1)
        XCTAssertEqual(recovered.queue.tracks[recovered.queue.initial].number, 2)
        XCTAssertTrue(recovered.preview.canTakeOver(target(21)))
        XCTAssertFalse(recovered.preview.player === old.player)
        XCTAssertEqual(tried.filter { $0.hasPrefix("已出画") }.count, 1)
        XCTAssertLessThanOrEqual(tried.count, 3)
        tried.removeAll()
        let rejected = try await race(blocked: [route]).best(seed: seed, prefetch: true, retry: retry)
        XCTAssertNil(rejected)
        XCTAssertFalse(tried.contains("已出画 · 线路 2"))
        standby.keepForRetry(recovered)
        XCTAssertNil(standby.takeRetry(now: .now + .seconds(301)))
        standby.reset()
        standby.keepForRetry(recovered)
        standby.validate(now: .now) { _ in false }
        XCTAssertFalse(standby.active)
        XCTAssertNil(standby.takeRetry())
        standby.keepForRetry(recovered)
        recovered.preview.player.replaceCurrentItem(with: nil)
        standby.validate(now: .now) { _ in true }
        XCTAssertFalse(standby.active)
        XCTAssertEqual(standby.takeRetry()?.binding?.road, 1)
        standby.rememberInterruptedSeek(queue)
        standby.start()
        XCTAssertNil(standby.takeRetry())
    }

    func testLateStandbyFinishesOnlyOneDecoderWithoutStartingMorePages() async throws {
        try await requireFixture()
        let app = try makeApp(["正播", "限速视频", "未解析网页"])
        defer { clean() }
        app.play(show, episode: 2)
        try await wait("分集匹配") { !app.resolving }
        let seed = try XCTUnwrap(app.playback)
        let lookup = try XCTUnwrap(seed.lookup)
        let target = MediaPreview.Target(position: 14, previousDuration: 40, intro: 0, heightLimit: 720, speed: 1)
        let movie = try fixture("Paced.mp4")
        var resolutions = 0
        var pageCancelled = false
        let race = SourceSelection(
            search: lookup,
            resolve: { track in
                resolutions += 1
                if track.rule?.id == "未解析网页" {
                    defer { pageCancelled = Task.isCancelled }
                    try await Task.sleep(for: .seconds(18))
                    throw MediaError.unexpectedData
                }
                try await Task.sleep(for: .milliseconds(7700))
                return movie
            }, target: target, excluding: [], blocked: [])
        let start = ContinuousClock.now
        let result = try await race.best(seed: seed, prefetch: true)
        let candidate = try XCTUnwrap(result)
        XCTAssertGreaterThan(ContinuousClock.now - start, .seconds(8))
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(13))
        XCTAssertEqual(candidate.queue.binding?.ruleID, "限速视频")
        XCTAssertTrue(candidate.preview.canTakeOver(target))
        XCTAssertEqual(resolutions, 2)
        XCTAssertTrue(pageCancelled)
        XCTAssertNil(race.interruptedSeek)
    }

    func testColdBackupHasTimeForASeekWithoutExtendingNormalStartup() async throws {
        try await requireFixture()
        let app = try makeApp(["当前", "冷启动"])
        defer { clean() }
        app.play(show, episode: 2)
        try await wait("分集匹配") { !app.resolving }
        let seed = try XCTUnwrap(app.playback)
        let search = try XCTUnwrap(seed.lookup)
        let target = MediaPreview.Target(position: 12, previousDuration: 40, intro: 0, heightLimit: 720, speed: 1)
        let opening = MediaPreview.Target(position: 12, previousDuration: 0, intro: 0, heightLimit: 720, speed: 1)
        XCTAssertEqual(opening.budget, .seconds(8))
        let backup = try fixture("Dusk.mp4")
        let race = SourceSelection(
            search: search,
            resolve: { track in
                XCTAssertEqual(track.number, 2)
                try await Task.sleep(for: opening.budget + .milliseconds(120))
                return backup
            },
            target: target, excluding: [], blocked: [])
        let result = try await race.best(seed: seed)
        let winner = try XCTUnwrap(result)
        XCTAssertEqual(winner.queue.binding?.ruleID, "冷启动")
        XCTAssertTrue(winner.preview.canTakeOver(target))
        XCTAssertEqual(winner.preview.player.currentTime().seconds, 12, accuracy: 0.3)
        XCTAssertGreaterThan(winner.preview.performance.startup, 8)
    }

    func testClosingDuringPreviewDiscardsLateResults() async throws {
        let app = try makeApp(["首选", "候选"])
        defer { clean() }
        let local = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        var started = 0
        var cancelled = 0
        app.resolveTrack = { _ in
            started += 1
            do { try await Task.sleep(for: .seconds(10)) } catch { cancelled += 1 }
            return local
        }
        let session = try await begin(app)
        try await wait("两路试播") { started == 2 }
        session.stop()
        try await wait("取消所有试播") { cancelled == 2 }
        XCTAssertNil(app.ruleStore.lastSuccessfulID)
        XCTAssertNil(app.library.entries[show.id])
        XCTAssertNil(session.engine.player.currentItem)
    }

    func testDisabledMatchingNeverProbesStoredBinding() async throws {
        let app = try makeApp(["保留", "不查询"], roads: true)
        defer { clean() }
        var binding = RuleBinding(ruleID: "保留", source: "/show/42", title: show.title, road: 0)
        binding.requiresExplicitNumbers = true
        app.library.edit(show) { $0.binding = binding }
        app.ruleStore.automaticMatching = false
        let local = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        var calls: [String] = []
        app.resolveTrack = { track in
            calls.append(track.provider)
            return local
        }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("恢复已有绑定") { session.engine.ready }
        XCTAssertEqual(calls, ["保留 · 线路 1"])
        XCTAssertNil(session.sourcePerformance)
    }

    func testPausingCancelsSpeculativeWorkBeforeThePrimaryEverStalls() async throws {
        try await requireFixture()
        let app = try makeApp(["正常播放", "预备中"])
        defer { clean() }
        let fast = try fixture("Dusk.mp4")
        let other = try fixture("Master.m3u8")
        var calls = 0
        var cancelled = false
        app.resolveTrack = { track in
            if track.rule?.id == "正常播放" { return fast }
            calls += 1
            if calls == 1 { throw MediaError.status(503) }
            do { try await Task.sleep(for: .seconds(8)) } catch { cancelled = true }
            return other
        }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("后台准备备用源") { calls == 2 && session.standby.pending != nil }
        let primary = session.engine.player
        XCTAssertTrue(session.engine.playing)
        XCTAssertFalse(session.recoveringSource)
        session.play(false)
        session.seek(to: 16)
        try await wait("停止预备，完成手动跳转") { cancelled && !session.engine.isSeeking }
        XCTAssertTrue(session.engine.player === primary)
        XCTAssertFalse(session.standby.active)
        XCTAssertFalse(session.engine.intendsPlayback)
        XCTAssertEqual(session.engine.position, 16, accuracy: 0.25)
        XCTAssertEqual(app.ruleStore.lastSuccessfulID, "正常播放")
        XCTAssertEqual(app.library.entries[show.id]?.progress[2]?.elapsed ?? 0, 16, accuracy: 0.25)
    }

    func testMeasuredRunnerUpStaysPausedAndIsDroppedWhenDisabled() async throws {
        try await requireFixture()
        let app = try makeApp(["正播", "次选"])
        defer { clean() }
        let video = try fixture("Dusk.mp4")
        let alternative = try fixture("Master.m3u8")
        var attempts = 0
        app.resolveTrack = { track in
            if track.rule?.id == "正播" { return video }
            attempts += 1
            try await Task.sleep(for: .milliseconds(200))
            return alternative
        }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("两路均已试播") { session.engine.playing && session.standby.ready != nil }
        let candidate = try XCTUnwrap(session.standby.ready)
        let preview = candidate.preview
        XCTAssertEqual(candidate.queue.binding?.ruleID, "次选")
        XCTAssertTrue(preview.player.isMuted)
        XCTAssertFalse(preview.player.allowsExternalPlayback)
        XCTAssertFalse(preview.player.preventsDisplaySleepDuringVideoPlayback)
        XCTAssertFalse(session.engine.player === preview.player)
        XCTAssertEqual(preview.player.rate, 0)
        let point = preview.player.currentTime().seconds
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(preview.player.currentTime().seconds, point, accuracy: 0.1)
        XCTAssertGreaterThan(session.engine.position, 1.5)
        XCTAssertEqual(app.ruleStore.lastSuccessfulID, "正播")
        XCTAssertEqual(attempts, 1, "不重复解析起播时已成功的备用源")
        let planning = PlaybackStandby()
        planning.start()
        planning.keepForRetry(candidate)
        let now = ContinuousClock.now
        planning.didSeek(now: now)
        func target(_ position: Double, _ seconds: Double) -> Double? {
            planning.alignmentPoint(
                position: position, ahead: 120 - position, speed: 1, duration: 180,
                now: now + .seconds(seconds))
        }
        XCTAssertNil(target(102, 0))
        XCTAssertNil(target(102.5, 0.5))
        XCTAssertEqual(target(103, 1), 109)
        XCTAssertNil(target(104, 2))
        XCTAssertEqual(try XCTUnwrap(target(110, 8)), 119.65, accuracy: 0.01)
        XCTAssertNil(target(116, 14))
        session.scrubbing(true)
        session.seeking = 16
        try await Task.sleep(for: .milliseconds(450))
        session.scrubbing(false)
        try await wait("拖动后主视频继续") { session.engine.playing && session.engine.position > 16 }
        XCTAssertTrue(session.standby.ready?.preview.player === preview.player)
        XCTAssertEqual(preview.player.rate, 0)
        XCTAssertEqual(attempts, 1)
        app.ruleStore.standbyPolicy = .off
        try await wait("丢弃备用播放器") { !session.standby.active }
        XCTAssertTrue(session.engine.playing)
        XCTAssertEqual(session.track.rule?.id, "正播")
    }

    func testSeekDuringWarmupKeepsTheRequestAndNeverAdoptsTheOldPoint() async throws {
        try await requireFixture()
        let app = try makeApp(["正播", "备用"])
        defer { clean() }
        let video = try fixture("Dusk.mp4"), alternative = try fixture("Master.m3u8")
        var calls = 0
        app.resolveTrack = { track in
            if track.rule?.id == "正播" { return video }
            calls += 1
            if calls == 1 { throw MediaError.status(503) }
            try await Task.sleep(for: .milliseconds(750))
            return alternative
        }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("开始准备") { session.engine.playing && calls == 2 && session.standby.pending != nil }
        let primary = session.engine.player
        session.seek(to: 16)
        try await wait("拖动后复用请求") {
            session.standby.ready != nil && session.engine.position > 16.2 && session.engine.playing
        }
        let preview = try XCTUnwrap(session.standby.ready?.preview)
        XCTAssertTrue(session.engine.player === primary)
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(preview.player.isMuted)
        XCTAssertEqual(preview.player.rate, 0)
        let target = MediaPreview.Target(
            position: session.engine.player.currentTime().seconds, previousDuration: session.engine.duration,
            intro: 0, heightLimit: 0, speed: 1)
        XCTAssertFalse(preview.canTakeOver(target))
        let aligned = try await preview.aligned(to: target)
        XCTAssertTrue(aligned.canTakeOver(target))
        XCTAssertTrue(aligned.player === preview.player)
        XCTAssertTrue(aligned.layer === preview.layer)
        XCTAssertEqual(aligned.player.currentTime().seconds, target.position, accuracy: 0.2)
        let otherCut = MediaPreview.Target(
            position: target.position, previousDuration: target.previousDuration + 30,
            intro: 0, heightLimit: 0, speed: 1)
        XCTAssertFalse(aligned.canTakeOver(otherCut))
        do {
            _ = try await aligned.aligned(to: otherCut)
            XCTFail("时长明显不同的剪辑不能接管播放")
        } catch {
            XCTAssertTrue(aligned.player.isMuted)
            XCTAssertEqual(aligned.player.rate, 0)
        }
        XCTAssertEqual(app.ruleStore.lastSuccessfulID, "正播")
        try app.ruleStore.enable("备用", false)
        try await wait("停用后立刻丢弃") { !session.standby.active }
        XCTAssertTrue(session.engine.player === primary)
    }

    func testPreparedBackupSeeksToTheFreezeAndReusesItsLayer() async throws {
        try await requireFixture()
        let app = try makeApp(["中断", "接管"])
        defer { clean() }
        let interrupted = try fixture("Wait.m3u8")
        let alternative = try fixture("Dusk.mp4")
        var calls = 0
        app.resolveTrack = { track in
            if track.rule?.id == "中断" { return interrupted }
            calls += 1
            if calls == 1 { throw MediaError.status(503) }
            try await Task.sleep(for: .milliseconds(450))
            return alternative
        }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("正常播放期间完成预备", seconds: 6) { session.standby.ready != nil }
        let preview = try XCTUnwrap(session.standby.ready?.preview)
        let old = session.engine.player
        XCTAssertTrue(session.engine.playing)
        XCTAssertTrue(preview.player.isMuted)
        XCTAssertEqual(preview.player.rate, 0)
        XCTAssertTrue(preview.layer.isReadyForDisplay)
        XCTAssertEqual(app.ruleStore.lastSuccessfulID, "中断")
        try await wait("模拟真实断流", seconds: 14) {
            session.engine.position > 6 && old.timeControlStatus == .waitingToPlayAtSpecifiedRate
        }
        let began = ContinuousClock.now
        let position = old.currentTime().seconds
        try await wait("复用已备好的画面", seconds: 5) {
            session.engine.playing && session.engine.player === preview.player
                && session.engine.player.currentTime().seconds > position + 0.2
        }
        let elapsed = ContinuousClock.now - began
        print("预备后换源耗时", elapsed)
        XCTAssertLessThan(elapsed, .seconds(2.5))
        XCTAssertEqual(calls, 2, "发生卡顿后不需要再次解析")
        XCTAssertTrue(session.engine.surface === preview.layer)
        XCTAssertTrue(session.engine.surface.isReadyForDisplay)
        XCTAssertFalse(session.engine.player.isMuted)
        XCTAssertEqual(session.engine.player.currentTime().seconds, position, accuracy: 0.8)
        XCTAssertEqual(session.track.number, 2)
        XCTAssertEqual(app.library.entries[show.id]?.progress[2]?.elapsed ?? -1, position, accuracy: 0.8)
        XCTAssertEqual(app.ruleStore.lastSuccessfulID, "接管")
    }

    func testPauseAndSeekRejectLateRecovery() async throws {
        try await requireFixture()
        let app = try makeApp(["卡顿", "迟到"])
        // Exercise the on-demand path even when Wi-Fi prefetch is available.
        app.ruleStore.standbyPolicy = .off
        defer { clean() }
        let interrupted = try fixture("Wait.m3u8"), fast = try fixture("Dusk.mp4")
        var attempts = 0
        var cancelled = false
        app.resolveTrack = { track in
            if track.rule?.id == "卡顿" { return interrupted }
            attempts += 1
            if attempts == 1 { throw MediaError.status(503) }
            do { try await Task.sleep(for: .seconds(10)) } catch { cancelled = true }
            return fast
        }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("原线路就绪") { session.engine.ready }
        let original = session.engine.player
        XCTAssertTrue(session.engine.surface.player === original)
        try await wait("卡顿后请求替代线路", seconds: 22) { attempts == 2 }
        XCTAssertTrue(session.recoveringSource)
        session.play(false)
        session.seek(to: 2)
        try await wait("取消迟到的替代线路") { cancelled && !session.engine.isSeeking }
        XCTAssertTrue(session.engine.player === original)
        XCTAssertFalse(session.recoveringSource)
        XCTAssertFalse(session.engine.intendsPlayback)
        XCTAssertEqual(session.engine.position, 2, accuracy: 0.3)
        XCTAssertEqual(session.track.rule?.id, "卡顿")
        XCTAssertEqual(app.ruleStore.lastSuccessfulID, "卡顿")
        XCTAssertEqual(app.library.entries[show.id]?.progress[2]?.elapsed ?? 0, 2, accuracy: 0.3)
    }

    func testInheritedFailureDoesNotUseRetriesAndWarningIsBounded() async throws {
        let standby = PlaybackStandby()
        standby.start()
        let now = ContinuousClock.now + .seconds(60)
        func fail(inherited: Bool = false) async throws {
            standby.prepare(inherited: inherited) { nil }
            let work = try XCTUnwrap(standby.pending)
            _ = await work.value
            XCTAssertFalse(standby.active)
        }
        try await fail(inherited: true)
        try await fail()
        XCTAssertTrue(standby.canPrepare(now: now))
        try await fail()
        XCTAssertFalse(standby.canPrepare(now: now))
        func warning(_ position: Double, _ ahead: Double, _ seconds: Int) -> Double? {
            standby.alignmentPoint(
                position: position, ahead: ahead, speed: 1,
                duration: 200, now: now + .seconds(seconds))
        }
        XCTAssertNil(warning(20, 7, 0))
        XCTAssertNil(warning(21, 6, 1))
        XCTAssertNil(warning(22, 7, 2))
        XCTAssertEqual(try XCTUnwrap(warning(24, 5, 4)), 28.65, accuracy: 0.01)
        try await fail()
        XCTAssertNil(warning(80, 7, 60))
        XCTAssertNil(warning(82, 5, 62))
        XCTAssertFalse(standby.canPrepare(now: now + .seconds(120)))
        standby.start()
        XCTAssertTrue(standby.canPrepare(now: now))
    }

    func testStallCanUseAnUnfinishedWarmupWithoutAnotherLookup() async throws {
        try await requireFixture()
        let app = try makeApp(["中断", "预备中"])
        defer { clean() }
        let interrupted = try fixture("Wait.m3u8"), alternative = try fixture("Dusk.mp4")
        var calls = 0
        @MainActor final class Gate { var open = false }
        let gate = Gate()
        app.resolveTrack = { track in
            if track.rule?.id == "中断" { return interrupted }
            calls += 1
            // The first retry starts a little later, so its bounded
            // prefetch window spans the delayed third segment.
            if calls <= 2 { throw MediaError.status(503) }
            while !gate.open { try await Task.sleep(for: .milliseconds(25)) }
            return alternative
        }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("备用线路准备中") { calls == 3 && session.standby.pending != nil }
        let original = session.engine.player
        try await wait("等待正在准备的备用源") { session.recoveringSource }
        let freeze = original.currentTime().seconds
        gate.open = true
        try await wait("接管刚完成的试播", seconds: 4) {
            session.engine.playing && session.engine.player !== original && session.engine.position > freeze + 0.2
        }
        XCTAssertEqual(calls, 3)
        XCTAssertEqual(session.track.rule?.id, "预备中")
        XCTAssertEqual(session.engine.position, freeze, accuracy: 0.8)
        XCTAssertTrue(session.engine.surface.isReadyForDisplay)
        XCTAssertEqual(app.library.entries[show.id]?.progress[2]?.elapsed ?? 0, freeze, accuracy: 0.8)
    }

    func testBriefStallKeepsTheOriginalAndItsPreparedStandby() async throws {
        try await requireFixture()
        let app = try makeApp(["短暂停顿", "已备好"])
        defer { clean() }
        let interrupted = try fixture("Resume.m3u8"), alternative = try fixture("Dusk.mp4")
        var calls = 0
        app.resolveTrack = { track in
            if track.rule?.id == "短暂停顿" { return interrupted }
            calls += 1
            if calls == 1 { throw MediaError.status(503) }
            return alternative
        }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("提前准备") { session.standby.ready != nil }
        let primary = session.engine.player
        let spare = try XCTUnwrap(session.standby.ready?.preview.player)
        try await wait("确认卡顿期间") {
            session.recoveringSource && session.standby.ready?.preview.player === spare
        }
        let frozen = primary.currentTime().seconds
        _ = try await URLSession.shared.data(from: fixture("release"))
        try await wait("主线路继续播放") {
            session.engine.playing && !session.recoveringSource && session.engine.position > frozen + 0.4
        }
        XCTAssertTrue(session.engine.player === primary)
        XCTAssertTrue(session.standby.ready?.preview.player === spare)
        XCTAssertTrue(spare.isMuted)
        XCTAssertEqual(spare.rate, 0)
        XCTAssertEqual(app.ruleStore.lastSuccessfulID, "短暂停顿")
        XCTAssertEqual(calls, 2)
    }

    func testOriginalSourceCatchingUpCancelsPendingRecovery() async throws {
        try await requireFixture()
        let app = try makeApp(["原线路", "慢备用"])
        defer { clean() }
        let interrupted = try fixture("Resume.m3u8"), fast = try fixture("Dusk.mp4")
        var attempts = 0
        var cancelled = false
        app.resolveTrack = { track in
            if track.rule?.id == "原线路" { return interrupted }
            attempts += 1
            if attempts == 1 { throw MediaError.status(503) }
            do { try await Task.sleep(for: .seconds(6)) } catch { cancelled = true }
            return fast
        }
        let session = try await begin(app)
        defer { session.stop() }
        try await wait("原线路就绪") { session.engine.ready }
        let original = session.engine.player
        XCTAssertTrue(session.engine.surface.player === original)
        // Simulate the system delegate's active state. Keep the external
        // picture-in-picture layer attached until the viewer returns.
        session.picture.active = true
        try await wait("画中画期间断流", seconds: 15) {
            session.engine.position > 6 && original.timeControlStatus == .waitingToPlayAtSpecifiedRate
        }
        try await Task.sleep(for: .seconds(5))
        XCTAssertEqual(attempts, 1)
        XCTAssertFalse(session.recoveringSource)
        session.picture.active = false
        try await wait("退出画中画后试播备用源") { session.recoveringSource && attempts == 2 }
        let before = original.currentTime().seconds
        let response = try await URLSession.shared.data(from: fixture("release"))
        XCTAssertEqual(response.0, Data("resume".utf8))
        try await wait("原视频恢复", seconds: 8) {
            session.engine.playing && session.engine.position > before + 0.5 && cancelled
        }
        XCTAssertTrue(session.engine.player === original)
        XCTAssertFalse(session.recoveringSource)
        XCTAssertEqual(session.track.rule?.id, "原线路")
        XCTAssertEqual(app.ruleStore.lastSuccessfulID, "原线路")
    }

    func testRealStallSwitchesOnlyAfterBackupDecodesSameEpisode() async throws {
        try await requireFixture()
        let app = try makeApp(["分片中断", "备用"])
        defer { clean() }
        let interrupted = try fixture("Wait.m3u8"), fast = try fixture("Dusk.mp4")
        @MainActor final class Backup {
            var available = false
            var requested: [Int] = []
        }
        let backup = Backup()
        app.resolveTrack = { track in
            if track.rule?.id == "分片中断" { return interrupted }
            guard backup.available else { throw MediaError.status(503) }
            backup.requested.append(track.number)
            try await Task.sleep(for: .milliseconds(240))
            return fast
        }
        let session = try await begin(app, episode: 1)
        defer { session.stop() }
        try await wait("首集就绪") { session.engine.ready }
        XCTAssertTrue(session.engine.surface.player === session.engine.player)
        XCTAssertTrue(session.engine.surface.isReadyForDisplay)
        try await wait("首集启动") { session.engine.playing }
        XCTAssertEqual(session.track.rule?.id, "分片中断")
        session.select(1)
        try await wait("第二集就绪") { session.engine.ready }
        XCTAssertTrue(session.engine.surface.player === session.engine.player)
        XCTAssertTrue(session.engine.surface.isReadyForDisplay)
        try await wait("切到第二集") { session.engine.playing && session.track.number == 2 }
        session.play(false)
        backup.available = true
        try await Task.sleep(for: .seconds(5))
        XCTAssertTrue(backup.requested.isEmpty)
        session.play(true)
        try await wait("中断前的连续画面", seconds: 14) { session.engine.position > 6 }
        try await wait("卡顿期间保留原画面", seconds: 12) { session.recoveringSource }
        let before = session.engine.position
        XCTAssertEqual(session.track.rule?.id, "分片中断")
        XCTAssertGreaterThan(before, 6)
        // The player clock can advance past the segment boundary while
        // deciding it has stalled. Compare to the actual frozen clock.
        let frozen = session.engine.player.currentTime().seconds
        XCTAssertEqual(before, frozen, accuracy: 0.3)
        XCTAssertEqual(session.engine.player.timeControlStatus, .waitingToPlayAtSpecifiedRate)
        try await wait("切至备用源并继续播放") {
            session.track.rule?.id == "备用" && session.engine.playing && session.engine.position > before + 0.25
        }
        XCTAssertTrue(session.engine.surface.player === session.engine.player)
        XCTAssertTrue(session.engine.surface.isReadyForDisplay)
        print("切源前后", frozen, session.engine.position)
        XCTAssertEqual(backup.requested, [2])
        XCTAssertEqual(session.track.number, 2)
        XCTAssertEqual(session.engine.position, frozen, accuracy: 0.9)
        XCTAssertEqual(app.ruleStore.lastSuccessfulID, "备用")
        XCTAssertEqual(app.library.entries[show.id]?.binding?.ruleID, "备用")
        XCTAssertEqual(app.library.entries[show.id]?.progress[2]?.elapsed ?? 0, before, accuracy: 1)
        XCTAssertFalse(session.engine.player.isMuted)
        XCTAssertNil(session.issue)
    }
}

@MainActor
final class ProgressiveStatisticsTests: XCTestCase {
    func testOnlyProgressivePublicURLsAndExactLocalFixtures() throws {
        for address in ["https://media.example.org/file.MP4", "https://media.example.org/movie.mov",
            "https://media.example.org/clip.m4v", "http://127.0.0.1:18374/Dusk.mp4"]
        {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertTrue(ProgressiveStatistics.permitsSample(url, recovering: false), address)
            XCTAssertFalse(ProgressiveStatistics.permitsSample(url, recovering: true), address)
        }
        for address in ["https://media.example.org/master.m3u8", "https://media.example.org/movie",
            "https://media.example.org/file.mp4?signature=example", "https://media.example.org/file.mp4#part",
            "https://viewer@media.example.org/file.mp4", "https://192.168.0.10/file.mp4",
            "http://media.example.org/file.mp4", "file:///movie.mp4", "http://127.0.0.1:18374/other.mp4",
            "http://127.0.0.1:18375/Dusk.mp4", "http://127.0.0.1:18374/Dusk.mp4?token=example"]
        {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertFalse(ProgressiveStatistics.permitsSample(url, recovering: false), address)
        }
    }

    func testPromptLogIsUsedOnce() async {
        var calls = 0
        let result = await ProgressiveStatistics.read(log: { 42 }) { value in
            calls += 1
            XCTAssertEqual(value, 42)
            return (1_000_000, 400_000)
        }
        XCTAssertEqual(result.download, 1_000_000)
        XCTAssertEqual(calls, 1)
    }

    func testLateLogCannotReplaceSample() async {
        // Awaiting an independent task mimics a framework read that ignores cancellation.
        let pending = Task {
            try? await Task.sleep(for: .seconds(3))
            return 42
        }
        defer { pending.cancel() }
        var calls = 0
        let result = await ProgressiveStatistics.read(log: { await pending.value }) { value in
            calls += 1
            XCTAssertNil(value)
            return (2_000_000, 400_000)
        }
        pending.cancel()
        _ = await pending.value
        XCTAssertEqual(result.download, 2_000_000)
        XCTAssertEqual(result.media, 400_000)
        XCTAssertEqual(calls, 1)
    }

    func testSlowSampleFallsBackToUnknownRates() async {
        let pending = Task {
            try? await Task.sleep(for: .seconds(3))
            return 42
        }
        defer { pending.cancel() }
        let result = await ProgressiveStatistics.read(log: { await pending.value }) { _ in
            try? await Task.sleep(for: .seconds(3))
            return (1_000_000, 400_000)
        }
        XCTAssertNil(result.download)
        XCTAssertNil(result.media)
    }

    func testCancellationStopsBeforeSampling() async {
        let lookup = Task {
            await ProgressiveStatistics.read(log: { 42 }) { _ in
                XCTFail("取消后不得发起取样")
                return (nil, nil)
            }
        }
        lookup.cancel()
        let result = await lookup.value
        XCTAssertNil(result.download)
        XCTAssertNil(result.media)
    }
}
#endif
