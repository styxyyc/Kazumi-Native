import Foundation
import KazumiCore
import Observation

@MainActor protocol RendererPlayback: AnyObject {
    var castURL: URL? { get }
    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    var testingRenderer: Bool { get }
    #endif
    var notice: String? { get set }
    func prepareForRenderer() -> (position: Double, duration: Double)
    func rendererChanged()
    func updateSystem(playing: Bool?)
    func returnedFromRenderer(position: Double, resume: Bool)
}

/// The user approves the handoff after identifying a device. The remote transport
/// never starts just because a device was saved or a player sheet was opened.
@MainActor @Observable
final class RendererSession {
    enum Stage: Equatable {
        case idle, checking, ready, loading, remote
    }

    private(set) var stage: Stage = .idle
    private(set) var device: NetworkRenderer?
    private(set) var state: RendererState = .unknown
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var busy = false
    private(set) var unavailable = false
    private(set) var issue: String?
    @ObservationIgnored private let transport: any RendererTransport
    @ObservationIgnored private weak var player: (any RendererPlayback)?
    @ObservationIgnored private var media: URL?
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var polling = false

    init(transport: any RendererTransport = RendererClient()) { self.transport = transport }

    var active: Bool { stage == .remote }
    var preparing: Bool { stage == .checking || stage == .loading }
    var playing: Bool { state == .playing || state == .changing }

    func inspect(_ address: RendererAddress) {
        guard !active, !preparing else { return }
        invalidate()
        let key = revision
        stage = .checking
        operation = Task { [weak self, transport] in
            do {
                let receiver = try await transport.identify(address)
                guard let self, !Task.isCancelled, self.revision == key else { return }
                self.device = receiver
                self.stage = .ready
                self.operation = nil
            } catch {
                guard let self, !Task.isCancelled, self.revision == key else { return }
                self.issue = Self.errorText(error)
                self.stage = .idle
                self.operation = nil
            }
        }
    }

    func discardSetup() {
        guard !active else { return }
        invalidate()
    }

    func handoff(_ source: URL, from player: any RendererPlayback) {
        guard stage == .ready, let device, player.castURL == source, WebAddress.allowed(source) else { return }
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if player.testingRenderer && device.address != .testDevice { return }
        #endif
        issue = nil
        stage = .loading
        media = source
        self.player = player
        let (resume, length) = player.prepareForRenderer()
        let key = revision
        operation = Task { [weak self, transport] in
            var sent = false
            do {
                _ = try await transport.send(.setMedia(source), to: device)
                sent = true
                try Task.checkCancellation()
                _ = try await transport.send(.play, to: device)
                try Task.checkCancellation()
                var initial: Double = 0
                var warning: String?
                if resume >= 2 && length > resume + 1 {
                    do {
                        guard case .position(let info) = try await transport.send(.position, to: device),
                            info.matches(source)
                        else { throw MediaError.unexpectedData }
                        try Task.checkCancellation()
                        _ = try await transport.send(.seek(resume), to: device)
                        initial = resume
                    } catch {
                        warning = "已开始投屏，接收端未确认续播位置。"
                    }
                }
                guard let self, !Task.isCancelled, self.revision == key else { return }
                self.duration = length
                self.position = initial
                self.state = .playing
                self.stage = .remote
                self.issue = warning
                self.operation = nil
                self.player?.rendererChanged()
            } catch {
                guard let self, !Task.isCancelled, self.revision == key else { return }
                self.issue = (sent ? "接收端已收到网址。" : "") + Self.errorText(error)
                self.stage = .ready
                self.operation = nil
            }
        }
    }

