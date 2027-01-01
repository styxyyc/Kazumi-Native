import Foundation

/// RFC 7845 §5.1, Matroska A_OPUS and RFC 6716 §3. All timestamps use the
/// 48 kHz decoder clock, regardless of the original encoder input rate.
public struct MatroskaOpus: Sendable {
    public let channels: Int
    public let preSkip: Int
    public let gain: Int16

    public init(configuration: Data, delay: Int64) throws {
        guard configuration.count == 19, configuration.starts(with: "OpusHead".utf8) else {
            throw MatroskaIssue.audio
        }
        let b = Array(configuration)
        guard b[8] == 1, (1...2).contains(b[9]), b[18] == 0 else { throw MatroskaIssue.audio }
        channels = Int(b[9])
        preSkip = Int(b[10]) | (Int(b[11]) << 8)
        gain = Int16(bitPattern: UInt16(b[16]) | (UInt16(b[17]) << 8))
        let ns = Int64(preSkip) * 1_000_000_000 / 48_000
        guard delay >= 0, abs(delay - ns) <= 1 else { throw MatroskaIssue.timing }
    }

    /// Inspect only the TOC at indexing time. Full sizes are checked before decoding.
    public static func samples(prefix: Data) throws -> Int {
        guard let toc = prefix.first else { throw MatroskaIssue.audio }
        let mode = Int(toc >> 3)
        let length =
            mode >= 16 ? (120 << (mode & 3)) :
            mode >= 12 ? (480 << (mode & 1)) :
            [480, 960, 1920, 2880][mode & 3]
        let count: Int
        switch toc & 3 {
        case 0: count = 1
        case 1, 2: count = 2
        default:
            guard let control = prefix.dropFirst().first else { throw MatroskaIssue.audio }
            count = Int(control & 63)
        }
        guard count > 0, length * count <= 5760 else { throw MatroskaIssue.audio }
        return length * count
    }

    public static func validate(_ packet: Data) throws -> Int {
        let samples = try samples(prefix: packet)
        guard packet.count <= 65_536 else { throw MatroskaIssue.audio }
        let data = Array(packet)
        var pos = 1
        var limit = data.count
        func byte() throws -> Int {
            guard pos < limit else { throw MatroskaIssue.audio }
            defer { pos += 1 }
            return Int(data[pos])
        }
        var count = 1, variable = false
        switch data[0] & 3 {
        case 1: count = 2
        case 2: count = 2; variable = true
        case 3:
            let flags = try byte()
            count = flags & 63
            variable = flags & 128 != 0
            if flags & 64 != 0 {
                while true {
                    let n = try byte()
                    limit -= n == 255 ? 254 : n
                    guard limit >= pos else { throw MatroskaIssue.audio }
                    if n != 255 { break }
                }
            }
        default: break
        }
        if variable {
            for _ in 1..<count {
                let n = try byte()
                let size = n < 252 ? n : n + 4 * (try byte())
                limit -= size
                guard pos <= limit else { throw MatroskaIssue.audio }
            }
            count = 1
        }
        guard (limit - pos) % count == 0, (limit - pos) / count <= 1275 else { throw MatroskaIssue.audio }
        return samples
    }
}

/// ETSI TS 102 366. Accept exactly one complete independent sync frame per packet.
/// An additional dependent substream must never be presented as a new time step.
public struct MatroskaDolby: Sendable, Equatable {
    public let frequency: Int
    public let channels: Int
    public let samples: Int
    public let size: Int
    public let mode: Int
    public let lfe: Bool
    public let enhanced: Bool
    /// Core Media expects the complete ISO sample entry box, including size and type.
    public let cookie: Data

