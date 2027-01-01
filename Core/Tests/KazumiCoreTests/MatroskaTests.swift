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
    time: [UInt8] = [0], frame: [UInt8] = [0x81, 0, 1, 0x80, 0, 0, 0, 1, 0x67],
    scale: Data? = nil
) -> Data {
    func el(_ key: [UInt8], _ bytes: Data) -> Data {
        precondition(bytes.count < 127)
        return Data(key) + Data([0x80 | UInt8(bytes.count)]) + bytes
    }
    let header = el([0x1A, 0x45, 0xDF, 0xA3], el([0x42, 0x82], Data("matroska".utf8)))
    var settings = el([0xD7], Data([1])) + el([0x83], Data([kind])) + el([0x86], Data(codec.utf8)) + extra
    if codec == "V_MPEG4/ISO/AVC" { settings += el([0x63, 0xa2], MKV.avc) }
    let tracks = el([0x16, 0x54, 0xAE, 0x6B], el([0xAE], settings))
    let cluster = el([0x1F, 0x43, 0xB6, 0x75], el([0xE7], Data(time)) + el([0xA3], Data(frame)))
    let info = scale.map { el([0x15, 0x49, 0xa9, 0x66], el([0x2a, 0xd7, 0xb1], $0)) } ?? Data()
    return header + el([0x18, 0x53, 0x80, 0x67], info + tracks + cluster)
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

@Test func matroskaMain10ConfigurationBounds() throws {
    // Synthetic hvcC records cover parsing only. VerifyMatroska --main10 checks real decoding.
    func record(_ groups: [UInt8]) -> Data {
        var bytes = Data([1, 2, 0x20, 0, 0, 0, 0x90, 0, 0, 0, 0, 0, 93, 0xf0, 0, 0xfc, 0xfd, 0xfa, 0xfa, 0, 0, 3])
        bytes.append(UInt8(groups.count))
        for kind in groups { bytes.append(contentsOf: [0x80 | kind, 0, 1, 0, 2, kind << 1, 1]) }
        return bytes
    }
    let groups: [UInt8] = [32, 33, 34]
    let complete = record(groups)
    let video = try MatroskaVideo(codec: .hevc, configuration: complete)
    #expect(video.hevc && video.headerLength == 4)
    #expect(video.parameterSets == [Data([64, 1]), Data([66, 1]), Data([68, 1])])
    try video.validate(Data([0, 0, 0, 2, 0x26, 1]))
    for count in 0..<complete.count {
        #expect(throws: MatroskaIssue.video) {
            try MatroskaVideo(codec: .hevc, configuration: complete.prefix(count))
        }
    }
    for missing in groups {
        let incomplete = record(groups.filter { $0 != missing })
        #expect(throws: MatroskaIssue.video) { try MatroskaVideo(codec: .hevc, configuration: incomplete) }
    }
    var wrongNAL = complete
    wrongNAL[28] = 66  // Claims VPS but contains SPS.
    #expect(throws: MatroskaIssue.video) { try MatroskaVideo(codec: .hevc, configuration: wrongNAL) }
    #expect(throws: MatroskaIssue.video) { try video.validate(Data([0, 0, 0, 1, 0x26])) }
}

@Test func matroskaNonZeroOriginAndReorderLimits() throws {
    func timeline(_ ns: [Int64]) throws -> MatroskaVideoTimeline {
        let packets = ns.enumerated().map { index, time in
            MatroskaMovie.Packet(offset: index, size: 1, time: time, duration: 40_000_000, sync: index == 0)
        }
        return try MatroskaVideoTimeline(
            track: .init(
                codec: .hevc, language: nil, name: nil, isDefault: true, configuration: Data(), packets: packets))
    }
    let start: Int64 = 9_500_000_000
    let ordered = try timeline([start, start + 80_000_000, start + 40_000_000, start + 120_000_000])
    for i in 0..<4 {
        let frame = try ordered.clock(at: i)
        #expect(frame.decode == start + (Int64(i) - 1) * 40_000_000)
        #expect(frame.duration == 40_000_000)
    }
    #expect(throws: MatroskaIssue.timing) { try timeline([80_000_000, 0, 40_000_000, 120_000_000]) }
    #expect(throws: MatroskaIssue.timing) { try timeline([start, start + 99_999]) }
    let boundary = try timeline([start, start + 100_000])
    #expect(try boundary.clock(at: 0).duration == 100_000)
    #expect(throws: MatroskaIssue.timing) { try timeline([0, 5_040_000_001, 40_000_000]) }
    let reordered = try timeline([0, 5_040_000_000, 40_000_000])
    #expect(try reordered.clock(at: 0).decode == -5_000_000_000)
}

