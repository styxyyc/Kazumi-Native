import Foundation

/// Native FLAC framing in Matroska (RFC 9639 §§ 8, 9, 10.2). The video
/// player accepts fixed blocks with a potentially shorter final packet.
/// All sample data remains compressed, including its frame checksums.
public struct MatroskaFLAC: Sendable {
    public let frequency: Int
    public let channels: Int
    public let bits: Int
    public let blockSize: Int
    public let sampleCount: Int64
    public let cookie: Data

    public init(configuration: Data) throws {
        guard (42...(1 << 20)).contains(configuration.count) else { throw MatroskaIssue.audio }
        let bytes = Array(configuration)
        guard bytes.prefix(4).elementsEqual("fLaC".utf8), bytes[4] & 0x7f == 0,
            bytes[5] == 0, bytes[6] == 0, bytes[7] == 34
        else { throw MatroskaIssue.audio }
        // Inspect all metadata boundaries but do not pass attached pictures,
        // comments or seek tables to the MP4 writer.
        var offset = 4
        var blocks = 0
        while true {
            guard offset <= bytes.count - 4, blocks < 256 else { throw MatroskaIssue.audio }
            let flag = bytes[offset]
            let kind = flag & 0x7f
            guard kind != 127, kind != 0 || blocks == 0 else { throw MatroskaIssue.audio }
            let length = Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            offset += 4 + length
            blocks += 1
            if flag & 0x80 != 0 { break }
        }
        guard offset == bytes.count else { throw MatroskaIssue.audio }
        let minimum = Int(bytes[8]) << 8 | Int(bytes[9])
        let maximum = Int(bytes[10]) << 8 | Int(bytes[11])
        let rate = Int(bytes[18]) << 12 | Int(bytes[19]) << 4 | Int(bytes[20]) >> 4
        let precision = 1 + (Int(bytes[20] & 1) << 4 | Int(bytes[21]) >> 4)
        let layout = 1 + Int(bytes[20] >> 1 & 7)
        guard minimum == maximum, minimum >= 16, (8_000...192_000).contains(rate),
            layout <= 2, [16, 24].contains(precision)
        else { throw MatroskaIssue.audio }
        frequency = rate
        bits = precision
        channels = layout
        blockSize = maximum
        sampleCount = bytes[22...25].reduce(Int64(bytes[21] & 15)) { $0 << 8 | Int64($1) }
        // FLACSpecificBox, version zero. STREAMINFO is the last metadata block.
        var descriptor = Data([0, 0, 0, 50, 0x64, 0x66, 0x4c, 0x61, 0, 0, 0, 0, 0x80, 0, 0, 34])
        descriptor.append(contentsOf: bytes[8..<42])
        cookie = descriptor
    }

    public func samples(in frame: Data, index: Int, last: Bool) throws -> Int {
        guard index >= 0, index <= 2_000_000, frame.count >= 9 else { throw MatroskaIssue.audio }
        let header = Array(frame.prefix(20))
        guard header[0] == 0xff, header[1] == 0xf8, header[3] & 1 == 0 else { throw MatroskaIssue.audio }
        let layout = Int(header[3] >> 4)
        let depthCode = Int(header[3] >> 1 & 7)
        guard layout <= 10, (layout < 8 ? layout + 1 : 2) == channels,
            depthCode == 0 || (depthCode == 4 && bits == 16) || (depthCode == 6 && bits == 24)
        else {
            throw MatroskaIssue.audio
        }

        var position = 4
        func byte() throws -> Int {
            guard position < header.count else { throw MatroskaIssue.audio }
            defer { position += 1 }
            return Int(header[position])
        }
        func word() throws -> Int { try byte() << 8 | byte() }

        // The frame number is coded using one to six UTF-8-like bytes.
        let first = UInt8(try byte())
        let prefix = (~first).leadingZeroBitCount
        guard prefix == 0 || (2...6).contains(prefix) else { throw MatroskaIssue.audio }
        var number = Int(first) & (0x7f >> prefix)
        if prefix > 0 {
            for _ in 1..<prefix {
                let next = try byte()
                guard next & 0xc0 == 0x80 else { throw MatroskaIssue.audio }
                number = (number << 6) | (next & 0x3f)
            }
            let minimum = [0, 0, 128, 2048, 65536, 2097152, 67108864][prefix]
            guard number >= minimum else { throw MatroskaIssue.audio }
        }
        guard number == index else { throw MatroskaIssue.timing }

        let block = Int(header[2] >> 4)
        let count: Int
        switch block {
        case 1: count = 192
        case 2...5: count = 144 << block
        case 6: count = try byte() + 1
        case 7: count = try word() + 1
        case 8...15: count = 1 << block
        default: throw MatroskaIssue.audio
        }
        guard count == blockSize || (last && count < blockSize) else { throw MatroskaIssue.timing }
        let code = Int(header[2] & 15)
        let rate: Int
        switch code {
        case 0: rate = frequency
        case 1...11: rate = [0, 88200, 176400, 192000, 8000, 16000, 22050, 24000, 32000, 44100, 48000, 96000][code]
        case 12: rate = try byte() * 1000
        case 13: rate = try word()
        case 14: rate = try word() * 10
        default: throw MatroskaIssue.audio
        }
        // At minimum allow for the header CRC, a subframe per channel and the footer.
        guard rate == frequency, position + 3 + 2 * channels <= frame.count else { throw MatroskaIssue.audio }
        var crc: UInt8 = 0
        for value in header.prefix(position) {
            crc ^= value
            for _ in 0..<8 { crc = (crc << 1) ^ (crc & 0x80 == 0 ? 0 : 7) }
        }
        guard try byte() == Int(crc) else { throw MatroskaIssue.audio }
        let end = Int64(index) * Int64(blockSize) + Int64(count)
        if sampleCount > 0, last ? end != sampleCount : end >= sampleCount { throw MatroskaIssue.timing }
        return count
    }
}
