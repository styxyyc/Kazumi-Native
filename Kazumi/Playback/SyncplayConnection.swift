import Foundation
import KazumiCore
import Network
import Security
import Synchronization

/// This adapter speaks only the plaintext STARTTLS preamble. Network.framework
/// takes ownership of all further bytes before the connection becomes ready.
private final class SyncplayUpgrade: NWProtocolFramerImplementation {
    static let label = "Syncplay STARTTLS"
    private var line = Data()
    private var upgraded = false

    required init(framer: NWProtocolFramer.Instance) {}

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
        framer.scheduleWakeup(wakeupTime: .milliseconds(7_000))
        framer.writeOutput(data: SyncplayLines.negotiation)
        return .willMarkReady
    }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        guard !upgraded else { return 0 }
        var end = false
        var complete = false
        _ = framer.parseInput(minimumIncompleteLength: 1, maximumLength: 1024) { bytes, final in
            end = final
            guard let bytes else { return 0 }
            var consumed = 0
            for byte in bytes {
                consumed += 1
                if byte == 10 { complete = true; break }
                self.line.append(byte)
                if self.line.count >= 1024 { break }
            }
            return consumed
        }
        guard complete || end || line.count >= 1024 else { return 1 }
        guard complete, SyncplayLines.acceptsUpgrade(line),
            let tls = framer.options["TLS"] as? NWProtocolTLS.Options
        else {
            framer.markFailed(error: .posix(.EPROTO))
            return 0
        }
        do {
            try framer.prependApplicationProtocol(options: tls)
            upgraded = true
            framer.scheduleWakeup(wakeupTime: .forever)
            framer.passThroughInput()
            framer.passThroughOutput()
            framer.markReady()
        } catch { framer.markFailed(error: .posix(.EPROTO)) }
        return 0
    }

    func handleOutput(
        framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message,
        messageLength: Int, isComplete: Bool
    ) {
        guard upgraded else { framer.markFailed(error: .posix(.EPROTO)); return }
        do { try framer.writeOutputNoCopy(length: messageLength) } catch { framer.markFailed(error: .posix(.EIO)) }
    }

    func wakeup(framer: NWProtocolFramer.Instance) {
        if !upgraded { framer.markFailed(error: .posix(.ETIMEDOUT)) }
    }
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}
}

/// Single-use TLS conversation. Input parsing runs off the main actor and both
/// directions have bounded queues, even when a server stops reading.
final class SyncplayConnection: Sendable {
    typealias Messages = AsyncThrowingStream<JSONValue, any Error>
    let messages: Messages
    private let output: Messages.Continuation
    private let connection: NWConnection
    private struct State: Sendable {
        var ready = false
        var closed = false
        var outstanding = 0
    }
    private let state = Mutex(State())

    init(room: SyncplayRoom, tls: NWProtocolTLS.Options = .init()) throws {
        let stream = Messages.makeStream(bufferingPolicy: .bufferingOldest(64))
        messages = stream.stream
        output = stream.continuation
        guard let port = NWEndpoint.Port(rawValue: room.port) else { throw MediaError.badAddress }
        let options = NWProtocolFramer.Options(definition: .init(implementation: SyncplayUpgrade.self))
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, room.host)
        options["TLS"] = tls
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        let link = NWConnection(host: .init(room.host), port: port, using: parameters)
        connection = link
        output.onTermination = { [weak self] reason in
            if case .cancelled = reason { self?.cancel() }
        }
        let hello = SyncplayPeer(room: room).hello
        link.stateUpdateHandler = { [weak self] status in
            guard let self else { return }
            switch status {
            case .ready:
                guard self.connection.metadata(definition: NWProtocolTLS.definition) is NWProtocolTLS.Metadata
                else {
                    self.finish(MediaError.message("未能确认加密连接。"))
                    return
                }
                let fresh = self.state.withLock { current -> Bool in
                    guard !current.ready && !current.closed else { return false }
                    current.ready = true
                    return true
                }
                guard fresh else { return }
                self.send(hello)
                self.read(SyncplayLines())
            case .failed(let error), .waiting(let error): self.finish(error)
            case .cancelled: self.finish(CancellationError())
            default: break
            }
        }
        link.start(queue: DispatchQueue(label: "app.kazuminative.syncplay"))
    }

    func send(_ message: JSONValue) {
        do {
            let data = try SyncplayLines.encode(message)
            guard
                state.withLock({ current in
                    guard current.ready, !current.closed, current.outstanding < 64 else { return false }
                    current.outstanding += 1
                    return true
                })
            else { throw MediaError.message("同步连接繁忙，请稍后重试。") }
            connection.send(
                content: data,
                completion: .contentProcessed { [weak self] error in
                    self?.state.withLock { $0.outstanding -= 1 }
                    if let error { self?.finish(error) }
                })
        } catch { finish(error) }
    }

    private func read(_ previous: SyncplayLines) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { [weak self] bytes, _, eof, error in
            guard let self, !self.state.withLock({ $0.closed }) else { return }
            var lines = previous
            do {
                if let bytes {
                    for value in try lines.receive(bytes) {
                        guard case .enqueued = self.output.yield(value) else { throw MediaError.tooLarge }
                    }
                }
                if let error { throw error }
                if eof { throw MediaError.message("服务器已关闭连接。") }
                self.read(lines)
            } catch { self.finish(error) }
        }
    }

    func cancel() { finish(CancellationError()) }

    private func finish(_ error: any Error) {
        let first = state.withLock { current -> Bool in
            guard !current.closed else { return false }
            current.closed = true
            return true
        }
        if first {
            output.finish(throwing: error)
            connection.cancel()
        }
    }

    deinit {
        if !state.withLock({ $0.closed }) { connection.cancel() }
    }
}