@Test func matroskaNegativeBlockTimeLimit() throws {
    // 10 ms per tick makes both sides of the -60 s limit fit a signed block offset.
    func movie(_ offset: Int16) throws -> MatroskaMovie {
        let ticks = UInt16(bitPattern: offset)
        let frame: [UInt8] = [0x81, UInt8(ticks >> 8), UInt8(ticks & 0xff), 0x80, 0, 0, 0, 1, 0x67]
        let scale = Data([0x98, 0x96, 0x80])
        return try withMovie(tinyMovie(frame: frame, scale: scale)) { try MatroskaMovie(file: $0) }
    }
    let accepted = try movie(-6_000)
    #expect(accepted.origin == -60_000_000_000)
    #expect(throws: MatroskaIssue.timing) { try movie(-6_001) }
}

private enum MKV {
    static let avc = Data([1, 100, 0, 31, 255, 225, 0, 2, 0x67, 1, 1, 0, 2, 0x68, 2])
    static let opus = Data("OpusHead".utf8) + Data([1, 2, 0x38, 1, 0x80, 0xbb, 0, 0, 0, 0, 0])

    static func element(_ key: UInt32, _ value: Data) -> Data {
        let id = withUnsafeBytes(of: key.bigEndian) { Data($0.drop(while: { $0 == 0 })) }
        precondition(value.count < 16383)
        let size = value.count < 127 ? Data([0x80 | UInt8(value.count)])
            : Data([0x40 | UInt8(value.count >> 8), UInt8(truncatingIfNeeded: value.count)])
        return id + size + value
    }

    static func integer(_ key: UInt32, _ value: Int64) -> Data {
        element(key, withUnsafeBytes(of: value.bigEndian) { Data($0) })
    }

    static func track(_ n: UInt8, _ kind: UInt8, _ name: String, _ config: Data = Data(), extra: Data = Data()) -> Data {
        var t = element(0xd7, Data([n])) + element(0x83, Data([kind])) + element(0x86, Data(name.utf8))
        if !config.isEmpty { t += element(0x63a2, config) }
        return element(0xae, t + extra)
    }

    static let video = track(1, 1, "V_MPEG4/ISO/AVC", avc)
    static let audio = track(2, 2, "A_AAC", Data([0x11, 0x90]))

    static func block(_ n: UInt8, _ body: [UInt8] = [1], ticks: Int16 = 0,
                      flags: UInt8 = 0x80, padding: Int64? = nil) -> Data {
        let u = UInt16(bitPattern: ticks)
        let b = Data([0x80 | n, UInt8(u >> 8), UInt8(truncatingIfNeeded: u), flags] + body)
        guard let padding else { return element(0xa3, b) }
        return element(0xa0, element(0xa1, b) + integer(0x75a2, padding))
    }

    static func movie(_ tracks: Data, _ frames: Data?, scale: Int64 = 1_000_000) -> Data {
        let header = element(0x1a45dfa3, element(0x4282, Data("matroska".utf8)))
        let info = element(0x1549a966, integer(0x2ad7b1, scale))
        let cluster = frames.map { element(0x1f43b675, integer(0xe7, 0) + $0) } ?? Data()
        return header + element(0x18538067, info + element(0x1654ae6b, tracks) + cluster)
    }
}

