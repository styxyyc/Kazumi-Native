import Foundation

public struct SyncplayRoom: Sendable, Equatable {
    public let host: String
    public let port: UInt16
    public let name: String
    public let nickname: String

    public init(host: String, port: UInt16, name: String, nickname: String) throws {
        guard let host = ServerHost.normalized(host), port != 0 else {
            throw MediaError.message("请分别填写 Syncplay 主机和端口。")
        }
        guard let room = Self.text(name, limit: 80), let user = Self.text(nickname, limit: 24) else {
            throw MediaError.message("请填写房间名和昵称，最多分别为 80 字和 24 字。")
        }
        self.host = host
        self.port = port
        self.name = room
        self.nickname = user
    }

    fileprivate static func text(_ value: String, limit: Int) -> String? {
        guard let clean = value.nonEmpty, clean.count <= limit, clean.utf8.count <= limit * 4,
            !clean.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return clean
    }

    public var endpoint: String {
        (host.contains(":") ? "[\(host)]" : host) + ":" + String(port)
    }
}

/// Syncplay uses one JSON object per line. The plaintext portion can only negotiate TLS.
public struct SyncplayLines: Sendable {
    public static let negotiation = Data("{\"TLS\":{\"startTLS\":\"send\"}}\r\n".utf8)
    public static func acceptsUpgrade(_ bytes: Data) -> Bool {
        guard bytes.count < 1024, let payload = try? JSONValue(data: bytes),
            payload.object.count == 1, payload["TLS"].object.count == 1
        else { return false }
        let answer = payload["TLS"]["startTLS"]
        return answer == .string("true") || answer == .bool(true)
    }

    private var partial = Data()
    public init() {}

    public static func encode(_ value: JSONValue) throws -> Data {
        var data = try value.encoded()
        guard !value.object.isEmpty, data.count <= 65_536 else { throw MediaError.unexpectedData }
        data.append(contentsOf: [13, 10])
        return data
    }

    public mutating func receive(_ bytes: Data) throws -> [JSONValue] {
        var result: [JSONValue] = []
        for byte in bytes {
            if byte == 10 {
                if partial.last == 13 { partial.removeLast() }
                guard !partial.isEmpty, partial.count <= 65_536, result.count < 128 else {
                    throw MediaError.unexpectedData
                }
                let message = try JSONValue(data: partial)
                guard !message.object.isEmpty else { throw MediaError.unexpectedData }
                result.append(message)
                partial.removeAll(keepingCapacity: true)
            } else {
                guard partial.count < 65_537 else { throw MediaError.tooLarge }
                partial.append(byte)
            }
        }
        return result
    }
}

public struct ViewingState: Equatable, Sendable {
    public let position: Double
    public let paused: Bool
    public let duration: Double
    public init(position: Double, paused: Bool, duration: Double) {
        self.duration = duration.isFinite && duration > 0 ? duration : 0
        self.position = position.isFinite ? min(max(position, 0), self.duration) : 0
        self.paused = paused
    }
}

public struct RoomUpdate: Sendable {
    public var outgoing: [JSONValue] = []
    public var joined = false
    public var seekTo: Double?
    public var play: Bool?
    public var stateReceived = false
    public var actor: String?
}

/// Public protocol behavior only. Never accepts file names, media URLs, playlist changes or
/// instructions from room participants to load a different item on the local device.
public struct SyncplayPeer: Sendable {
    public let room: SyncplayRoom
    public private(set) var username: String?
    public private(set) var members = Set<String>()
    public private(set) var latency: Double?
    private var pending = 0
    private var issued = 0.0
    private var started = false
    private var lastServerToken: Double?
    public init(room: SyncplayRoom) { self.room = room }

    public var hello: JSONValue {
        .object([
            "Hello": .object([
                "username": .string(room.nickname),
                "room": .object(["name": .string(room.name)]),
                "version": .string("1.7.0"),
                "features": .object([
                    "sharedPlaylists": .bool(false), "readiness": .bool(false),
                    "chat": .bool(false), "managedRooms": .bool(false), "featureList": .bool(true),
                ]),
            ])
        ])
    }

    public mutating func changed(_ state: ViewingState, seek: Bool, now: Double) -> JSONValue? {
        guard username != nil, now.isFinite else { return nil }
        pending = pending >= 1_000_000 ? 1 : pending + 1
        issued = now
        started = true
        return sendState(state, seek: seek, now: now)
    }

