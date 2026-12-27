import Foundation
import Testing
@testable import KazumiCore

private let paused = ViewingState(position: 46, paused: true, duration: 1380)
private let hello = #"{"Hello":{"username":"安","room":{"name":"点映"}}}"#
private func message(_ text: String) throws -> JSONValue { try JSONValue(data: Data(text.utf8)) }

private func viewer(join: Bool = true) throws -> SyncplayPeer {
    var peer = SyncplayPeer(room: try SyncplayRoom(host: "LOCALHOST", port: 8996, name: "点映", nickname: " 安 "))
    if join { _ = try peer.handle(message(hello), local: paused, now: 1) }
    return peer
}

@Test func syncplayRequiresTLSAndCompleteRecords() throws {
    #expect(try JSONValue(data: SyncplayLines.negotiation)["TLS"]["startTLS"] == .string("send"))
    #expect(SyncplayLines.acceptsUpgrade(Data(#"{"TLS":{"startTLS":"true"}}"#.utf8)))
    #expect(!SyncplayLines.acceptsUpgrade(Data(#"{"TLS":{"startTLS":"false"}}"#.utf8)))
    #expect(!SyncplayLines.acceptsUpgrade(Data(#"{"TLS":{"startTLS":true},"Set":{}}"#.utf8)))
    #expect(!SyncplayLines.acceptsUpgrade(Data(#"{"TLS":{"startTLS":true}}{}"#.utf8)))
    var lines = SyncplayLines()
    let data = try SyncplayLines.encode(message(hello))
    let split = data.count / 2
    #expect(try lines.receive(data.prefix(split)).isEmpty)
    #expect(try lines.receive(Data(data.dropFirst(split)) + data) == [message(hello), message(hello)])
    #expect(throws: (any Error).self) { try lines.receive(Data("[1]\n".utf8)) }
    var long = SyncplayLines()
    #expect(throws: MediaError.tooLarge) { try long.receive(Data(repeating: 65, count: 65538)) }
    #expect(throws: (any Error).self) { try SyncplayLines.encode(.null) }
}

