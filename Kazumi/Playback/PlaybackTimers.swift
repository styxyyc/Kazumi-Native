import KazumiCore
import SwiftUI

@MainActor protocol PlaybackDisplayTarget: AnyObject {
    var playbackToken: PlaybackToken { get }
    var banner: String? { get set }
    var canDismissControls: Bool { get }
    var controls: Bool { get set }
    func accepts(_ token: PlaybackToken) -> Bool
    func clearScrubReturn()
}

@MainActor protocol PlaybackTimerTarget: PlaybackDisplayTarget {
    var sleepTime: Date? { get set }
    var endOfEpisodeSleep: Bool { get set }
    func sleepTimerExpired()
}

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
        cancelScrubReturn()
        hide?.cancel()
        note?.cancel()
        sleep?.cancel()
        deadline = nil
    }

    func bind(_ session: any PlaybackTimerTarget) {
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

    func expireScrubReturn(in session: any PlaybackDisplayTarget) {
        let token = session.playbackToken
        let deadline = clock.now + .seconds(5)
        scrub = Task { [weak session, clock] in
            do { try await clock.sleep(until: deadline) } catch { return }
            guard let session, session.accepts(token) else { return }
            session.clearScrubReturn()
        }
    }

    func armDismissal(_ session: any PlaybackDisplayTarget) {
        hide?.cancel()
        #if os(iOS)
        guard !UIAccessibility.isVoiceOverRunning else { return }
        #else
        guard !NSWorkspace.shared.isVoiceOverEnabled else { return }
        #endif
        let token = session.playbackToken
        hide = Task { [weak session, clock] in
            do { try await clock.sleep(for: .milliseconds(3600)) } catch { return }
            guard let session, session.accepts(token), session.canDismissControls
            else { return }
            withAnimation(.easeOut(duration: 0.22)) { session.controls = false }
        }
    }

    func flash(_ text: String, in session: any PlaybackDisplayTarget) {
        note?.cancel()
        session.banner = text
        let token = session.playbackToken
        note = Task { [weak session, clock] in
            do { try await clock.sleep(for: .milliseconds(1500)) } catch { return }
            guard let session, session.accepts(token) else { return }
            session.banner = nil
        }
    }

    func setSleep(_ minutes: Int?, in session: any PlaybackTimerTarget) {
        session.endOfEpisodeSleep = false
        session.sleepTime = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        deadline = minutes.map { clock.now + .seconds($0 * 60) }
        scheduleSleep(session)
    }

    private func scheduleSleep(_ session: any PlaybackTimerTarget) {
        sleep?.cancel()
        guard let deadline else { return }
        let token = session.playbackToken
        sleep = Task { [weak self, weak session, clock] in
            do { try await clock.sleep(until: deadline) } catch { return }
            guard let session, session.accepts(token), self?.deadline == deadline else { return }
            self?.deadline = nil
            session.sleepTimerExpired()
        }
    }
}