    public mutating func handle(
        _ payload: JSONValue, local: ViewingState, now: Double, editing: Bool = false
    ) throws -> RoomUpdate {
        guard now.isFinite, (0.1...604_800).contains(local.duration) else {
            throw MediaError.message("当前影片没有可同步的时间轴。")
        }
        if payload["Error"] != .null {
            throw MediaError.message("服务器拒绝了请求。请核对昵称、房间及服务器访问要求。")
        }
        var update = RoomUpdate()
        if payload["Hello"] != .null {
            let hello = payload["Hello"]
            guard username == nil, let nick = SyncplayRoom.text(hello["username"].text, limit: 48),
                hello["room"]["name"].text == room.name
            else {
                throw MediaError.message("服务器确认的房间与所选房间不一致。")
            }
            username = nick
            members.insert(nick)
            update.joined = true
            // The protocol only considers participants with an open file as active viewers.
            // A constant label and a zero size keep the original title and file details private.
            let descriptor: JSONValue = .object([
                "duration": .double(local.duration), "name": .string("video"), "size": .int(0),
            ])
            update.outgoing.append(.object(["Set": .object(["file": descriptor])]))
            update.outgoing.append(.object(["List": .null]))
        }
        // Some servers announce users and playlists during room setup, before Hello.
        // Never act on that information until the room has been confirmed.
        guard let username else { return update }
        if payload["List"] != .null {
            let others = payload["List"][room.name].object.keys.prefix(128).compactMap {
                SyncplayRoom.text($0, limit: 48)
            }
            members = Set(others)
            members.insert(username)
        }
        let changes = payload["Set"]["user"].object
        for (name, details) in changes.prefix(128) {
            guard let nick = SyncplayRoom.text(name, limit: 48), nick != username else { continue }
            let place = details["room"]["name"].text
            if details["event"]["left"].flag || (!place.isEmpty && place != room.name) {
                members.remove(nick)
            } else if place == room.name && members.count < 128 {
                members.insert(nick)
            }
        }
        if let newRoom = payload["Set"]["room"]["name"].text.nonEmpty, newRoom != room.name {
            throw MediaError.message("服务器更改了房间。已停止同步。")
        }
        guard payload["State"] != .null else { return update }
        let state = payload["State"]
        guard !state.object.isEmpty else { throw MediaError.unexpectedData }
        update.stateReceived = true
        let ping = state["ping"]
        if let stamp = ping["clientLatencyCalculation"].number, (0...6).contains(now - stamp) {
            let rtt = now - stamp
            latency = latency.map { $0 * 0.8 + rtt * 0.2 } ?? rtt
        }
        lastServerToken = ping["latencyCalculation"].number
        let ack = state["ignoringOnTheFly"]
        let server = ack["server"].int.flatMap { (1...Int(Int32.max)).contains($0) ? $0 : nil }
        if server != nil || ack["client"].int == pending || now - issued > 3 { pending = 0 }
        let playback = state["playstate"]
        var reply = local
        if !editing, pending == 0, let time = playback["position"].number,
            case .bool(let paused) = playback["paused"]
        {
            guard time >= -1, time < local.duration + 3 else {
                throw MediaError.message("房间时间超出当前影片，请确认双方打开了同一集。")
            }
            let sender = SyncplayRoom.text(playback["setBy"].text, limit: 48)
            let emptyRoom =
                !started && time <= 0.01 && paused && members.count == 1 && (sender == nil || sender == username)
            started = true
            if emptyRoom && (local.position > 0.5 || !local.paused) {
                pending = 1
                issued = now
                update.outgoing.append(sendState(local, seek: true, now: now, server: server))
                return update
            }
            let forward = min((latency ?? 0) / 2, 0.8)
            let target = min(local.duration, max(0, time + (paused ? 0 : forward)))
            let drift = abs(target - local.position)
            let threshold = playback["doSeek"].flag ? 0.2 : paused ? 0.45 : 1.25
            if drift > threshold { update.seekTo = target }
            if local.paused != paused { update.play = !paused }
            if update.seekTo != nil || update.play != nil { update.actor = sender }
            reply = ViewingState(
                position: update.seekTo ?? local.position, paused: paused, duration: local.duration)
        }
        update.outgoing.append(
            sendState(editing || pending > 0 ? nil : reply, seek: false, now: now, server: server))
        return update
    }

    private mutating func sendState(
        _ state: ViewingState?, seek: Bool, now: Double, server: Int? = nil
    ) -> JSONValue {
        var ping: [String: JSONValue] = [
            "clientLatencyCalculation": .double(now), "clientRtt": .double(latency ?? 0),
        ]
        if let token = lastServerToken { ping["latencyCalculation"] = .double(token); lastServerToken = nil }
        var body: [String: JSONValue] = ["ping": .object(ping)]
        if let state {
            body["playstate"] = .object([
                "position": .double(state.position), "paused": .bool(state.paused), "doSeek": .bool(seek),
            ])
        }
        var acknowledgements: [String: JSONValue] = [:]
        if let server { acknowledgements["server"] = .int(server) }
        if pending > 0 { acknowledgements["client"] = .int(pending) }
        if !acknowledgements.isEmpty { body["ignoringOnTheFly"] = .object(acknowledgements) }
        return .object(["State": .object(body)])
    }
}