@Test func matroskaPreflightDoesNotIndexPayload() throws {
    let entries = MKV.video + MKV.audio + MKV.track(3, 17, "S_HDMV/PGS")
    for payload in [nil, Data([0xff, 0x00])] {
        try withMovie(MKV.movie(entries, payload)) { file in
            let inspection = try MatroskaMovie.inspect(file: file)
            #expect(inspection.kept.map(\.id) == [1, 2])
            #expect(inspection.proposedSkips == [3])
            #expect(throws: MatroskaIssue.self) { try inspection.validate() }
            try inspection.validate(skippingTracks: [3])
            #expect(throws: MatroskaIssue.self) { try MatroskaMovie(file: file, skippingTracks: [3]) }
        }
    }
    let bad = MKV.track(4, 2, "A_AAC", Data([0xff]))
    try withMovie(MKV.movie(MKV.video + bad, nil)) { file in
        let inspection = try MatroskaMovie.inspect(file: file)
        #expect(inspection.incompatible.first?.issue == .audio)
        do {
            try inspection.validate(skippingTracks: [4])
            Issue.record("Must keep compatible audio")
        } catch let issue as MatroskaIssue {
            let detail = issue.localizedDescription
            #expect(detail.contains(file.lastPathComponent) && detail.contains("第 4 轨"))
            #expect(detail.contains("A_AAC") && detail.contains("音频"))
        }
    }
}

@Test func matroskaOnlyConfirmedIncompatibleSideTracksCanBeSkipped() throws {
    let compression = MKV.element(0x6d80, MKV.element(0x6240, MKV.element(0x5034, MKV.integer(0x4254, 0))))
    let disabled = MKV.integer(0xb9, 0)
    let base = MKV.video + MKV.audio
    let hidden = MKV.track(6, 2, "A_VORBIS", extra: compression + disabled)
    let text = MKV.track(5, 17, "S_TEXT/ASS", extra: compression)
    let picture = MKV.track(4, 17, "S_VOBSUB")
    let frames = (1...6).reduce(into: Data()) { $0 += MKV.block(UInt8($1)) }
    for codec in ["A_DTS", "A_TRUEHD", "A_VORBIS", "A_OPUS"] {
        let tracks = base + MKV.track(3, 2, codec) + picture + text + hidden
        try withMovie(MKV.movie(tracks, frames)) { file in
            let report = try MatroskaMovie.inspect(file: file)
            #expect(report.tracks.count == 6 && report.kept.count == 2)
            #expect(report.incompatible.map(\.issue) == [.audio, .subtitle, .encoded])
            #expect(report.proposedSkips == [3, 4, 5])
            #expect(throws: MatroskaIssue.audio) { try MatroskaMovie(file: file) }
            for forbidden: Set<Int> in [[1, 3, 4, 5], [2, 3, 4, 5], [3], [3, 4, 5, 6], [3, 4, 5, 99]] {
                #expect(throws: MatroskaIssue.self) { try MatroskaMovie(file: file, skippingTracks: forbidden) }
            }
            let movie = try MatroskaMovie(file: file, skippingTracks: report.proposedSkips, expected: report)
            #expect(movie.video.number == 1 && movie.audio.map(\.number) == [2])
            #expect(movie.audio.first?.packets.count == 1 && movie.subtitles.isEmpty)
            let changed = base + MKV.track(3, 2, "A_XXX") + picture + text + hidden
            try MKV.movie(changed, frames).write(to: file)
            #expect(throws: MatroskaIssue.selectionChanged) {
                try MatroskaMovie(file: file, skippingTracks: report.proposedSkips, expected: report)
            }
        }
    }
}

@Test func matroskaDisabledVsUnsupportedAndUnknownIDs() throws {
    let off = MKV.track(3, 2, "A_DTS", extra: MKV.integer(0xb9, 0))
    let entries = MKV.video + MKV.audio + off
    let cluster = MKV.block(1) + MKV.block(2)
    try withMovie(MKV.movie(entries, cluster + MKV.block(3))) { file in
        let report = try MatroskaMovie.inspect(file: file)
        #expect(report.incompatible.isEmpty && !report.tracks[2].enabled)
        #expect(try MatroskaMovie(file: file).audio.count == 1)
    }
    for input in [MKV.movie(entries + off, cluster), MKV.movie(entries, cluster + MKV.block(4))] {
        try withMovie(input) { file -> Void in
            #expect(throws: MatroskaIssue.invalidFile) { try MatroskaMovie(file: file) }
        }
    }
    for tracks in [MKV.video + MKV.track(2, 2, "A_DTS"), MKV.video + MKV.track(2, 17, "S_HDMV/PGS"),
                   MKV.track(1, 1, "V_VP9") + MKV.audio, MKV.video + MKV.track(2, 1, "V_MPEG4/ISO/AVC", MKV.avc)] {
        try withMovie(MKV.movie(tracks, cluster)) { file in
            let report = try MatroskaMovie.inspect(file: file)
            #expect(throws: MatroskaIssue.self) { try report.validate(skippingTracks: report.proposedSkips) }
        }
    }
}

