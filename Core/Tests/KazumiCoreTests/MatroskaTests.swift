import Foundation
import Testing
@testable import KazumiCore

private func withMovie<T>(_ contents: Data, _ body: (URL) throws -> T) throws -> T {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mkv")
    defer { try? FileManager.default.removeItem(at: url) }
    try contents.write(to: url, options: .atomic)
    return try body(url)
}

@Test func matroskaLacingAndBoundaries() throws {
    func sizes(_ mode: Int, _ header: [UInt8], _ bytes: Int) throws -> [Int] {
        let data = Data(header) + Data(repeating: 0, count: bytes)
        return try withMovie(data + Data(repeating: 0, count: 32)) { url in
            let reader = try MatroskaReader(url: url)
            var index = 0
            let sizes = try reader.frameSizes(at: &index, until: data.count, mode: mode)
            #expect(index + sizes.reduce(0, +) == data.count)
            return sizes
        }
    }
    #expect(try sizes(0, [], 7) == [7])
    #expect(try sizes(1, [2, 255, 2, 3], 264) == [257, 3, 4])
    #expect(try sizes(2, [3], 24) == [6, 6, 6, 6])
    #expect(try sizes(3, [3, 0x84, 0xbe, 0xc1], 14) == [4, 3, 5, 2])
    #expect(throws: MatroskaIssue.self) { try sizes(0, [], 0) }
    #expect(throws: MatroskaIssue.self) { try sizes(1, [1, 255], 1) }
    #expect(throws: MatroskaIssue.self) { try sizes(2, [2], 8) }
    #expect(throws: MatroskaIssue.self) { try sizes(3, [2, 0x81, 0xbe], 4) }
    #expect(throws: MatroskaIssue.self) { try sizes(3, [3, 0], 1) }
}

@Test func matroskaConfigurationAndFrameValidation() throws {
    let audio = try MatroskaAAC(configuration: Data([0x11, 0x90]))
    #expect(audio.frequency == 48_000 && audio.channels == 2)
    #expect(audio.cookie.count == 27)
    let audio44100 = try MatroskaAAC(configuration: Data([0x12, 0x10, 0x56, 0xe5, 0]))
    #expect(audio44100.frequency == 44_100)
    #expect(throws: MatroskaIssue.audio) { try MatroskaAAC(configuration: Data([0x29, 0x90])) }
    #expect(throws: MatroskaIssue.audio) { try MatroskaAAC(configuration: Data([0x12, 0x10, 0xff])) }
    let avc = try MatroskaVideo(
        codec: .avc, configuration: Data([1, 100, 0, 31, 255, 225, 0, 2, 0x67, 0x01, 1, 0, 2, 0x68, 2]))
    #expect(avc.parameterSets.count == 2 && avc.headerLength == 4)
    try avc.validate(Data([0, 0, 0, 1, 0x67, 0, 0, 0, 2, 0x68, 0x45]))
    #expect(throws: MatroskaIssue.video) { try avc.validate(Data([0, 0, 0, 2, 0x28])) }
    #expect(throws: MatroskaIssue.video) { try avc.validate(Data([255, 255, 255, 255, 1, 2])) }
    #expect(throws: MatroskaIssue.video) { try avc.validate(Data([0, 0, 0, 0])) }
    var hevc = Data(repeating: 0, count: 23)
    hevc[0] = 1
    hevc[21] = 3
    hevc[22] = 3
    for type in UInt8(32)...34 { hevc.append(contentsOf: [type, 0, 1, 0, 2, type << 1, 1]) }
    let output = try MatroskaVideo(codec: .hevc, configuration: hevc)
    #expect(output.hevc && output.parameterSets.count == 3)
    #expect(throws: MatroskaIssue.video) { try MatroskaVideo(codec: .hevc, configuration: hevc.dropLast()) }
}

@Test func matroskaFLACClockAndMetadata() throws {
    // Fixed 4608-sample stereo blocks from four seconds of Apple-encoded digital silence.
    let info =
        Data([
            0x66, 0x4c, 0x61, 0x43, 0x80, 0, 0, 34, 0x12, 0, 0x12, 0, 0, 0, 16, 0, 0, 18,
            0x0b, 0xb8, 3, 0x70, 0, 2, 0xee, 0,
        ]) + Data(repeating: 0, count: 16)
    let flac = try MatroskaFLAC(configuration: info)
    #expect(flac.frequency == 48_000 && flac.channels == 2 && flac.bits == 24)
    #expect(flac.blockSize == 4608 && flac.sampleCount == 192_000)
    #expect(flac.cookie.count == 50 && flac.cookie.suffix(38) == info.suffix(38))
    var withPadding = info + Data([0x81, 0, 0, 2, 0, 0])
    withPadding[4] = 0
    #expect(try MatroskaFLAC(configuration: withPadding).cookie == flac.cookie)
    for end in 0..<withPadding.count {
        #expect(throws: MatroskaIssue.audio) { try MatroskaFLAC(configuration: withPadding.prefix(end)) }
    }
    for (index, value) in [
        (0, 1), (4, 0x81), (7, 33), (9, 1), (18, 0xff), (20, 0x0f), (21, 0x80), (42, 0x80), (42, 0xff),
    ] {
        var malformed = withPadding
        malformed[index] = UInt8(value)
        #expect(throws: MatroskaIssue.audio) { try MatroskaFLAC(configuration: malformed) }
    }
    let first = Data([0xff, 0xf8, 0x5a, 0x1c, 0, 0x82]) + Data(repeating: 0, count: 10)
    let last = Data([0xff, 0xf8, 0x7a, 0x1c, 41, 0x0b, 0xff, 0xe5]) + Data(repeating: 0, count: 10)
    #expect(try flac.samples(in: first, index: 0, last: false) == 4608)
    #expect(try flac.samples(in: last, index: 41, last: true) == 3072)
    #expect(throws: MatroskaIssue.timing) { try flac.samples(in: first, index: 0, last: true) }
    #expect(throws: MatroskaIssue.timing) { try flac.samples(in: last, index: 41, last: false) }
    #expect(throws: MatroskaIssue.timing) { try flac.samples(in: first, index: 1, last: false) }
    for (index, value) in [(0, 0), (1, 0xf9), (2, 0x5f), (3, 0x18), (3, 0x0c), (4, 0xfe), (5, 0)] {
        var malformed = first
        malformed[index] = UInt8(value)
        #expect(throws: MatroskaIssue.audio) { try flac.samples(in: malformed, index: 0, last: false) }
    }
    var sixteen = info
    sixteen[20] = 2
    sixteen[21] = 0xf0
    let smaller = try MatroskaFLAC(configuration: sixteen)
    let last16 = Data([0xff, 0xf8, 0x7a, 0x18, 41, 0x0b, 0xff, 0xbd]) + Data(repeating: 0, count: 8)
    #expect(smaller.bits == 16)
    #expect(try smaller.samples(in: last16, index: 41, last: true) == 3072)
    #expect(throws: MatroskaIssue.audio) { try smaller.samples(in: last16.prefix(12), index: 41, last: true) }
    let overlong = Data([0xff, 0xf8, 0x5a, 0x1c, 0xc0, 0x80]) + Data(repeating: 0, count: 10)
    #expect(throws: MatroskaIssue.audio) { try flac.samples(in: overlong, index: 0, last: false) }
}