    public init(codec: MatroskaMovie.Codec, prefix: Data, packetSize: Int) throws {
        let b = Array(prefix.prefix(8))
        guard b.count >= 7, b[0] == 0x0b, b[1] == 0x77, packetSize >= 7 else { throw MatroskaIssue.audio }
        let rates = [48_000, 44_100, 32_000]
        let id = Int(b[5] >> 3)
        let acmod: Int
        switch codec {
        case .ac3:
            let code = Int(b[4] & 63)
            let rate = Int(b[4] >> 6)
            guard rates.indices.contains(rate), code < 38, id <= 8 else { throw MatroskaIssue.audio }
            let kbps = [32,40,48,56,64,80,96,112,128,160,192,224,256,320,384,448,512,576,640][code / 2]
            frequency = rates[rate]
            let words = 96_000 * kbps / frequency + (rate == 1 ? code % 2 : 0)
            size = words * 2
            samples = 1536
            acmod = Int(b[6] >> 5)
            var bit = 4
            if acmod & 1 == 1 && acmod != 1 { bit -= 2 }
            if acmod & 4 != 0 { bit -= 2 }
            if acmod == 2 { bit -= 2 }
            lfe = b[6] & (1 << bit) != 0
            enhanced = false
        case .eac3:
            guard b[2] >> 3 == 0, (11...16).contains(id) else { throw MatroskaIssue.audio }
            size = 2 * ((Int(b[2] & 7) << 8 | Int(b[3])) + 1)
            let rate = Int(b[4] >> 6)
            let blocks = Int(b[4] >> 4 & 3)
            if rate == 3 {
                guard rates.indices.contains(blocks) else { throw MatroskaIssue.audio }
                frequency = rates[blocks] / 2
                samples = 1536
            } else {
                frequency = rates[rate]
                samples = [1, 2, 3, 6][blocks] * 256
            }
            acmod = Int(b[4] >> 1 & 7)
            lfe = b[4] & 1 != 0
            enhanced = true
        default: throw MatroskaIssue.audio
        }
        guard size == packetSize else { throw MatroskaIssue.audio }
        let layout = acmod << 1 | (lfe ? 1 : 0)
        if enhanced {
            // ETSI TS 102 366 F.6. One independent substream, no dependents.
            let kbps = (size * 8 * frequency + samples * 1000 - 1) / (samples * 1000)
            guard kbps < 8192 else { throw MatroskaIssue.audio }
            cookie = Data([0, 0, 0, 13] + Array("dec3".utf8) + [
                UInt8(kbps >> 5), UInt8((kbps & 31) << 3),
                (b[4] & 0xc0) | UInt8(id << 1), UInt8(layout), 0
            ])
        } else {
            // dac3 packs fscod, bsid, bsmod, acmod, lfeon and bit_rate_code.
            let rateCode = (b[4] & 63) >> 1
            let first = (b[4] & 0xc0) | (b[5] >> 2)
            let second = (b[5] & 3) << 6 | UInt8(layout << 2) | (rateCode >> 3)
            cookie = Data([0, 0, 0, 11] + Array("dac3".utf8) + [first, second, (rateCode & 7) << 5])
        }
        mode = acmod
        channels = [2, 1, 2, 3, 3, 4, 4, 5][acmod] + (lfe ? 1 : 0)
    }
}

extension MatroskaOpus {
    /// Some system decoders already remove look-ahead on the first packet
    /// (120 samples at 48 kHz on macOS 27). Only charge that time once.
    public struct Trim: Sendable {
        private let preSkip: Int
        private var leading: Int
        private let trailing: Int
        private var first = true

        public init(header: MatroskaOpus, start: Int64, end: Int64) throws {
            guard (0...1_000_000_000).contains(start), (0...1_000_000_000).contains(end) else {
                throw MatroskaIssue.timing
            }
            preSkip = header.preSkip
            leading = preSkip + Int((start * 48_000 + 500_000_000) / 1_000_000_000)
            trailing = Int((end * 48_000 + 500_000_000) / 1_000_000_000)
        }

        public mutating func take(
            samples: Int, decoded: Int, last: Bool
        ) throws -> (range: Range<Int>, offset: Int)? {
            guard (1...5760).contains(samples), (0...samples).contains(decoded) else { throw MatroskaIssue.audio }
            let implicit = samples - decoded
            guard implicit == 0 || (first && implicit <= preSkip) else { throw MatroskaIssue.timing }
            first = false
            let drop = min(samples, leading)
            leading -= drop
            let start = drop - implicit
            let end = decoded - (last ? trailing : 0)
            if start == end && !last { return nil }
            guard start >= 0, start < end else { throw MatroskaIssue.timing }
            return (start..<end, drop - preSkip)
        }
    }
}