@Test func matroskaOpusPreSkipLacingAndEndTrim() throws {
    let head = try MatroskaOpus(configuration: MKV.opus, delay: 6_500_000)
    #expect(head.channels == 2 && head.preSkip == 312)
    #expect(throws: MatroskaIssue.timing) { try MatroskaOpus(configuration: MKV.opus, delay: 0) }
    #expect(throws: MatroskaIssue.audio) { try MatroskaOpus(configuration: MKV.opus.dropLast(), delay: 6_500_000) }
    #expect(try MatroskaOpus.validate(Data([0xf8, 0xff, 0xfe])) == 960)
    #expect(try MatroskaOpus.validate(Data([0x80, 1])) == 120)
    #expect(try MatroskaOpus.validate(Data([0x19, 0, 0])) == 5760)
    #expect(try MatroskaOpus.validate(Data([0x83, 0x83, 1, 1, 0, 0, 0])) == 360)
    for bad: [UInt8] in [[], [0x83], [0x83, 0], [0x1b, 3], [0x83, 0x41, 255], [0x82, 252], [0x81, 0]] {
        #expect(throws: MatroskaIssue.audio) { try MatroskaOpus.validate(Data(bad)) }
    }
    let audio = MKV.track(2, 2, "A_OPUS", MKV.opus, extra: MKV.integer(0x56aa, 6_500_000))
    let frames = MKV.block(1, ticks: -2) + MKV.block(2, [1, 0xf8, 0, 0x80, 0], flags: 0x84, padding: -500_000)
    let last = MKV.block(2, [0xf8, 1], ticks: 45, padding: 5_000_000)
    try withMovie(MKV.movie(MKV.video + audio, frames + last, scale: 500_000)) { file in
        let movie = try MatroskaMovie(file: file)
        let track = try #require(movie.audio.first)
        #expect(movie.origin == -1_000_000 && track.codec == .opus && track.codecDelay == 6_500_000)
        #expect(track.packets.map(\.time) == [0, 20_000_000, 22_500_000])
        #expect(track.trimStart == 500_000 && track.trimEnd == 5_000_000)
    }
    try withMovie(MKV.movie(MKV.video + audio, frames + last + MKV.block(2))) { file -> Void in
        #expect(throws: MatroskaIssue.timing) { try MatroskaMovie(file: file) }
    }
}

@Test func matroskaDolbyFrameHeaders() throws {
    let ac3 = Data([0x0b, 0x77, 0, 0, 0, 0x40, 0x40])
    let eac3 = Data([0x0b, 0x77, 0, 0x7f, 0x3f, 0x80, 0])
    let a = try MatroskaDolby(codec: .ac3, prefix: ac3, packetSize: 128)
    let e = try MatroskaDolby(codec: .eac3, prefix: eac3, packetSize: 256)
    #expect(a.channels == 2 && a.samples == 1536 && a.frequency == 48_000)
    #expect(e.channels == 6 && e.lfe && e.samples == 1536)
    #expect(a.cookie == Data([0, 0, 0, 11, 100, 97, 99, 51, 0x10, 0x10, 0]))
    #expect(e.cookie == Data([0, 0, 0, 13, 100, 101, 99, 51, 2, 0, 0x20, 15, 0]))
    // 48 kHz, 384 kbps, 5.1. Compare with the independently muxed MP4 cookies.
    let surround = Data([0x0b, 0x77, 0, 0, 28, 0x40, 0xe1])
    let plus = Data([0x0b, 0x77, 2, 0xff, 0x3f, 0x80, 0])
    let dd = try MatroskaDolby(codec: .ac3, prefix: surround, packetSize: 1536)
    let ddp = try MatroskaDolby(codec: .eac3, prefix: plus, packetSize: 1536)
    #expect(dd.cookie.suffix(3) == Data([0x10, 0x3d, 0xc0]))
    #expect(ddp.cookie.suffix(5) == Data([12, 0, 0x20, 15, 0]))
    var variable = eac3
    variable[4] = 0x14
    #expect(try MatroskaDolby(codec: .eac3, prefix: variable, packetSize: 256).samples == 512)
    var odd = ac3
    odd[4] = 0x41
    #expect(try MatroskaDolby(codec: .ac3, prefix: odd, packetSize: 140).frequency == 44_100)
    for bad in [Data(), ac3, eac3.dropLast(), Data([0xb, 0x77, 0x40, 0x7f, 0x34, 0x80, 0])] {
        #expect(throws: MatroskaIssue.audio) { try MatroskaDolby(codec: .eac3, prefix: bad, packetSize: 256) }
    }
    #expect(throws: MatroskaIssue.audio) { try MatroskaDolby(codec: .ac3, prefix: ac3, packetSize: 129) }
    let tracks = MKV.video + MKV.track(2, 2, "A_AC3") + MKV.track(3, 2, "A_EAC3")
    try withMovie(MKV.movie(tracks, MKV.block(1) + MKV.block(2) + MKV.block(3))) { file in
        let inspection = try MatroskaMovie.inspect(file: file)
        let movie = try MatroskaMovie(file: file)
        #expect(inspection.kept.count == 3)
        #expect(movie.audio.map(\.codec) == [.ac3, .eac3])
    }
}

