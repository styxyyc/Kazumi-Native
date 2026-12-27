import Foundation

/// RFC 9559. The index only describes packet locations in a coordinated private
/// copy. There is no decoder, remote I/O or access to linked segments here.
public struct MatroskaMovie: Sendable {
    public enum Codec: Sendable { case avc, hevc, aac, flac, utf8, ass, webvtt }
    public struct Packet: Sendable {
        public let offset: Int
        public let size: Int
        public let time: Int64
        public let duration: Int64
        public let sync: Bool
    }
    public struct Track: Sendable {
        public let codec: Codec
        public let language: String?
        public let name: String?
        public let isDefault: Bool
        public let configuration: Data
        public let packets: [Packet]
    }
    public let video: Track
    public let audio: [Track]
    public let subtitles: [Track]
    public let origin: Int64

    public init(file: URL) throws {
        let scan = try Indexer(file: file)
        try scan.parse()
        let tracks = try scan.order.map { try $0.complete() }
        let pictures = tracks.filter { $0.codec == .avc || $0.codec == .hevc }
        let sounds = tracks.filter { $0.codec == .aac || $0.codec == .flac }
        let captions = tracks.filter { $0.codec == .utf8 || $0.codec == .ass || $0.codec == .webvtt }
        guard pictures.count == 1, let video = pictures.first, video.packets.first?.sync == true else {
            throw MatroskaIssue.video
        }
        guard sounds.count <= 6, captions.count <= 12 else { throw MatroskaIssue.resourceLimit }
        self.video = video
        audio = sounds
        subtitles = captions
        origin = ([video] + sounds).compactMap { $0.packets.first?.time }.min() ?? 0
    }

    private final class Stream {
        let codec: Codec
        var language: String?
        var name: String?
        var isDefault = true
        var configuration = Data()
        var duration: Int64 = 0
        var packets: [Packet] = []

        init(codec: Codec) { self.codec = codec }
        func complete() throws -> Track {
            guard !packets.isEmpty else { throw MatroskaIssue.invalidFile }
            return Track(
                codec: codec, language: language, name: name, isDefault: isDefault, configuration: configuration,
                packets: packets)
        }
    }

    private final class Indexer {
        typealias Element = MatroskaReader.Element
        let reader: MatroskaReader
        var order: [Stream] = []
        var tracks: [Int: Stream] = [:]
        var ids = Set<Int>()
        var scale = 1_000_000
        var total = 0
        var metadata = 0

        init(file: URL) throws { reader = try MatroskaReader(url: file) }

        func parse() throws {
            try Task.checkCancellation()
            var valid = false
            var segment: Range<Int>?
            try reader.elements(in: 0..<reader.size) { element in
                switch element.id {
                case 0x1A45DFA3:
                    guard !valid, element.size < 16_384 else { throw MatroskaIssue.invalidFile }
                    try reader.elements(in: element.payload) { part in
                        if part.id == 0x4282 { valid = try reader.text(part) == "matroska" }
                    }
                case 0x18538067:
                    guard valid, segment == nil else { throw MatroskaIssue.unsupportedLayout }
                    segment = element.payload
                default: break
                }
            }
            guard valid, let segment else { throw MatroskaIssue.invalidFile }
            var clusters: [Range<Int>] = []
            try reader.elements(in: segment) { element in
                switch element.id {
                case 0x1549A966:
                    try reader.elements(in: element.payload) { field in
                        if field.id == 0x2AD7B1 {
                            scale = try reader.integer(field)
                            guard (1...1_000_000_000).contains(scale) else { throw MatroskaIssue.timing }
                        }
                    }
                case 0x1654AE6B:
                    try reader.elements(in: element.payload) { track in
                        if track.id == 0xAE { try add(track) }
                    }
                case 0x1F43B675:
                    guard clusters.count < 150_000 else { throw MatroskaIssue.resourceLimit }
                    clusters.append(element.payload)
                default: break
                }
            }
            guard !order.isEmpty, !clusters.isEmpty else { throw MatroskaIssue.invalidFile }
            for cluster in clusters { try readCluster(cluster) }
        }

