import KazumiCore
import SwiftUI

/// All delayed UI work is tied to one playback token. A sleep timer belongs
/// to the viewer, so only its original deadline survives a change of item.
@MainActor final class PlaybackTimers {
    private let clock: PlaybackClock
    private var hide: Task<Void, Never>?
    private var note: Task<Void, Never>?
    private var scrub: Task<Void, Never>?
    private var sleep: Task<Void, Never>?
    private var deadline: PlaybackClock.Instant?

    init(clock: PlaybackClock) { self.clock = clock }

    isolated deinit {
        hide?.cancel()
        note?.cancel()
        scrub?.cancel()
        sleep?.cancel()
    }

    func stop() {
        hide?.cancel()
        note?.cancel()
        sleep?.cancel()
        deadline = nil
    }

    func bind(_ session: PlaybackSession) {
        hide?.cancel()
        note?.cancel()
        session.clearScrubReturn()
        session.banner = nil
        scheduleSleep(session)
    }

    func keepVisible() { hide?.cancel() }

    func cancelScrubReturn() {
        scrub?.cancel()
        scrub = nil
    }

    func expireScrubReturn(in session: PlaybackSession) {
        let token = session.playbackToken
        let deadline = clock.now + .seconds(5)
        scrub = Task { [weak session, clock] in
            do { try await clock.sleep(until: deadline) } catch { return }
            guard let session, session.accepts(token) else { return }
            session.clearScrubReturn()
        }
    }

    func armDismissal(_ session: PlaybackSession) {
        hide?.cancel()
        #if DEBUG && targetEnvironment(simulator)
        // After the menu closes, XCTest reads the new item's first displayed time from the pause button.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-UITesting"), arguments.contains("-observeEpisodeRestart"),
            session.index != session.queue.initial
        {
            return
        }
        #endif
        #if os(iOS)
        guard !UIAccessibility.isVoiceOverRunning else { return }
        #else
        guard !NSWorkspace.shared.isVoiceOverEnabled else { return }
        #endif
        let token = session.playbackToken
        hide = Task { [weak session, clock] in
            do { try await clock.sleep(for: .milliseconds(3600)) } catch { return }
            guard let session, session.accepts(token), session.engine.playing,
                session.seeking == nil, !session.showingSheet, session.issue == nil
            else { return }
            withAnimation(.easeOut(duration: 0.22)) { session.controls = false }
        }
    }

    func flash(_ text: String, in session: PlaybackSession) {
        note?.cancel()
        session.banner = text
        let token = session.playbackToken
        note = Task { [weak session, clock] in
            do { try await clock.sleep(for: .milliseconds(1500)) } catch { return }
            guard let session, session.accepts(token) else { return }
            session.banner = nil
        }
    }

    func setSleep(_ minutes: Int?, in session: PlaybackSession) {
        session.endOfEpisodeSleep = false
        session.sleepTime = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        deadline = minutes.map { clock.now + .seconds($0 * 60) }
        scheduleSleep(session)
    }

    private func scheduleSleep(_ session: PlaybackSession) {
        sleep?.cancel()
        guard let deadline else { return }
        let token = session.playbackToken
        sleep = Task { [weak self, weak session, clock] in
            do { try await clock.sleep(until: deadline) } catch { return }
            guard let session, session.accepts(token), self?.deadline == deadline else { return }
            self?.deadline = nil
            session.together.leave()
            session.play(false)
            session.sleepTime = nil
            session.flash("定时暂停")
        }
    }
}