@Test func matroskaAV1AndOpenGOP() throws {
    let config = Data([0x81, 0x05, 0x4c, 0])
    let av1 = try MatroskaAV1(configuration: config, width: 1280, height: 720)
    #expect(av1.bits == 10)
    let packet = Data([0x12, 0, 0x0a, 1, 0x08, 0x30, 0x11, 0x22])
    #expect(try av1.sample(packet, first: true) == Data([0x0a, 1, 0x08, 0x32, 2, 0x11, 0x22]))
    for bad: [UInt8] in [[0x32, 1, 0], [0x0a, 127, 3], [0x32, 0x80], [0x8a, 0], [0x0a, 0]] {
        #expect(throws: MatroskaIssue.video) { try av1.sample(Data(bad), first: true) }
    }
    for bad: [UInt8] in [[0x80], [0, 5, 0x0c, 0], [0x81, 5, 0x6c, 0], [0x81, 5, 0x0c, 1]] {
        #expect(throws: MatroskaIssue.video) { try MatroskaAV1(configuration: Data(bad), width: 1, height: 1) }
    }
    let dimensions = MKV.element(0xe0, MKV.integer(0xb0, 1280) + MKV.integer(0xba, 720))
    let video = MKV.track(1, 1, "V_AV1", config, extra: dimensions)
    try withMovie(MKV.movie(video, MKV.block(1, Array(packet), ticks: -2))) { file in
        let movie = try MatroskaMovie(file: file)
        #expect(movie.video.codec == .av1 && movie.origin == -2_000_000)
    }
    for head in [MKV.block(1, flags: 0), MKV.block(1) + MKV.block(1, ticks: -1)] {
        try withMovie(MKV.movie(MKV.video, head)) { file -> Void in
            #expect(throws: MatroskaIssue.openGOP) { try MatroskaMovie(file: file) }
        }
    }
}

@Test func matroskaOpusDecoderLookAheadIsNotChargedTwice() throws {
    let h = try MatroskaOpus(configuration: MKV.opus, delay: 6_500_000)
    for decoded in [840, 960] {
        var trim = try MatroskaOpus.Trim(header: h, start: 0, end: 13_500_000)
        let firstWindow = try trim.take(samples: 960, decoded: decoded, last: false)
        let first = try #require(firstWindow)
        #expect(first.range.count == 648 && first.offset == 0)
        let lastWindow = try trim.take(samples: 960, decoded: 960, last: true)
        let last = try #require(lastWindow)
        #expect(last.range == 0..<312 && last.offset == -312)
        #expect(first.range.count + last.range.count == 960)
    }
    var missing = try MatroskaOpus.Trim(header: h, start: 0, end: 0)
    #expect(throws: MatroskaIssue.timing) { try missing.take(samples: 960, decoded: 500, last: false) }
    var short = try MatroskaOpus.Trim(header: h, start: 0, end: 0)
    let initial = try short.take(samples: 120, decoded: 0, last: false)
    #expect(initial == nil)
    let nextWindow = try short.take(samples: 960, decoded: 960, last: true)
    let next = try #require(nextWindow)
    #expect(next.range.lowerBound == 192 && next.offset == -120)
}
