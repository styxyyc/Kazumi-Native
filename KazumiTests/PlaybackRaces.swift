#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import AVFoundation
import Foundation
import KazumiCore
@testable import Kazumi

extension PlaybackLab {
    /// Do not count the player or layer as leaks while the engine deliberately
    /// reuses them. Only the item and its observers retire on a local switch.
    func switchThirty() async throws {
        let retired = PlaybackRetirement()
        var footprint = PlaybackFootprint()
        try await switchItems(retired: retired, footprint: &footprint)
        try await retired.drain()
        for generation in 32...33 {
            try await reopen(retired: retired, generation: generation)
            try await retired.drain()
        }
        footprint.sample()
        print("KAZUMI_SWITCHES count=30 reopens=2 released=\(retired.total) alive=0 \(footprint.summary)")
    }

    private func switchItems(retired: PlaybackRetirement, footprint: inout PlaybackFootprint) async throws {
        let series = Show(id: -77513, title: "切集验证", episodeCount: 21)
        let tracks = (1...21).map {
            PlayTrack(number: $0, name: "第 \($0) 集", url: sample, rule: nil, provider: "本地样片")
        }
        let queue = Playlist(request: PlayRequest(series), tracks: tracks, initial: 0)
        let session = start(queue)
        defer { session.stop() }
        try await Self.wait("切集预热失败") { session.engine.playing && session.engine.position > 0.25 }
        footprint.sample()
        let rapid = (0..<10).map { $0.isMultiple(of: 2) ? 9 : 10 }
        let switches = Array(1...10) + rapid + Array(11...20)
        for (offset, index) in switches.enumerated() {
            let step = offset + 1
            try Self.check(session.index != index, "切集目标与当前集相同")
            let paused = step.isMultiple(of: 3)
            if paused { session.play(false) }
            try retired.captureItem(session.engine, generation: step)
            // Enqueue completion and seek callbacks for the previous item.
            if step.isMultiple(of: 4) {
                session.seek(to: 7)
                NotificationCenter.default.post(
                    name: AVPlayerItem.didPlayToEndTimeNotification, object: session.engine.player.currentItem)
            }
            session.select(index, fromBeginning: true)
            try await Self.wait("第 \(step) 次切集未就绪") {
                session.engine.ready && !session.resolving && !session.engine.isSeeking
            }
            if step <= 5 || step > 25 {
                try await Self.wait("新集未推进") { session.engine.playing && session.engine.position > 0.25 }
            }
            try Self.check(
                session.track.number == index + 1 && !session.finished && session.issue == nil,
                "旧回调覆盖集号或播放状态")
            try await retired.drain()
            footprint.sample()
        }
        try retired.captureExit(session, generation: 31)
        session.stop()
        try Self.check(session.engine.observationTokensForTesting.isEmpty, "退出仍有观察者")
    }

    private func reopen(retired: PlaybackRetirement, generation: Int) async throws {
        let session = start(playlist())
        defer { session.stop() }
        try await Self.wait("重新进入失败") { session.engine.playing }
        try retired.captureExit(session, generation: generation)
        session.stop()
        try Self.check(session.engine.player.rate == 0 && session.engine.player.currentItem == nil, "退出后仍在播放")
    }

    func exerciseRaces() async throws {
        try await pausedJumps()
        try await interruptedDrag()
        for fails in [false, true] { try await changeEpisodeDuringSelection(fails: fails) }
        try await interruptSheet()
        #if os(iOS)
        try await returnDuringGrace()
        #endif
    }