@Test func matroskaPresentationAndDecodeOrder() throws {
    func track(_ values: [Int64]) -> MatroskaMovie.Track {
        let frames = values.map {
            MatroskaMovie.Packet(offset: 0, size: 10, time: $0 * 1_000_000, duration: 40_000_000, sync: $0 == 0)
        }
        return .init(codec: .avc, language: nil, name: nil, isDefault: true, configuration: Data(), packets: frames)
    }
    let video = track([0, 160, 80, 40, 120, 200])
    let timeline = try MatroskaVideoTimeline(track: video)
    var last = Int64.min
    for (index, frame) in video.packets.enumerated() {
        let (decode, duration) = try timeline.clock(at: index)
        #expect(decode > last && decode <= frame.time)
        #expect(duration == 40_000_000)
        last = decode
    }
    #expect(throws: MatroskaIssue.timing) { try timeline.clock(at: -1) }
    #expect(throws: MatroskaIssue.timing) { try MatroskaVideoTimeline(track: track([0, 80, 80])) }
    #expect(throws: MatroskaIssue.timing) { try MatroskaVideoTimeline(track: track([40, 0, 80])) }
}

private func tinyMovie(
    codec: String = "V_MPEG4/ISO/AVC", kind: UInt8 = 1, extra: Data = Data(),
    time: [UInt8] = [0], frame: [UInt8] = [0x81, 0, 1, 0x80, 0, 0, 0, 1, 0x67]
) -> Data {
    func el(_ key: [UInt8], _ bytes: Data) -> Data {
        precondition(bytes.count < 127)
        return Data(key) + Data([0x80 | UInt8(bytes.count)]) + bytes
    }
    let header = el([0x1A, 0x45, 0xDF, 0xA3], el([0x42, 0x82], Data("matroska".utf8)))
    let settings = el([0xD7], Data([1])) + el([0x83], Data([kind])) + el([0x86], Data(codec.utf8)) + extra
    let tracks = el([0x16, 0x54, 0xAE, 0x6B], el([0xAE], settings))
    let cluster = el([0x1F, 0x43, 0xB6, 0x75], el([0xE7], Data(time)) + el([0xA3], Data(frame)))
    return header + el([0x18, 0x53, 0x80, 0x67], tracks + cluster)
}

@Test func matroskaIndexRejectsTruncationAndIncompatibleTracks() throws {
    func parse(_ data: Data) throws -> MatroskaMovie {
        try withMovie(data) { try MatroskaMovie(file: $0) }
    }
    let bytes = tinyMovie()
    let movie = try parse(bytes)
    let packet = try #require(movie.video.packets.first)
    #expect(packet.size == 5)
    #expect(packet.time == 1_000_000)
    #expect(packet.offset + packet.size == bytes.count)
    #expect(throws: MatroskaIssue.encoded) { try parse(tinyMovie(extra: Data([0x6D, 0x80, 0x80]))) }
    #expect(throws: MatroskaIssue.audio) { try parse(tinyMovie(codec: "A_DTS", kind: 2)) }
    #expect(throws: MatroskaIssue.video) { try parse(tinyMovie(codec: "V_VP9")) }
    #expect(throws: MatroskaIssue.subtitle) { try parse(tinyMovie(codec: "S_HDMV/PGS", kind: 17)) }
    #expect(throws: MatroskaIssue.timing) { try parse(tinyMovie(time: [0x7f, 255, 255, 255, 255, 255, 255, 255])) }
    #expect(throws: MatroskaIssue.invalidFile) { try parse(tinyMovie(frame: [0, 255, 255, 255, 255, 0])) }
    #expect(throws: MatroskaIssue.invalidFile) { try parse(tinyMovie(frame: [0x83, 0, 0, 0x80, 0])) }
    for count in 0..<bytes.count {
        #expect(throws: MatroskaIssue.self) { try parse(bytes.prefix(count)) }
    }
}