@Test func syncplayRequiresConfirmedRoomAndOmitsFileDetails() throws {
    var peer = try viewer(join: false)
    #expect(peer.room.endpoint == "localhost:8996")
    #expect(peer.hello["Hello"]["username"] == .string("安"))
    #expect(peer.hello["Hello"]["features"]["sharedPlaylists"] == .bool(false))
    #expect(throws: (any Error).self) {
        try SyncplayRoom(host: "\(UUID().uuidString)@example.invalid", port: 1, name: "x", nickname: "y")
    }
    #expect(throws: (any Error).self) { try SyncplayRoom(host: "[::1]", port: 1, name: "x", nickname: "a\nb") }
    #expect(throws: (any Error).self) { try SyncplayRoom(host: "localhost", port: 0, name: "x", nickname: "y") }
    #expect(try SyncplayRoom(host: "::1", port: 8996, name: "x", nickname: "y").endpoint == "[::1]:8996")
    #expect(peer.changed(paused, seek: true, now: 1) == nil)
    let early = try peer.handle(
        message(#"{"Set":{"playlist":{"files":["https://example.org"]}}}"#), local: paused, now: 1)
    #expect(early.outgoing.isEmpty && !early.joined)
    #expect(throws: (any Error).self) {
        try peer.handle(message(#"{"Hello":{"username":"安","room":{"name":"错误"}}}"#), local: paused, now: 2)
    }
    let joined = try peer.handle(message(hello), local: paused, now: 3)
    #expect(joined.joined)
    #expect(joined.outgoing.count == 2)
    #expect(
        joined.outgoing.first?["Set"]["file"]
            == .object(["name": .string("video"), "duration": .double(1380), "size": .int(0)]))
    #expect(peer.members == ["安"])
    #expect(throws: (any Error).self) { try peer.handle(message(hello), local: paused, now: 4) }
    #expect(throws: (any Error).self) {
        try peer.handle(message(#"{"Set":{"room":{"name":"其他房间"}}}"#), local: paused, now: 4)
    }
}

@Test func syncplayMembersStayInTheirRoom() throws {
    var peer = try viewer()
    _ = try peer.handle(message(#"{"List":{"点映":{"乙":{}},"别处":{"丙":{}}}}"#), local: paused, now: 20)
    #expect(peer.members == ["乙", "安"])
    _ = try peer.handle(
        message(#"{"Set":{"user":{"乙":{"event":{"left":true}},"丙":{"room":{"name":"点映"}}}}}"#),
        local: paused, now: 21)
    #expect(peer.members == ["丙", "安"])
    _ = try peer.handle(message(#"{"Set":{"user":{"丙":{"room":{"name":"另一个房间"}}}}}"#), local: paused, now: 22)
    #expect(peer.members == ["安"])
}

@Test func syncplayPreservesProgressAndRejectsStaleUpdates() throws {
    var peer = try viewer()
    let initial = try peer.handle(
        message(#"{"State":{"playstate":{"paused":true,"position":0}}}"#), local: paused, now: 2)
    #expect(initial.seekTo == nil)
    #expect(initial.outgoing.first?["State"]["playstate"]["position"].number == 46)
    #expect(initial.outgoing.first?["State"]["playstate"]["doSeek"].flag == true)
    let start = ViewingState(position: 48, paused: false, duration: 1380)
    let change = peer.changed(start, seek: false, now: 3)
    let sent = try #require(change)
    #expect(sent["State"]["ignoringOnTheFly"]["client"] == .int(2))
    let stale = try message(
        #"{"State":{"playstate":{"paused":true,"position":2},"ignoringOnTheFly":{"client":1}}}"#)
    let dropped = try peer.handle(stale, local: start, now: 3.1)
    #expect(dropped.seekTo == nil && dropped.play == nil)
    #expect(dropped.outgoing.first?["State"]["playstate"] == .null)
    let confirmed = try message(
        #"{"State":{"playstate":{"paused":true,"position":49},"ignoringOnTheFly":{"client":2}}}"#)
    let result = try peer.handle(confirmed, local: start, now: 3.2)
    #expect(result.seekTo == 49 && result.play == false)
    _ = peer.changed(paused, seek: false, now: 4)
    #expect(try peer.handle(confirmed, local: paused, now: 8).seekTo == 49)
}

@Test func syncplayRemoteSeekAndTimebaseAreBounded() throws {
    var peer = try viewer()
    _ = peer.changed(paused, seek: true, now: 7)
    let seek = try message(
        #"{"State":{"playstate":{"paused":false,"position":80,"doSeek":true,"setBy":"乙"},"ignoringOnTheFly":{"server":7},"ping":{"latencyCalculation":65,"clientLatencyCalculation":7}}}"#
    )
    let follow = try peer.handle(seek, local: paused, now: 7.5)
    #expect(follow.seekTo == 80.25 && follow.play == true && follow.actor == "乙")
    #expect(follow.outgoing.first?["State"]["ping"]["latencyCalculation"].number == 65)
    #expect(follow.outgoing.first?["State"]["ignoringOnTheFly"]["server"] == .int(7))
    #expect(follow.outgoing.first?["State"]["playstate"]["doSeek"] == .bool(false))
    let editing = try peer.handle(seek, local: paused, now: 8, editing: true)
    #expect(editing.seekTo == nil && editing.play == nil)
    #expect(editing.outgoing.first?["State"]["playstate"] == .null)
    let progress = ViewingState(position: 82.2, paused: false, duration: 1380)
    let close = try message(#"{"State":{"playstate":{"paused":false,"position":82}}}"#)
    #expect(try peer.handle(close, local: progress, now: 9).seekTo == nil)
    #expect(throws: (any Error).self) {
        try peer.handle(
            message(#"{"State":{"playstate":{"paused":false,"position":9000}}}"#), local: paused, now: 10)
    }
    #expect(throws: (any Error).self) {
        try peer.handle(close, local: ViewingState(position: 10, paused: true, duration: .infinity), now: 11)
    }
}