    func manualRoadAfterEpisodeChange() async throws {
        let lookup = PlaybackLookup(
            request: PlayRequest(show), binding: nil, store: app.ruleStore,
            transport: PlaybackFixture(), lastSuccessful: nil)
        guard var seed = try await lookup.next(), seed.roads.count == 2 else {
            throw PlaybackProbeFailure("未取得同集线路")
        }
        seed.lookup = nil
        let sample = sample
        app.resolveTrack = { _ in sample }
        let session = start(seed)
        defer { session.stop() }
        try await Self.wait("第一集未就绪") { session.engine.ready }
        let first = session.playbackToken
        session.select(1, fromBeginning: true)
        try await Self.wait("第二集未就绪") { session.engine.ready }
        session.play(false)
        session.seek(to: 12)
        try await Self.wait("暂停定位未完成") { !session.engine.isSeeking }
        try Self.check(session.track.url.path == "/a/2.mp4" && session.recoveryRoad == nil, "正常播放时出现换线")
        NotificationCenter.default.post(
            name: AVPlayerItem.failedToPlayToEndTimeNotification, object: session.engine.player.currentItem)
        try await Self.wait("第二集未收到断流事件") { session.failure != nil }
        let failed = session.playbackToken
        session.changeRecoveryRoad(for: first)
        try Self.check(session.accepts(failed) && session.recoveryRoad != nil, "旧集操作生效或未提供换线")
        session.changeRecoveryRoad(for: failed)
        try await Self.wait("同集换线未就绪") { session.engine.ready && !session.engine.isSeeking }
        try Self.check(
            session.queue.request.number == 2 && session.track.url.path == "/b/2.m3u8"
                && session.issue == nil && abs(session.engine.position - 12) < 0.3
                && !session.engine.intendsPlayback && session.engine.player.rate == 0,
            "换线未保留第二集、暂停和续播位置")

        for reason in [NetworkFailure(.offline), .http(403), .http(407)] {
            session.failOpening(.init(.segment, reason))
            try Self.check(session.recoveryRoad == nil, "离线或无访问权限时仍提示换线")
            try Self.check(
                session.offersProxySettings(for: .system) == (reason.status == 407),
                "应仅为代理认证失败提供设置入口")
        }
        let failedToken = session.playbackToken
        session.modal(true)
        session.modal(false)
        try Self.check(
            session.accepts(failedToken) && session.track.number == 2 && session.viewingState.paused
                && abs(session.recoveryPosition - 12) < 0.3 && session.failure?.reason.status == 407,
            "关闭设置后应保留原集、暂停、位置和错误")
        // The only different URL belongs to episode one.
        var duplicate = session.queue
        let episodeOne = SourceEpisode(name: "EP01", url: seed.tracks[0].url)
        duplicate.roads[0] = SourceRoad(
            name: "重复线路", episodes: [episodeOne, SourceEpisode(name: "EP02", url: session.track.url)])
        session.replace(duplicate)
        session.failOpening(.init(.segment, .init(.segment)))
        try Self.check(session.recoveryRoad == nil, "把当前地址或其他集当成备用线路")

        // Continue from B. Earlier roads must not crowd G out of a manual switch.
        var rotation = session.queue
        rotation.roads = seed.roads
        let base = session.track.url.deletingLastPathComponent()
        let remaining = ["C", "D", "E", "F", "G"]
        for name in remaining {
            let episode = SourceEpisode(name: "EP02", url: base.appending(path: "\(name).m3u8"))
            rotation.roads.append(SourceRoad(name: name, episodes: [episode]))
        }
        rotation.roads.insert(SourceRoad(name: "缺集", episodes: [episodeOne]), at: 3)
        rotation.roads.insert(SourceRoad(name: "同地址", episodes: rotation.roads[2].episodes), at: 4)
        session.replace(rotation)
        for name in remaining + seed.roads.map(\.name) {
            session.failOpening(.init(.segment, .init(.segment)))
            session.changeRecoveryRoad(for: session.playbackToken)
            try Self.check(
                session.queue.binding?.roadName == name && session.track.number == 2,
                "同集换线未按原顺序到达 \(name)")
        }
    }

    func pausedJumps() async throws {
        let session = start(playlist())
        defer { session.stop() }
        let engine = session.engine
        try await Self.wait("跳转前未起播") { engine.playing && engine.duration > 22 }
        session.play(false)
        session.seek(to: 3)
        session.jump(-10)
        try Self.check(engine.position == 0 && session.banner == "后退 3 秒 · 0:00", "片头夸大了后退距离")
        try await Self.wait("未定位到片头") { !engine.isSeeking && engine.position == 0 }
        session.jump(-10)
        session.jump(0)
        session.jump(.nan)
        try Self.check(!engine.isSeeking && session.banner == "已在片头 · 0:00", "无效跳转重发定位或误报成功")

        session.seek(to: 0.5)
        session.jump(-10)
        try Self.check(session.banner == "后退 不足 1 秒 · 0:00", "不足一秒的跳转被误报为整秒")
        session.jump(10)
        session.jump(10)
        try Self.check(engine.position == 20 && session.banner == "前进 10 秒 · 0:20", "连续跳转丢失最新目标")
        let end = engine.duration
        let time = MediaTime.string(end)
        session.seek(to: end - 2)
        session.jump(10)
        try Self.check(engine.position == end && session.banner == "前进 2 秒 · \(time)", "片尾夸大了前进距离")
        session.jump(10)
        try Self.check(session.banner == "已在片尾 · \(time)", "片尾再次前进误报成功")
        session.jump(-10)
        try await Self.wait("连续跳转没有停在最后的目标") {
            !engine.isSeeking && abs(engine.position - (end - 10)) < 0.2
        }
        try Self.check(!engine.intendsPlayback && engine.player.rate == 0, "跳转覆盖了用户暂停")
        print("KAZUMI_RACE jumps=passed paused=1 position=\(engine.position)")
    }

