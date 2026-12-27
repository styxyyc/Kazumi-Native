import Foundation

/// The Apple writer expects a complete elementary stream descriptor rather
/// than the AudioSpecificConfig carried in Matroska's AAC CodecPrivate.
public struct MatroskaAAC: Sendable {
    public let frequency: Int
    public let channels: Int
    public let cookie: Data

    public init(configuration data: Data) throws {
        guard (2...64).contains(data.count) else { throw MatroskaIssue.audio }
        let first = Int(data[data.startIndex])
        let second = Int(data[data.startIndex + 1])
        let frequencyIndex = (first & 7) << 1 | (second >> 7)
        let rates = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
        let channel = (second >> 3) & 15
        // AAC-LC, one 1024 sample frame, no program configuration element.
        guard first >> 3 == 2, rates.indices.contains(frequencyIndex), (1...6).contains(channel), second & 7 == 0
        else {
            throw MatroskaIssue.audio
        }
        if data.count > 2 {
            let tail = Array(data.dropFirst(2))
            // A trailing SBR sync extension is only safe with SBR disabled.
            guard
                tail.allSatisfy({ $0 == 0 })
                    || (tail.count >= 3 && tail[0] == 0x56 && tail[1] == 0xe5 && tail[2] == 0
                        && tail.dropFirst(3).allSatisfy({ $0 == 0 }))
            else { throw MatroskaIssue.audio }
        }
        frequency = rates[frequencyIndex]
        channels = channel
        let count = UInt8(data.count)
        var descriptor = Data([
            3, 23 + count, 0, 0, 0, 4, 15 + count, 0x40, 0x15, 0, 0x18, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, count,
        ])
        descriptor.append(data)
        descriptor.append(contentsOf: [6, 1, 2])
        cookie = descriptor
    }
}

/// ISO/IEC 14496-15 decoder configuration records with length-prefixed NAL units.
public struct MatroskaVideo: Sendable {
    public let parameterSets: [Data]
    public let headerLength: Int
    public let hevc: Bool

    public init(codec: MatroskaMovie.Codec, configuration: Data) throws {
        guard configuration.count <= 1 << 20, configuration.first == 1 else { throw MatroskaIssue.video }
        let bytes = Array(configuration)
        var index = 0
        func byte() throws -> Int {
            guard index < bytes.count else { throw MatroskaIssue.video }
            defer { index += 1 }
            return Int(bytes[index])
        }
        func word() throws -> Int { try byte() << 8 | byte() }
        func unit() throws -> Data {
            let length = try word()
            guard length > 0, index + length <= bytes.count else { throw MatroskaIssue.video }
            defer { index += length }
            return Data(bytes[index..<(index + length)])
        }
        var parameters: [Data] = []
        let size: Int
        switch codec {
        case .avc:
            hevc = false
            index = 4
            size = (try byte() & 3) + 1
            let sps = try byte() & 31
            guard sps > 0 else { throw MatroskaIssue.video }
            for _ in 0..<sps {
                let item = try unit()
                guard item[item.startIndex] & 0x1f == 7 else { throw MatroskaIssue.video }
                parameters.append(item)
            }
            let pps = try byte()
            guard (1...64).contains(pps) else { throw MatroskaIssue.video }
            for _ in 0..<pps {
                let item = try unit()
                guard item[item.startIndex] & 0x1f == 8 else { throw MatroskaIssue.video }
                parameters.append(item)
            }
        case .hevc:
            hevc = true
            index = 21
            size = (try byte() & 3) + 1
            let groups = try byte()
            var collected: [Int: [Data]] = [:]
            for _ in 0..<groups {
                let kind = try byte() & 0x3f
                let count = try word()
                guard count <= 64 else { throw MatroskaIssue.video }
                for _ in 0..<count {
                    let item = try unit()
                    guard item.count >= 2, Int(item[item.startIndex] >> 1 & 0x3f) == kind else {
                        throw MatroskaIssue.video
                    }
                    if (32...34).contains(kind) { collected[kind, default: []].append(item) }
                }
            }
            for kind in 32...34 {
                guard let entries = collected[kind], !entries.isEmpty else { throw MatroskaIssue.video }
                parameters.append(contentsOf: entries)
            }
        default: throw MatroskaIssue.video
        }
        guard [1, 2, 4].contains(size), parameters.count <= 96 else { throw MatroskaIssue.video }
        parameterSets = parameters
        headerLength = size
    }

    public func validate(_ bytes: Data) throws {
        var position = bytes.startIndex
        var count = 0
        while position < bytes.endIndex {
            guard position + headerLength <= bytes.endIndex, count < 8192 else { throw MatroskaIssue.video }
            var size = 0
            for _ in 0..<headerLength {
                size = size << 8 | Int(bytes[position])
                position += 1
            }
            guard size >= (hevc ? 2 : 1), position + size <= bytes.endIndex else { throw MatroskaIssue.video }
            position += size
            count += 1
        }
        guard count > 0 else { throw MatroskaIssue.video }
    }
}
