import AVFoundation
import SwiftUI
#if os(iOS)
import UIKit
#endif
import XCTest
import KazumiCore
@testable import Kazumi

@MainActor
final class PlaybackIntegrationTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString, isDirectory: true)
    private var path: URL { folder.appendingPathComponent("state.json") }
    private var movie: URL {
        get throws { try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4")) }
    }
    private let show = Show(id: -4567, title: "本地回归", episodeCount: 2)

    func testReservedLibraryWritesAndDeferredPlayback() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var library = MediaLibrary()
        let persistence = LibraryPersistence(file: path, library: &library)
        let older = try persistence.prepare(library)
        library.search("新记录")
        let newer = try persistence.prepare(library)
        try await newer.save()
        try await older.save()
        XCTAssertFalse(persistence.current(older))
        XCTAssertEqual(try LibraryDisk.load(path).searches, ["新记录"])

        let app = AppModel(store: path)
        let track = PlayTrack(number: 2, name: "第二集", url: try movie, rule: nil, provider: "本地")
        let queue = Playlist(request: PlayRequest(show, number: 2), tracks: [track], initial: 0)
        app.sheet = .sources(queue.request)
        app.start(queue)
        XCTAssertNil(app.sheet)
        XCTAssertNil(app.playback)
        app.sheetClosed()
        XCTAssertEqual(app.playback?.id, queue.id)
        app.playback = nil
        app.sheetClosed()
        XCTAssertNil(app.playback)
    }

    func testDroppingSessionRetiresItsEngineWithoutExplicitStop() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = AppModel(store: path)
        weak var commands: RemotePlayback?
        var session: PlaybackSession?
        do {
            let remote = RemotePlayback()
            commands = remote
            session = PlaybackSession(queue: try XCTUnwrap(Playlist.diagnostic()), remote: remote)
        }
        let released = { [weak session] in session == nil }
        let engine = try XCTUnwrap(session?.engine)
        session?.start(app)
        try await waitFor { engine.ready }
        session = nil
        try await waitFor { released() && commands == nil && !engine.hasItem }
    }

    private func waitFor(timeout: Double = 12, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end { try await Task.sleep(for: .milliseconds(100)) }
        if !condition() { XCTFail("状态没有在预期时间内到达") }
    }

    private func clean(_ files: [SavedFile]) {
        for file in files {
            if let location = LocalFiles.location(file) { try? FileManager.default.removeItem(at: location) }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    #if targetEnvironment(simulator)
    func testVideoFocusChangesAfterViewUpdatesAndRespectsCancellation() async throws {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = try XCTUnwrap(scenes.compactMap(\.keyWindow).first)
        let view = VideoSurface.LayerView(frame: CGRect(x: 0, y: 0, width: 120, height: 80))
        window.addSubview(view)
        defer {
            view.handleKey = nil
            view.removeFromSuperview()
        }

        // A retry changes the whole responder graph in the current SwiftUI pass.
        // Setting the handler in that pass must not change UIKit focus inline.
        view.handleKey = { _ in }
        XCTAssertFalse(view.isFirstResponder)
        try await waitFor(timeout: 3) { view.isFirstResponder }
        XCTAssertEqual(view.keyCommands?.count, 4)
        let plain = try XCTUnwrap(view.keyCommands)
        XCTAssertEqual(
            plain.compactMap(\.input),
            [" ", UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, UIKeyCommand.inputEscape])
        XCTAssertTrue(plain.allSatisfy { $0.modifierFlags.isEmpty })

        #if DEBUG
        try await PlaybackLab.withSample { lab in
            let tracks = [1, 3, 4].map {
                PlayTrack(number: $0, name: "第 \($0) 集", url: lab.sample, rule: nil, provider: "本地样片")
            }
            let request = PlayRequest(Show(id: -77520, title: "按键切集", episodeCount: 4))
            let session = lab.start(Playlist(request: request, tracks: [tracks[0]], initial: 0))
            defer { session.stop() }
            view.handleKey = { PlayerView.playbackKey($0, in: session, skip: 10) }
            @MainActor func episodeKeys() -> [UIKeyCommand] {
                view.hasPrevious = session.hasPrevious
                view.hasNext = session.hasNext
                return (view.keyCommands ?? []).filter { $0.modifierFlags == .command }
            }

            XCTAssertTrue(episodeKeys().isEmpty)
            session.replace(Playlist(request: request, tracks: tracks, initial: 0))
            let first = episodeKeys()
            XCTAssertEqual(first.compactMap(\.input), [UIKeyCommand.inputRightArrow])
            let next = try XCTUnwrap(first.first)
            XCTAssertEqual(next.discoverabilityTitle, "下一集")
            session.locked = true
            _ = view.perform(next.action, with: next)
            XCTAssertEqual(session.track.number, 1)
            session.locked = false
            _ = view.perform(next.action, with: next)
            XCTAssertEqual(session.track.number, 3)
            let middle = episodeKeys()
            XCTAssertEqual(middle.compactMap(\.discoverabilityTitle), ["上一集", "下一集"])
            let previous = try XCTUnwrap(middle.first)
            XCTAssertEqual(previous.input, UIKeyCommand.inputLeftArrow)
            _ = view.perform(next.action, with: next)
            XCTAssertEqual(session.track.number, 4)
            XCTAssertEqual(episodeKeys().compactMap(\.input), [UIKeyCommand.inputLeftArrow])
            let last = session.playbackToken
            _ = view.perform(next.action, with: next)
            XCTAssertTrue(session.accepts(last))

            let field = UITextField(frame: view.frame)
            window.addSubview(field)
            defer { field.removeFromSuperview() }
            XCTAssertTrue(field.becomeFirstResponder())
            XCTAssertNil(view.keyCommands)
            _ = view.perform(previous.action, with: previous)
            XCTAssertTrue(field.isFirstResponder)
            XCTAssertTrue(session.accepts(last))
            XCTAssertTrue(view.becomeFirstResponder())
            _ = view.perform(previous.action, with: previous)
            XCTAssertEqual(session.track.number, 3)
        }
        #endif

        view.handleKey = nil
        XCTAssertNil(view.keyCommands)
        XCTAssertTrue(view.isFirstResponder)
        try await waitFor(timeout: 3) { !view.isFirstResponder }

        // Another sheet can open or the player can close before the queued update.
        view.handleKey = { _ in }
        view.handleKey = nil
        await withCheckedContinuation { next in
            DispatchQueue.main.async { next.resume() }
        }
        XCTAssertFalse(view.isFirstResponder)
        XCTAssertNil(view.keyCommands)
        view.handleKey = { _ in }
        view.removeFromSuperview()
        await withCheckedContinuation { next in
            DispatchQueue.main.async { next.resume() }
        }
        XCTAssertFalse(view.isFirstResponder)
    }

    func testNoEnhancementWhenSystemUnavailable() async throws {
        let asset = AVURLAsset(url: try movie)
        let plan = await ResolutionPlan.inspect(asset)
        XCTAssertNil(plan)
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        let control = ResolutionControl()
        defer { player.pause(); control.detach(); player.replaceCurrentItem(with: nil) }
        try await waitFor { item.status == .readyToPlay }
        let target = CMTime(seconds: 4, preferredTimescale: 600)
        let sought = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(sought)
        control.inspect(player: player)
        control.setEnabled(true)
        control.setPictureActive(true)
        control.setPictureActive(false)
        await Task.yield()
        XCTAssertTrue(item === player.currentItem)
        XCTAssertEqual(player.currentTime().seconds, 4, accuracy: 0.1)
        XCTAssertNil(item.videoComposition)
        XCTAssertNil(control.plan)
        XCTAssertFalse(control.enabled)
        XCTAssertNil(control.notice)
        XCTAssertEqual(player.rate, 0)
    }
    #endif

    func testGeneratedFrame() async throws {
        let file = try await LocalFiles.importMovie(movie)
        defer { clean([file]) }
        let cache = MovieFrames.shared
        let preview = await cache.frame(for: file)
        let frame = try XCTUnwrap(preview)
        XCTAssertLessThanOrEqual(frame.width, 480)
        XCTAssertGreaterThan(frame.width, 200)
        XCTAssertEqual(Double(frame.width) / Double(frame.height), 16.0 / 9, accuracy: 0.02)
        let diskFrame = await MovieFrames().frame(for: file)
        XCTAssertEqual(diskFrame?.width, frame.width)
        let before = try await cache.diskUsage()
        XCTAssertGreaterThan(before, 0)
        await cache.remove(file)
        let after = try await cache.diskUsage()
        XCTAssertLessThan(after, before)
        XCTAssertNotNil(LocalFiles.location(file))
    }

    func testOfflineCatalogAndSearchFilters() async throws {
        let store = CatalogCache(root: folder)
        defer { clean([]) }
        let page = CachedSearch(items: [show], next: 5, date: Date())
        let query = SearchOptions("番剧", year: 2025)
        await store.store(page, for: query)
        let credit = try JSONDecoder().decode(
            Credit.self, from: Data(#"{"id":6,"name":"示例","job":"配音","person":false}"#.utf8))
        await store.store(CachedDetail(show: show, episodes: [], date: Date(), cast: [credit], related: [show]))
        await store.store(CachedDetail(show: show, episodes: [Episode(id: 3, number: 1)], date: Date()))
        let same = await store.search(query)
        let differentYear = await store.search(SearchOptions("番剧", year: 2026))
        let differentSort = await store.search(SearchOptions("番剧", year: 2025, sort: .heat))
        XCTAssertEqual(same?.items.first?.id, show.id)
        XCTAssertNil(differentYear)
        XCTAssertNil(differentSort)
        let before = try await store.diskUsage()
        await store.clear(queriesOnly: true)
        let partial = try await store.diskUsage()
        XCTAssertGreaterThan(partial, 0)
        XCTAssertLessThan(partial, before)
        let after = await store.search(query)
        let retained = await store.detail(show.id)
        XCTAssertNil(after)
        XCTAssertEqual(retained?.episodes.first?.number, 1)
        XCTAssertEqual(retained?.cast?.first, credit)
        XCTAssertEqual(retained?.related?.first?.id, show.id)
        await store.clear()
        let finalSize = try await store.diskUsage()
        XCTAssertEqual(finalSize, 0)
        let removed = await store.detail(show.id)
        XCTAssertNil(removed)
    }

    func testFileReplacementAndRollback() async throws {
        let app = AppModel(store: path)
        let first = try await LocalFiles.importMovie(movie)
        let second = try await LocalFiles.importMovie(movie)
        defer { clean([first, second]) }
        try await app.attachFiles([1: first], to: show)
        XCTAssertEqual(try LibraryDisk.load(path).entries[show.id]?.files[1], first)
        do {
            try await app.attachFiles([1: second], to: show)
            XCTFail("未经确认覆盖了已有文件")
        } catch { XCTAssertNotNil(LocalFiles.location(first)) }
        // Simulate a disk write failure without modifying user data or system permissions.
        let copy = folder.appendingPathComponent("saved.json")
        try FileManager.default.moveItem(at: path, to: copy)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        do {
            try await app.attachFiles([1: second], to: show, replacing: [1: first])
            XCTFail("写入目录不应成功")
        } catch {
            XCTAssertEqual(app.library.entries[show.id]?.files[1], first)
            XCTAssertNotNil(LocalFiles.location(first))
        }
        try FileManager.default.removeItem(at: path)
        try FileManager.default.moveItem(at: copy, to: path)
        try await app.attachFiles([1: second], to: show, replacing: [1: first])
        XCTAssertEqual(try LibraryDisk.load(path).entries[show.id]?.files[1], second)
        XCTAssertNil(LocalFiles.location(first))
        XCTAssertNotNil(LocalFiles.location(second))
        try await app.removeCopies([MediaCopy(showID: show.id, episode: 1, file: second)])
        XCTAssertNil(LocalFiles.location(second))
        try await waitFor { (try? LibraryDisk.load(self.path).entries[self.show.id]) == nil }
    }

    func testPersonalMediaAndAppendingFiles() async throws {
        let app = AppModel(store: path)
        defer { clean(app.library.entries[show.id]?.files.values.map { $0 } ?? []) }
        var copies: [Progress] = []
        try await app.importFiles(
            [movie, movie], to: show, from: 1,
            copying: { copy, matroska in
                XCTAssertFalse(matroska)
                XCTAssertTrue(copy.isIndeterminate)
                XCTAssertEqual(copy.completedUnitCount, 0)
                copies.append(copy)
            })
        let initial = try XCTUnwrap(app.library.entries[show.id])
        XCTAssertEqual(copies.count, 2)
        XCTAssertEqual(Set(copies.map { ObjectIdentifier($0) }).count, 2)
        for (index, copy) in copies.enumerated() {
            let file = try XCTUnwrap(initial.files[index + 1])
            XCTAssertEqual(copy.totalUnitCount, file.bytes)
            XCTAssertEqual(copy.completedUnitCount, file.bytes)
        }
        XCTAssertEqual(initial.appendNumber, 3)
        try await app.organize(show.id) { entry in
            try entry.rename("测试片归档")
            entry.record(PlaybackMark(episode: 2, elapsed: 14, duration: 40))
            try entry.associate(Show(id: 8, title: "对应资料", episodeCount: 6), startingEpisode: 2)
        }
        try await app.importFiles([movie], to: show, from: initial.appendNumber)
        do {
            try await app.importFiles([movie], to: show, from: 2)
            XCTFail("追加剧集时覆盖了已有文件")
        } catch {}
        let saved = try XCTUnwrap(LibraryDisk.load(path).entries[show.id])
        XCTAssertEqual(saved.files.count, 3)
        XCTAssertEqual(saved.show.episodeCount, 3)
        XCTAssertEqual(saved.show.title, "对应资料")
        XCTAssertEqual(saved.files[2], initial.files[2])
        XCTAssertEqual(saved.match?.startingEpisode, 2)
        XCTAssertEqual(saved.nextEpisode, 2)
        try await app.organize(show.id) { $0.clearMatch() }
        let original = try XCTUnwrap(LibraryDisk.load(path).entries[show.id])
        XCTAssertEqual(original.show.title, "测试片归档")
        XCTAssertEqual(original.progress[2]?.resume, 14)
        XCTAssertEqual(original.files, saved.files)
    }

    func testVideoOverlayBounds() {
        let source = CGSize(width: 1920, height: 1080)
        let portrait = OverlayBounds(
            size: CGSize(width: 440, height: 865), safe: EdgeInsets(top: 62, leading: 0, bottom: 29, trailing: 0),
            source: source, fill: false, controls: true, captionHeight: 54)
        XCTAssertEqual(portrait.video.width, 440, accuracy: 1)
        XCTAssertTrue(portrait.video.contains(portrait.comments))
        XCTAssertGreaterThan(portrait.captionBottom, 144)
        XCTAssertGreaterThan(865 - portrait.captionBottom, portrait.video.maxY)
        let landscape = OverlayBounds(
            size: CGSize(width: 830, height: 420), safe: EdgeInsets(top: 0, leading: 60, bottom: 20, trailing: 60),
            source: source, fill: false, controls: true, captionHeight: 54)
        XCTAssertGreaterThanOrEqual(landscape.comments.minY, 70)
        XCTAssertLessThanOrEqual(landscape.comments.maxY, 420 - 144 - 54)
        XCTAssertEqual(landscape.captionBottom, 144, accuracy: 0.1)
        let mini = OverlayBounds(
            size: CGSize(width: 308, height: 210), safe: EdgeInsets(), source: .zero, fill: true, controls: true,
            captionHeight: 88)
        XCTAssertEqual(mini.comments.height, 0)
    }

    #if os(iOS)
    func testBackgroundAudioFallbackAndSleepTimer() async throws {
        let app = AppModel(store: path)
        let session = PlaybackSession(queue: try XCTUnwrap(Playlist.diagnostic()))
        let idleBefore = UIApplication.shared.isIdleTimerDisabled
        defer { session.stop(); clean([]) }
        session.start(app)
        XCTAssertEqual(UIApplication.shared.isIdleTimerDisabled, idleBefore)
        XCTAssertTrue(session.engine.player.preventsDisplaySleepDuringVideoPlayback)
        try await waitFor { session.engine.playing }
        session.setBackgroundAudio(true)
        XCTAssertEqual(session.engine.player.audiovisualBackgroundPlaybackPolicy, .continuesIfPossible)
        await session.enteringBackground(automaticPicture: false)
        XCTAssertTrue(session.engine.intendsPlayback)
        session.setBackgroundAudio(false)
        XCTAssertEqual(session.engine.player.audiovisualBackgroundPlaybackPolicy, .automatic)
        session.picture.possible = true
        session.picture.active = true
        await session.enteringBackground(automaticPicture: false)
        XCTAssertTrue(session.engine.intendsPlayback)
        session.picture.active = false
        let cancelled = Task { await session.enteringBackground(automaticPicture: true) }
        await Task.yield()
        cancelled.cancel()
        await cancelled.value
        XCTAssertTrue(session.engine.intendsPlayback)
        await session.enteringBackground(automaticPicture: true, grace: .milliseconds(20))
        XCTAssertFalse(session.engine.intendsPlayback)
        session.play(true)
        try await waitFor { session.engine.playing }
        session.timer(minutes: 0)
        try await waitFor { session.sleepTime == nil && !session.engine.intendsPlayback }
        XCTAssertEqual(UIApplication.shared.isIdleTimerDisabled, idleBefore)
        session.stop()
        XCTAssertEqual(UIApplication.shared.isIdleTimerDisabled, idleBefore)
    }

    #endif

    func testLocalRecoveryKeepsCurrentEpisodeAndPause() async throws {
        let app = AppModel(store: path)
        let file = try await LocalFiles.importMovie(movie)
        defer { clean([file]) }
        let link = try XCTUnwrap(URL(string: "https://video.example.invalid/episode.mp4"))
        app.edit(show) {
            $0.links = [1: link, 2: link, 3: link]
            $0.files[2] = file
            $0.remember(.link, episode: 2)
        }
        app.resolveTrack = { track in
            guard track.url.isFileURL else { throw NetworkFailure(.offline) }
            return track.url
        }
        let entry = try XCTUnwrap(app.library.entries[show.id])
        let queue = try XCTUnwrap(Playlist.local(entry, request: PlayRequest(show)))
        let session = PlaybackSession(queue: queue)
        defer { session.stop() }
        session.engine.player.isMuted = true
        session.start(app)
        let first = session.playbackToken
        session.open(1, resume: 12, startPlaying: false)
        try await waitFor { session.failure != nil }
        let failed = session.playbackToken
        let copy = try XCTUnwrap(session.recoveryFile(in: app.library))
        XCTAssertFalse(session.resumeLocalCopy(copy, for: first, in: app.library))
        // The entry can still exist after the file disappears from disk.
        let location = try XCTUnwrap(LocalFiles.location(copy))
        let moved = location.appendingPathExtension("moved")
        try FileManager.default.moveItem(at: location, to: moved)
        XCTAssertFalse(session.resumeLocalCopy(copy, for: failed, in: app.library))
        try FileManager.default.moveItem(at: moved, to: location)
        XCTAssertTrue(session.resumeLocalCopy(copy, for: failed, in: app.library))
        try await waitFor { session.engine.ready && !session.engine.isSeeking }
        XCTAssertEqual(session.queue.request.number, 2)
        XCTAssertEqual(session.queue.tracks.map(\.number), [2])
        XCTAssertEqual(session.track.url, location)
        XCTAssertEqual(session.engine.position, 12, accuracy: 0.3)
        XCTAssertFalse(session.engine.intendsPlayback)
        XCTAssertEqual(app.library.entries[show.id]?.links, entry.links)
        session.failOpening(.init(.preparing, .init(.invalidData)))
        XCTAssertNil(session.recoveryFile(in: app.library))
    }

    func testInterruptedPlaybackScrubAndSpeedReset() async throws {
        let app = AppModel(store: path)
        let session = PlaybackSession(queue: try XCTUnwrap(Playlist.diagnostic()))
        defer { session.stop(); clean([]) }
        session.start(app)
        try await waitFor { session.engine.playing && session.engine.duration > 39 }
        session.engine.speed = 1.25
        session.fastForward(true)
        XCTAssertEqual(session.engine.speed, 2)
        session.fastForward(false)
        XCTAssertEqual(session.engine.speed, 1.25)
        session.scrubbing(true)
        session.seeking = 21
        session.scrubbing(false)
        try await waitFor { session.engine.playing && session.engine.position > 20 }
        session.interruption(began: true, mayResume: false)
        XCTAssertFalse(session.engine.intendsPlayback)
        session.interruption(began: false, mayResume: true)
        try await waitFor { session.engine.playing }
        session.outputDisconnected()
        XCTAssertFalse(session.engine.intendsPlayback)
        session.scrubbing(true)
        session.seeking = 3
        session.scrubbing(false)
        try await waitFor { session.engine.position < 4 }
        session.interruption(began: true, mayResume: false)
        session.interruption(began: false, mayResume: true)
        XCTAssertFalse(session.engine.intendsPlayback)
        session.play(true)
        try await waitFor { session.engine.playing }
        session.modal(true)
        session.outputDisconnected()
        session.modal(false)
        XCTAssertFalse(session.engine.intendsPlayback)
        XCTAssertTrue(app.library.history.isEmpty)
    }

    func testFilteringKeepsPlaylistPositionsAndOnlyRealGaps() throws {
        let url = try movie
        let tracks = [1, 2, 10, 11, 13].map { number in
            PlayTrack(
                number: number, name: number == 10 ? "末班车" : "第 \(number) 集", url: url, rule: nil, provider: "本地")
        }
        let files = [
            11: SavedFile(name: "file.mp4", displayName: "Rivers.S01E11.mkv", bytes: 12, downloaded: false)
        ]
        func sections(_ query: String) -> [EpisodeSection] {
            EpisodeSection.make(tracks, files: files, query: query)
        }
        XCTAssertEqual(sections("").map(\.positions), [[0, 1], [2, 3], [4]])
        XCTAssertEqual(sections("").compactMap(\.gap?.range), [3...9, 12...12])
        XCTAssertNil(sections("第").first?.gap)
        for query in ["10", "第 10 集", "第１０話", "EP010", "末班"] {
            XCTAssertEqual(sections(query).first?.positions, [2])
        }
        XCTAssertEqual(sections("1").first?.positions, [0])
        XCTAssertEqual(sections("Rivers").first?.positions, [3])
        XCTAssertTrue(sections("无结果").isEmpty)
    }

    func testRestartIncludesOpeningWithoutLosingProgressInOtherEpisodes() async throws {
        let app = AppModel(store: path)
        let first = try await LocalFiles.importMovie(movie)
        let second = try await LocalFiles.importMovie(movie)
        defer { clean([first, second]) }
        try await app.attachFiles([1: first, 2: second], to: show)
        app.edit(show) {
            $0.intro = 6
            $0.record(.init(episode: 2, elapsed: 19, duration: 40))
            $0.record(.init(episode: 1, elapsed: 14, duration: 40))
        }
        app.play(show, episode: 1)
        let session = PlaybackSession(queue: try XCTUnwrap(app.playback))
        defer { session.stop() }
        session.start(app)
        try await waitFor { session.engine.playing && session.engine.position >= 13.9 }
        session.modal(true)
        session.select(1, fromBeginning: true)
        session.modal(false)
        try await waitFor { session.index == 1 && session.engine.playing }
        XCTAssertLessThan(session.engine.position, 4)
        XCTAssertGreaterThanOrEqual(app.library.entries[show.id]?.progress[1]?.elapsed ?? 0, 13.9)
        session.seek(to: 21)
        session.select(1, fromBeginning: true)
        try await waitFor { session.engine.playing && session.engine.position < 4 }
        session.select(0)
        try await waitFor { session.engine.playing && session.engine.position >= 13.9 }
    }

    func testOpeningCreditsAndOneTimeCancellation() async throws {
        let app = AppModel(store: path)
        let first = try await LocalFiles.importMovie(movie)
        let second = try await LocalFiles.importMovie(movie)
        defer { clean([first, second]) }
        try await app.attachFiles([1: first, 2: second], to: show)
        app.edit(show) {
            $0.intro = 6; $0.outro = 7
        }
        app.play(show)
        let session = PlaybackSession(queue: try XCTUnwrap(app.playback))
        defer { session.stop() }
        session.start(app)
        try await waitFor { session.engine.playing && session.engine.position >= 5.9 }
        session.play(false)
        XCTAssertLessThan(session.engine.position, 10)
        session.seek(to: 30)
        XCTAssertEqual(session.upcomingSeconds ?? 0, 3, accuracy: 1)
        session.modal(true)
        XCTAssertNil(session.upcomingSeconds)
        session.modal(false)
        session.endOfEpisodeSleep = true
        XCTAssertNil(session.upcomingSeconds)
        session.endOfEpisodeSleep = false
        session.declineNext()
        XCTAssertNil(session.upcomingSeconds)
        session.retry()
        try await waitFor { session.engine.ready && session.engine.position > 29 }
        XCTAssertTrue(session.stopAfterCurrent)
        session.seek(to: 34)
        session.play(true)
        try await waitFor { session.engine.position >= 35 || session.index != 0 }
        XCTAssertEqual(session.index, 0)
        session.seek(to: 39.5)
        try await waitFor { session.showNext }
        XCTAssertEqual(session.index, 0)
        XCTAssertTrue(app.library.entries[show.id]?.progress[1]?.completed == true)
        XCTAssertFalse(session.engine.intendsPlayback)
        session.select(0)
        try await waitFor { session.engine.playing && session.engine.position >= 5.9 }
        session.play(false)
        XCTAssertFalse(session.stopAfterCurrent)
        session.seek(to: 31)
        session.playNextNow()
        try await waitFor { session.index == 1 && session.engine.playing && session.engine.position >= 5.9 }
        XCTAssertTrue(app.library.entries[show.id]?.progress[1]?.completed == true)
        XCTAssertNil(session.upcomingSeconds)
    }

    func testAutomaticCreditsSkipAndMissingEpisode() async throws {
        let app = AppModel(store: path)
        let first = try await LocalFiles.importMovie(movie)
        let second = try await LocalFiles.importMovie(movie)
        defer { clean([first, second]) }
        try await app.attachFiles([1: first, 2: second], to: show)
        app.edit(show) {
            $0.intro = 90; $0.outro = 7
        }
        app.play(show)
        let queue = try XCTUnwrap(app.playback)
        let session = PlaybackSession(queue: queue)
        defer { session.stop() }
        session.start(app)
        try await waitFor { session.engine.playing }
        XCTAssertLessThan(session.engine.position, 3)
        session.seek(to: 34)
        try await waitFor(timeout: 4) { session.index == 1 && session.engine.playing }
        XCTAssertTrue(app.library.entries[show.id]?.progress[1]?.completed == true)
        let gap = PlayTrack(number: 3, name: "第三集", url: queue.tracks[1].url, rule: nil, provider: "本地文件")
        session.replace(Playlist(request: queue.request, tracks: [queue.tracks[0], gap], initial: 0))
        try await waitFor { session.engine.playing }
        session.play(false)
        session.seek(to: 33)
        XCTAssertNil(session.upcomingSeconds)
        XCTAssertEqual(session.nextNumber, 3)
        session.seek(to: 39.5)
        session.play(true)
        try await waitFor { session.showNext || session.index != 0 }
        XCTAssertEqual(session.index, 0)
        XCTAssertTrue(session.showNext)
    }

    func testResumeAndAutomaticNext() async throws {
        let app = AppModel(store: path)
        let first = try await LocalFiles.importMovie(movie)
        let second = try await LocalFiles.importMovie(movie)
        defer { clean([first, second]) }
        try await app.attachFiles([1: first, 2: second], to: show)
        app.play(show)
        let session = PlaybackSession(queue: try XCTUnwrap(app.playback))
        defer { session.stop() }
        session.start(app)
        try await waitFor { session.engine.playing && session.engine.duration > 39 }
        session.play(false)
        session.engine.seek(17)
        session.save()
        session.stop()
        try await waitFor {
            ((try? LibraryDisk.load(self.path).entries[self.show.id]?.progress[1]?.elapsed) ?? 0) > 16
        }
        let restored = AppModel(store: path)
        restored.play(show)
        let resumed = PlaybackSession(queue: try XCTUnwrap(restored.playback))
        defer { resumed.stop() }
        resumed.start(restored)
        try await waitFor { resumed.engine.playing && resumed.engine.position > 16 }
        XCTAssertLessThan(resumed.engine.position, 23)
        resumed.engine.seek(39)
        try await waitFor { resumed.index == 1 && resumed.engine.playing }
        XCTAssertTrue(restored.library.entries[show.id]?.progress[1]?.completed == true)
        XCTAssertEqual(restored.library.entries[show.id]?.nextEpisode, 2)
        resumed.select(0)
        resumed.select(1)
        try await waitFor { resumed.engine.position > 0.8 && resumed.engine.playing }
        XCTAssertEqual(resumed.track.number, 2)
        resumed.stop()
        try await waitFor {
            ((try? LibraryDisk.load(self.path).entries[self.show.id]?.progress[2]?.elapsed) ?? 0) > 0
        }
    }
}