    /// Pull actual renderer time instead of guessing from a local clock.
    /// A result that raced a newer action or came from an old session is discarded.
    func refresh() async {
        guard active, !busy, !polling, let device, let media else { return }
        polling = true
        defer { polling = false }
        let key = revision
        do {
            let reply = try await transport.send(.position, to: device)
            guard active, revision == key, !Task.isCancelled else { return }
            guard case .position(let observed) = reply else { throw MediaError.unexpectedData }
            guard observed.uri != nil else {
                unavailable = true
                issue = Self.noIdentity
                player?.updateSystem(playing: nil)
                return
            }
            guard observed.matches(media) else { replaced(); return }
            let status = try await transport.send(.state, to: device)
            guard active, revision == key, !Task.isCancelled else { return }
            guard case .state(let state) = status else { throw MediaError.unexpectedData }
            if let value = observed.duration, value > 0 { duration = value }
            // Some TVs reset their counter to zero immediately after Stop.
            if let elapsed = observed.position, elapsed > 0 || (state != .stopped && state != .empty) {
                position = duration > 0 ? min(elapsed, duration) : elapsed
            }
            self.state = state
            if unavailable { issue = nil }
            failures = 0
            unavailable = false
            player?.rendererChanged()
        } catch {
            guard active, revision == key, !Task.isCancelled else { return }
            failures += 1
            if failures >= 2 {
                unavailable = true
                issue = Self.errorText(error)
                player?.updateSystem(playing: nil)
            }
        }
    }

    func play(_ enabled: Bool) { perform(enabled ? .play : .pause) }

    func seek(to value: Double) {
        guard duration > 1, value.isFinite else { return }
        perform(.seek(min(max(0, value), duration - 1)))
    }

    func stop(resumeHere: Bool) { perform(.stop, resumeHere: resumeHere) }

    private func perform(_ command: RendererCommand, resumeHere: Bool = false) {
        guard active, !busy, let device, let media else { return }
        revision = UUID()
        let key = revision
        issue = nil
        busy = true
        operation = Task { [weak self, transport] in
            do {
                // Poll immediately before controlling a TV that may now be in use by someone else.
                let reply = try await transport.send(.position, to: device)
                guard let self, self.active, !Task.isCancelled, self.revision == key else { return }
                guard case .position(let before) = reply else { throw MediaError.unexpectedData }
                guard before.uri != nil else { throw MediaError.message(Self.noIdentity) }
                guard before.matches(media) else { self.replaced(); return }
                if let seconds = before.position, seconds > 0 {
                    self.position = self.duration > 0 ? min(self.duration, seconds) : seconds
                }
                _ = try await transport.send(command, to: device)
                guard self.active, !Task.isCancelled, self.revision == key else { return }
                self.busy = false
                self.operation = nil
                self.failures = 0
                self.unavailable = false
                switch command {
                case .play: self.state = .playing
                case .pause: self.state = .paused
                case .seek(let value): self.position = value.rounded(.down)
                case .stop: self.detach(resumeHere: resumeHere); return
                default: break
                }
                self.player?.rendererChanged()
            } catch {
                guard let self, self.active, !Task.isCancelled, self.revision == key else { return }
                self.issue = Self.errorText(error)
                self.busy = false
                self.operation = nil
            }
        }
    }

    private func replaced() {
        let owner = player
        detach(resumeHere: false)
        owner?.notice = "接收端已切换到其他内容，已断开控制。"
    }

    func detach(resumeHere: Bool = false) {
        let owner = player
        let seconds = position
        let wasActive = active
        invalidate()
        if wasActive { owner?.returnedFromRenderer(position: seconds, resume: resumeHere) }
    }

    func invalidate() {
        revision = UUID()
        operation?.cancel()
        operation = nil
        stage = .idle
        player = nil
        media = nil
        device = nil
        state = .unknown
        issue = nil
        busy = false
        unavailable = false
        failures = 0
        position = 0
        duration = 0
    }

    private static func errorText(_ error: any Error) -> String {
        if let failure = error as? MediaError { return readableError(failure) }
        return "无法联系接收端。请检查地址、无线网络和“本地网络”权限。"
    }

    private static let noIdentity = "暂时无法核对电视上的视频，已暂停控制。请重新检查，或使用电视遥控器。"

    deinit { operation?.cancel() }
}