    func fineSwipeCancellation() async throws {
        let session = start(playlist())
        defer { session.stop() }
        let engine = session.engine
        try await Self.wait("横滑前未起播") { engine.playing && engine.duration > 30 }
        session.play(false)
        session.seek(to: 6)
        try await Self.wait("横滑前未完成定位") { !engine.isSeeking }
        let start = engine.position
        let saved = app.library.entries[show.id]?.progress[1]?.elapsed
        let size = CGSize(width: 300, height: 200)
        var swipe = PlaybackSwipe.skip(start: start, anchor: CGPoint(x: 30, y: 120))
        session.scrubbing(true)
        func move(_ x: CGFloat, _ y: CGFloat, by offset: Double) throws {
            session.seeking = swipe.preview(at: CGPoint(x: x, y: y), in: size, duration: engine.duration)
            try Self.check(abs((session.seeking ?? -1) - start - offset) < 0.01, "切换微调时落点错误")
        }
        try move(130, 120, by: 10)
        try move(130, 60, by: 10)
        try Self.check(swipe.hint == "精细定位", "未提示精细定位")
        try move(230, 60, by: 11)
        try move(230, 120, by: 11)
        try move(180, 120, by: 6)
        session.cancelScrubbing()
        session.scrubbing(false)
        try Self.check(
            session.seeking == nil && !engine.isSeeking && !engine.intendsPlayback && engine.position == start
                && saved != nil && app.library.entries[show.id]?.progress[1]?.elapsed == saved,
            "取消横滑后误跳转、恢复播放或覆盖原进度")
    }

    private func interruptedDrag() async throws {
        let sample = sample
        app.resolveTrack = { track in
            guard track.url.path.hasPrefix("/a/") else { throw MediaError.status(503) }
            return sample
        }
        let session = start(try await automaticQueue())
        defer { session.stop() }
        try await Self.wait("模拟拖动前未起播") { session.engine.playing && session.engine.duration > 25 }
        try Self.check(session.canAutoSelect, "未启用同集换线")
        session.scrubbing(true)
        session.seeking = 16
        let item = session.engine.player.currentItem
        NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
        try await Self.wait("未收到模拟断流事件") { session.engine.problem != nil }
        try Self.check(session.seeking == 16 && !session.recoveringSource, "断流打断手势")
        session.play(false)
        session.scrubbing(false)
        try await Self.wait("拖动结束未定位") { !session.engine.isSeeking }
        try Self.check(
            session.track.number == 2 && session.engine.player.currentItem === item
                && abs(session.engine.position - 16) < 0.3 && !session.engine.intendsPlayback
                && !session.recoveringSource, "拖动期间自动接管或覆盖暂停")
        let saved = app.library.entries[show.id]?.progress[2]?.elapsed ?? 0
        try Self.check(abs(saved - 16) < 0.3, "拖动落点未保存")
        print("KAZUMI_RACE drag=passed")
    }

