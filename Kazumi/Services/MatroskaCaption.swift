import AVFoundation
import KazumiCore

/// MP4 tx3g samples are contiguous. Split overlaps at cue boundaries and insert
/// an empty sample for gaps so words never remain on screen past their end.
struct MatroskaCaption {
    let start: Int64
    let length: Int64
    let data: Data

    private struct Event {
        let time: Int64
        let id: Int
        let text: String?
    }

    static func format() throws -> CMFormatDescription {
        // ISO 3GPP timed text sample entry. Use bottom-centred white text
        // with a transparent background and one explicitly declared font.
        let box: [UInt8] = [
            0, 0, 0, 64, 0x74, 0x78, 0x33, 0x67, 0, 0, 0, 0, 0, 0, 0, 1,
            0, 0, 0, 0, 1, 255, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 1, 0, 24, 255, 255, 255, 255,
            0, 0, 0, 18, 0x66, 0x74, 0x61, 0x62, 0, 1, 0, 1, 5, 65, 114, 105, 97, 108,
        ]
        var format: CMTextFormatDescription?
        let status = CMTextFormatDescriptionCreateFromBigEndianTextDescriptionData(
            allocator: nil, bigEndianTextDescriptionData: box, size: box.count, flavor: nil,
            mediaType: kCMMediaType_Subtitle, formatDescriptionOut: &format)
        guard status == noErr, let format else { throw MatroskaIssue.subtitle }
        return format
    }

    static func text(_ raw: Data, codec: MatroskaMovie.Codec) throws -> String {
        guard let line = String(data: raw, encoding: .utf8), !line.contains("\0") else {
            throw MatroskaIssue.subtitle
        }
        if codec == .ass {
            let parts = line.split(separator: ",", maxSplits: 8, omittingEmptySubsequences: false)
            guard parts.count == 9 else { throw MatroskaIssue.subtitle }
            return SubtitleTrack.scriptText(String(parts[8])) ?? ""
        }
        return line.replacingOccurrences(of: #"<[^<>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func samples(track: MatroskaMovie.Track, origin: Int64, source: FileHandle) throws -> [MatroskaCaption] {
        guard track.packets.count <= 60_000 else { throw MatroskaIssue.resourceLimit }
        var events: [Event] = []
        var read = 0
        for (id, frame) in track.packets.enumerated() {
            try Task.checkCancellation()
            read += frame.size
            guard frame.size < 65_536, read <= 6 << 20 else { throw MatroskaIssue.resourceLimit }
            guard frame.duration > 0 else { throw MatroskaIssue.timing }
            let start = max(0, frame.time - origin)
            let end = frame.time - origin + frame.duration
            guard end > start else { continue }
            try source.seek(toOffset: UInt64(frame.offset))
            guard let bytes = try source.read(upToCount: frame.size), bytes.count == frame.size else {
                throw MatroskaIssue.invalidFile
            }
            let line = try text(bytes, codec: track.codec)
            if !line.isEmpty {
                events.append(.init(time: start, id: id, text: line))
                events.append(.init(time: end, id: id, text: nil))
            }
        }
        var previous: Int64 = 0
        var active: [Int: String] = [:]
        var result: [MatroskaCaption] = []
        var written = 0
        for event in events.sorted(by: { $0.time < $1.time }) {
            try Task.checkCancellation()
            if event.time > previous {
                guard active.count <= 24 else { throw MatroskaIssue.resourceLimit }
                let text = active.sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n")
                let size = text.utf8.count
                written += size + 2
                guard size < 65_536, written <= 8 << 20 else { throw MatroskaIssue.resourceLimit }
                var packet = Data([UInt8(size >> 8), UInt8(size & 255)])
                packet.append(contentsOf: text.utf8)
                result.append(MatroskaCaption(start: previous, length: event.time - previous, data: packet))
                previous = event.time
            }
            active[event.id] = event.text
        }
        guard !result.isEmpty else { throw MatroskaIssue.subtitle }
        return result
    }
}
