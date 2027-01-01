import Foundation
import Network
import KazumiCore
import Observation

@MainActor protocol RoomPlayback: AnyObject {
    var canSynchronize: Bool { get }
    var viewingState: ViewingState { get }
    var editingPosition: Bool { get }
    func prepareToSync() -> Float
    func restoreSpeedAfterSync(_ speed: Float)
    func follow(_ action: RoomUpdate)
    func flash(_ text: String)
}

/// One user-initiated room, tied to the current episode. A room can never load media.
@MainActor @Observable
final class WatchTogether {
    enum Phase: Equatable {
        case idle, connecting, joined, failed(String)
    }
    private(set) var phase: Phase = .idle
    private(set) var room: SyncplayRoom?
    private(set) var names: [String] = []
    private(set) var nickname: String?
    private(set) var latencyMS: Int?
    private(set) var lastAction: String?
    @ObservationIgnored private var peer: SyncplayPeer?
    @ObservationIgnored private var connection: SyncplayConnection?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private weak var owner: (any RoomPlayback)?
    @ObservationIgnored private var started = ContinuousClock.now
    @ObservationIgnored private var lastState = ContinuousClock.now
    @ObservationIgnored private var priorSpeed: Float?

    var active: Bool { phase == .connecting || phase == .joined }
    var status: String {
        switch phase {
        case .idle: "Syncplay"
        case .connecting: "正在连接"
        case .joined: "\(names.count) 人同步中"
        case .failed: "连接已断开"
        }
    }
    private var seconds: Double {
        let elapsed = started.duration(to: .now).components
        return 1 + Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }

    func join(
        _ room: SyncplayRoom, in player: any RoomPlayback,
        connect: (SyncplayRoom) throws -> SyncplayConnection = { try SyncplayConnection(room: $0) }
    ) {
        guard !active, player.canSynchronize else { return }
        self.room = room
        do {
            let link = try connect(room)
            owner = player
            priorSpeed = player.prepareToSync()
            connection = link
            peer = SyncplayPeer(room: room)
            started = .now
            lastState = started
            phase = .connecting
            listener = Task { [weak self] in
                do {
                    for try await message in link.messages {
                        guard !Task.isCancelled, self?.connection === link else { return }
                        try self?.receive(message, on: link)
                    }
                    if self?.connection === link { self?.disconnect("服务器已停止同步。") }
                } catch {
                    guard !Task.isCancelled, self?.connection === link else { return }
                    self?.disconnect(Self.reason(error))
                }
            }
            watchdog = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled, let self, self.connection === link else { return }
                    let timeout = self.phase == .connecting ? 12 : 15
                    guard self.lastState.duration(to: .now) < .seconds(timeout) else {
                        self.disconnect("等待房间状态超时。请检查网络和服务器后重新加入。")
                        return
                    }
                }
            }
        } catch { phase = .failed(Self.reason(error)) }
    }

    private func receive(_ message: JSONValue, on link: SyncplayConnection) throws {
        guard let owner, owner.canSynchronize else { leave(); return }
        guard
            let change = try peer?.handle(
                message, local: owner.viewingState, now: seconds,
                editing: owner.editingPosition)
        else { return }
        if change.joined {
            phase = .joined
            nickname = peer?.username
            lastState = .now
            owner.flash("已加入一起看")
        }
        if change.stateReceived { lastState = .now }
        if let peer {
            let members = peer.members.sorted()
            if members != names { names = members }
            if let latency = peer.latency { latencyMS = Int((latency * 1000).rounded()) }
        }
        if change.play != nil || change.seekTo != nil {
            let actor = change.actor == nickname ? "我" : (change.actor ?? "房间")
            let event: String
            if let play = change.play {
                event = play ? "播放" : "暂停"
            } else {
                event = "跳转至 " + MediaTime.string(change.seekTo ?? 0)
            }
            lastAction = actor + " · " + event
            owner.follow(change)
        }
        for response in change.outgoing { link.send(response) }
    }

    func localChange(seek: Bool) {
        guard phase == .joined, let owner, !owner.editingPosition, let link = connection,
            let message = peer?.changed(owner.viewingState, seek: seek, now: seconds)
        else { return }
        link.send(message)
        lastAction =
            seek
            ? "我 · 跳转至 " + MediaTime.string(owner.viewingState.position)
            : (owner.viewingState.paused ? "我 · 暂停" : "我 · 播放")
    }

    func leave() {
        disconnect(nil)
        room = nil
    }

    private func disconnect(_ error: String?) {
        let owner = owner
        self.owner = nil
        watchdog?.cancel()
        listener?.cancel()
        let link = connection
        connection = nil
        link?.cancel()
        listener = nil
        watchdog = nil
        peer = nil
        names = []
        nickname = nil
        latencyMS = nil
        lastAction = nil
        phase = error.map(Phase.failed) ?? .idle
        if let priorSpeed {
            owner?.restoreSpeedAfterSync(priorSpeed)
        }
        priorSpeed = nil
        if error != nil { owner?.flash("一起看已断开") }
    }

    private static func reason(_ error: any Error) -> String {
        switch error {
        case NWError.tls: "服务器证书未通过系统验证。请检查主机名或联系服务提供者。"
        case NWError.posix(.EPROTO): "服务器不支持 Syncplay 加密升级。已停止连接。"
        case let error as MediaError: error.localizedDescription
        default: "无法连接 Syncplay 服务，请检查主机名、端口和网络后重试。"
        }
    }

    deinit {
        listener?.cancel()
        watchdog?.cancel()
        connection?.cancel()
    }
}