        func add(_ track: Element) throws {
            guard ids.count < 24 else { throw MatroskaIssue.resourceLimit }
            var number = 0, kind = 0, codecName = ""
            var enabled = true, primary = true
            var name: String?, language: String?, tag: String?
            var configuration = Data()
            var duration: Int64 = 0
            try reader.elements(in: track.payload) { field in
                switch field.id {
                case 0xD7: number = try reader.integer(field)
                case 0x83: kind = try reader.integer(field)
                case 0xB9: enabled = try reader.integer(field) != 0
                case 0x88: primary = try reader.integer(field) != 0
                case 0x86: codecName = try reader.text(field)
                case 0x536E: name = try reader.text(field).nonEmpty
                case 0x22B59C: language = try reader.text(field).nonEmpty
                case 0x22B59D: tag = try reader.text(field).nonEmpty
                case 0x63A2:
                    metadata += field.size
                    guard metadata <= 4 << 20 else { throw MatroskaIssue.resourceLimit }
                    configuration = try reader.read(field.payload.lowerBound, count: field.size, limit: 1 << 20)
                case 0x23E383:
                    duration = Int64(try reader.integer(field))
                    guard duration <= 60_000_000_000 else { throw MatroskaIssue.timing }
                case 0x6D80: throw MatroskaIssue.encoded
                case 0x23314F, 0x537F, 0x6FAB: throw MatroskaIssue.unsupportedLayout
                case 0x56AA:
                    if try reader.integer(field) != 0 { throw MatroskaIssue.timing }
                default: break
                }
            }
            guard number > 0, ids.insert(number).inserted else { throw MatroskaIssue.invalidFile }
            guard enabled else { return }
            let codec: Codec
            switch (kind, codecName) {
            case (1, "V_MPEG4/ISO/AVC"): codec = .avc
            case (1, "V_MPEGH/ISO/HEVC"): codec = .hevc
            case (2, "A_AAC"): codec = .aac
            case (2, "A_FLAC"): codec = .flac
            case (17, "S_TEXT/UTF8"): codec = .utf8
            case (17, "S_TEXT/ASS"), (17, "S_TEXT/SSA"): codec = .ass
            case (17, "S_TEXT/WEBVTT"): codec = .webvtt
            case (1, _): throw MatroskaIssue.video
            case (2, _): throw MatroskaIssue.audio
            case (17, _): throw MatroskaIssue.subtitle
            default: throw MatroskaIssue.unsupportedLayout
            }
            let stream = Stream(codec: codec)
            stream.name = name
            stream.language = tag ?? language
            stream.configuration = configuration
            stream.duration = duration
            if codec == .flac {
                let audio = try MatroskaFLAC(configuration: configuration)
                stream.duration = Int64(audio.blockSize) * 1_000_000_000 / Int64(audio.frequency)
            }
            stream.isDefault = primary
            tracks[number] = stream
            order.append(stream)
        }

        func nanoseconds(_ ticks: Int) throws -> Int64 {
            let (result, overflow) = Int64(ticks).multipliedReportingOverflow(by: Int64(scale))
            guard !overflow, (-60_000_000_000...604_800_000_000_000).contains(result) else {
                throw MatroskaIssue.timing
            }
            return result
        }

        func readCluster(_ payload: Range<Int>) throws {
            var start: Int?
            try reader.elements(in: payload) { item in
                switch item.id {
                case 0xE7:
                    guard start == nil else { throw MatroskaIssue.invalidFile }
                    start = try reader.integer(item)
                    guard let start, start <= 604_800_000_000_000 else { throw MatroskaIssue.timing }
                case 0xA3:
                    try block(item, base: start, duration: 0, sync: nil)
                case 0xA0:
                    var frame: Element?, duration: Int64 = 0, sync = true
                    try reader.elements(in: item.payload) { child in
                        switch child.id {
                        case 0xA1:
                            guard frame == nil else { throw MatroskaIssue.invalidFile }
                            frame = child
                        case 0x9B: duration = try nanoseconds(reader.integer(child))
                        case 0xFB: sync = false
                        case 0xA4, 0x75A2: throw MatroskaIssue.unsupportedLayout
                        default: break
                        }
                    }
                    guard let frame else { throw MatroskaIssue.invalidFile }
                    try block(frame, base: start, duration: duration, sync: sync)
                case 0xAF: throw MatroskaIssue.encoded
                default: break
                }
            }
        }

        func block(_ element: Element, base: Int?, duration: Int64, sync: Bool?) throws {
            guard let base else { throw MatroskaIssue.timing }
            var position = element.payload.lowerBound
            let end = element.payload.upperBound
            let id = try reader.variable(at: &position, until: end).value
            guard ids.contains(id) else { throw MatroskaIssue.invalidFile }
            guard let stream = tracks[id] else { return }
            let high = try reader.byte(at: &position, until: end)
            let low = try reader.byte(at: &position, until: end)
            let relative = Int16(bitPattern: UInt16(high) << 8 | UInt16(low))
            let flags = try reader.byte(at: &position, until: end)
            let time = try nanoseconds(base + Int(relative))
            guard flags & 0x08 == 0 else { throw MatroskaIssue.unsupportedLayout }
            let mode = Int(flags >> 1 & 3)
            let sizes = try reader.frameSizes(at: &position, until: end, mode: mode)
            total += sizes.count
            guard total <= 2_000_000 else { throw MatroskaIssue.resourceLimit }
            var step = duration > 0 ? duration / Int64(sizes.count) : stream.duration
            if sizes.count > 1 {
                guard stream.codec == .aac || stream.codec == .flac else { throw MatroskaIssue.unsupportedLayout }
                if stream.codec == .flac {
                    step = stream.duration
                } else if step == 0 {
                    let aac = try MatroskaAAC(configuration: stream.configuration)
                    step = 1_024_000_000_000 / Int64(aac.frequency)
                }
            }
            for (index, size) in sizes.enumerated() {
                let frame = Packet(
                    offset: position, size: size, time: time + Int64(index) * step, duration: step,
                    sync: sync ?? (flags & 0x80 != 0))
                stream.packets.append(frame)
                position += size
            }
        }
    }
}
