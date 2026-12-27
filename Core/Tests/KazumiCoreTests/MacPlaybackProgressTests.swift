#if os(macOS)
import Foundation
import Testing
@testable import KazumiCore

@Suite struct MacPlaybackProgressTests {
    private func capture(
        _ progress: inout MacPlaybackProgress, seconds: Double = 17, episode: Int = 1,
        done: Bool = false, sample: Bool = false, ready: Bool = true, closed: Bool = false, finished: Bool = false,
        previous: PlaybackMark? = nil, now: ContinuousClock.Instant = .now
    ) -> PlaybackMark? {
        progress.checkpoint(
            episode: episode, elapsed: seconds, duration: 40, completed: done, diagnostic: sample, ready: ready,
            closed: closed, finished: finished, previous: previous, now: now)
    }

    @Test func explicitSaveBeatsTimerAndClosesOnlyOnce() throws {
        var progress = MacPlaybackProgress()
        let start = ContinuousClock.now
        #expect(progress.isDue(at: start))
        let playing = try #require(capture(&progress, now: start))
        #expect(!progress.isDue(at: start + .milliseconds(4999)))
        #expect(progress.isDue(at: start + .seconds(5)))
        let paused = try #require(capture(&progress, seconds: 19, previous: playing, now: start + .seconds(2)))
        #expect(!progress.isDue(at: start + .seconds(5)))
        #expect(capture(&progress, seconds: 19, previous: paused) == nil)
        #expect(capture(&progress, seconds: 24, closed: true, previous: paused) == nil)
        #expect(capture(&progress, seconds: 4, previous: paused)?.resume == 4)
    }

    @Test func invalidFramesAndDiagnosticsLeaveExistingHistoryAlone() {
        var progress = MacPlaybackProgress()
        let old = PlaybackMark(episode: 1, elapsed: 31, duration: 40)
        for seconds: Double in [-1, 0, 0.25, .infinity, .nan] {
            #expect(capture(&progress, seconds: seconds, previous: old) == nil)
        }
        #expect(capture(&progress, sample: true, previous: old) == nil)
        #expect(capture(&progress, ready: false, previous: old) == nil)
        #expect(capture(&progress, episode: 0) == nil)
        #expect(capture(&progress, episode: 100_001) == nil)
    }

    @Test func finishCannotBeUndoneByStopAndARealReplayIsAllowed() throws {
        var progress = MacPlaybackProgress()
        let mark = try #require(capture(&progress, seconds: 36, done: true, finished: true))
        #expect(mark.completed && mark.resume == 0)
        #expect(capture(&progress, seconds: 36, finished: true, previous: mark) == nil)
        #expect(capture(&progress, seconds: 36, done: true, finished: true, previous: mark) == nil)
        #expect(capture(&progress, seconds: 6, previous: mark)?.resume == 6)
        #expect(capture(&progress, seconds: 6, episode: 3, previous: mark)?.episode == 3)
    }

    @Test func switchingAndClosingPersistTheCorrectEpisodeDespiteLateWrites() async throws {
        let root = URL.temporaryDirectory.appending(path: "MacProgress-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "history.json")
        let disk = LibraryDisk(file: file)
        let show = Show.personal(title: "临时媒体", count: 4)
        var library = MediaLibrary()
        var progress = MacPlaybackProgress()
        let first = try #require(capture(&progress))
        library.edit(show) { $0.record(first) }
        try await disk.save(library, revision: 1)
        let old = library
        let moved = try #require(capture(&progress, seconds: 21, previous: first))
        library.edit(show) { $0.record(moved) }
        let third = try #require(capture(&progress, seconds: 7, episode: 3))
        library.edit(show) { $0.record(third) }
        try await disk.save(library, revision: 3)
        try await disk.save(old, revision: 2)
        let fresh = try #require(LibraryDisk.load(file).entries[show.id])
        #expect(fresh.progress[1]?.resume == 21)
        #expect(fresh.progress[2] == nil)
        #expect(fresh.progress[3]?.resume == 7)
    }

    @Test @MainActor func duplicateQuitFailureCancelAndRetryUseOneReplyPerAttempt() async throws {
        let quit = MacQuitCoordinator()
        let root = URL.temporaryDirectory.appending(path: "MacQuit-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let blocker = root.appending(path: "folder")
        let data = Data("保留此文件".utf8)
        try data.write(to: blocker)
        let file = blocker.appending(path: "library.json")
        let disk = LibraryDisk(file: file)
        let show = Show.personal(title: "退出重试")
        var attempts = 0
        var failures = 0
        var response: [Bool] = []
        func request(_ seconds: Double) async {
            await withCheckedContinuation { (finished: CheckedContinuation<Void, Never>) in
                quit.request {
                    attempts += 1
                    var state = MediaLibrary()
                    state.edit(show) { $0.record(PlaybackMark(episode: 1, elapsed: seconds, duration: 40)) }
                    try await disk.save(state, revision: attempts)
                } quitOnFailure: { _ in
                    failures += 1
                    return false
                } reply: { success in
                    response.append(success)
                    finished.resume()
                }
                #expect(quit.pending)
                quit.request {
                    Issue.record("Second quit ran while a write was pending")
                } quitOnFailure: { _ in true } reply: { _ in Issue.record("Duplicate reply") }
            }
        }
        await request(8)
        #expect(response == [false])
        #expect(!quit.pending && failures == 1)
        #expect(try Data(contentsOf: blocker) == data)
        try FileManager.default.moveItem(at: blocker, to: root.appending(path: "retained"))
        await request(23)
        #expect(!quit.pending && response == [false, true])
        #expect(attempts == 2 && failures == 1)
        #expect(try LibraryDisk.load(file).entries[show.id]?.progress[1]?.resume == 23)
    }

    @Test @MainActor func explicitQuitAfterFailureIsHonored() async {
        let quit = MacQuitCoordinator()
        let accepted = await withCheckedContinuation { reply in
            quit.request {
                throw CocoaError(.fileWriteUnknown)
            } quitOnFailure: { _ in true } reply: { reply.resume(returning: $0) }
        }
        #expect(accepted && !quit.pending)
    }
}
#endif