    private func changeEpisodeDuringSelection(fails: Bool) async throws {
        let timeline = PlaybackTestClock(deliverCancelled: true)
        let clock = timeline.clock
        let deadline = clock.now + .seconds(1)
        let retired = PlaybackRetirement()
        var delivered = false
        var cancelled = false
        let sample = sample
        app.resolveTrack = { track in
            if track.provider == "迟到线路", track.number == 1 {
                let operation = NSObject()
                retired.watch(operation, "resolver", fails ? 1 : 2)
                defer { withExtendedLifetime(operation) {} }
                try? await clock.sleep(until: deadline)
                delivered = true
                cancelled = Task.isCancelled
                if fails { throw URLError(.timedOut) }
            }
            return sample
        }
        let session = start(playlist())
        defer {
            session.stop()
            timeline.advance(.seconds(2))
        }
        try await Self.wait("换源前未就绪") { session.engine.playing }
        session.play(false)
        session.seek(to: 5)
        let oldTick = session.engine.onTick
        let oldEnd = session.engine.onEnd
        session.replace(playlist(source: "迟到线路"))
        try await Self.wait("解析未进入门控") { timeline.waiting(until: deadline) }
        session.select(1, fromBeginning: true)
        try await Self.wait("切至第二集后未就绪") { session.engine.playing && session.engine.ready }
        session.play(false)
        session.seek(to: 12)
        try await Self.wait("第二集定位超时") { !session.engine.isSeeking }
        let item = session.engine.player.currentItem
        let old = app.library.entries[show.id]?.progress[1]?.elapsed
        oldTick?()
        oldEnd?()
        timeline.advance(.milliseconds(999))
        try Self.check(!delivered, "解析早于指定时点回调")
        timeline.advance(.milliseconds(1))
        try await Self.wait("未投递旧回调") { delivered }
        try await retired.drain()
        try Self.check(
            cancelled && !session.resolving && !session.finished && session.issue == nil
                && !session.engine.intendsPlayback
                && session.track.number == 2 && abs(session.engine.position - 12) < 0.3
                && session.engine.player.currentItem === item
                && app.library.entries[show.id]?.progress[1]?.elapsed == old,
            "上一集结果覆盖第二集")
        print("KAZUMI_RACE switch=passed lateFailure=\(fails)")
    }

    private func interruptSheet() async throws {
        app.resolveTrack = { $0.url }
        let session = start(playlist())
        defer { session.stop() }
        try await Self.wait("中断前未起播") { session.engine.playing }
        for closeFirst in [true, false] {
            session.play(true)
            try await Self.wait("弹层前未起播") { session.engine.playing }
            session.modal(true)
            session.interruption(began: true, mayResume: false)
            session.play(false)
            if closeFirst { session.modal(false) }
            session.interruption(began: false, mayResume: true)
            if !closeFirst { session.modal(false) }
            try Self.check(
                session.engine.player.rate == 0 && !session.engine.intendsPlayback,
                "关闭弹层或中断结束覆盖了用户暂停")
        }
        session.play(true)
        try await Self.wait("重试播放失败") { session.engine.playing }
        session.modal(true)
        session.interruption(began: true, mayResume: false)
        session.interruption(began: false, mayResume: true)
        try Self.check(!session.engine.intendsPlayback, "弹层期间中断过早恢复")
        session.modal(false)
        try await Self.wait("关闭弹层后没有遵守播放意向") { session.engine.playing }
        print("KAZUMI_RACE sheet=passed")
    }

    #if os(iOS)
    private func returnDuringGrace() async throws {
        let session = start(playlist())
        let timeline = PlaybackTestClock(deliverCancelled: true)
        defer {
            session.stop()
            timeline.advance(.seconds(3))
        }
        try await Self.wait("后台前未起播") { session.engine.playing }
        session.setBackgroundAudio(false)
        session.picture.possible = true
        let request = Task {
            await session.enteringBackground(automaticPicture: true, clock: timeline.clock)
        }
        try await Self.wait("未进入画中画宽限期") { timeline.pending == 1 }
        timeline.advance(.milliseconds(1999))
        // Deliver the stale wakeup even if the scene task has not yet been cancelled.
        session.enteringForeground()
        timeline.advance(.milliseconds(1))
        await request.value
        try Self.check(session.engine.intendsPlayback && timeline.pending == 0, "回到前台后旧计时器误停")
        let pip = Task { await session.enteringBackground(automaticPicture: true, clock: timeline.clock) }
        try await Self.wait("第二次宽限期未启动") { timeline.pending == 1 }
        session.picture.active = true
        timeline.advance(.seconds(2))
        await pip.value
        try Self.check(session.engine.intendsPlayback, "画中画已开启仍暂停")
        session.enteringForeground()
        session.picture.active = false
        session.play(false)
        session.interruption(began: false, mayResume: true)
        try Self.check(!session.engine.intendsPlayback, "迟到的音频恢复覆盖用户暂停")
        print("KAZUMI_RACE foreground=passed")
    }
    #endif
}
#endif
