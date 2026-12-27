import Foundation

/// A bounded reader for local, finite Matroska files. Metadata is indexed first.
/// Frame payloads are only fetched when the system writer accepts more data.
final class MatroskaReader {
    struct Element {
        let id: Int
        let payload: Range<Int>
        var size: Int { payload.count }
    }

    private let file: FileHandle
    let size: Int
    private var buffer = Data()
    private var base = 0
    private var elements = 0

    init(url: URL) throws {
        guard url.isFileURL else { throw MatroskaIssue.invalidFile }
        file = try FileHandle(forReadingFrom: url)
        guard let bytes = Int(exactly: try file.seekToEnd()), bytes > 8, bytes <= 128 << 30 else {
            throw MatroskaIssue.invalidFile
        }
        size = bytes
    }
    deinit { try? file.close() }

    func read(_ offset: Int, count: Int, limit: Int) throws -> Data {
        guard count >= 0, count <= limit, offset >= 0, offset <= size - count else {
            throw MatroskaIssue.invalidFile
        }
        if offset >= base, offset + count <= base + buffer.count {
            return buffer.subdata(in: (offset - base)..<(offset + count - base))
        }
        try file.seek(toOffset: UInt64(offset))
        let bytes = try file.read(upToCount: count) ?? Data()
        guard bytes.count == count else { throw MatroskaIssue.invalidFile }
        return bytes
    }

    func byte(at position: inout Int, until end: Int) throws -> UInt8 {
        guard position >= 0, position < end, position < size else { throw MatroskaIssue.invalidFile }
        if position < base || position >= base + buffer.count {
            base = position
            try file.seek(toOffset: UInt64(position))
            buffer = try file.read(upToCount: 128 << 10) ?? Data()
            guard !buffer.isEmpty else { throw MatroskaIssue.invalidFile }
        }
        defer { position += 1 }
        return buffer[position - base]
    }

    /// EBML IDs retain the marker bit. Sizes and block track IDs do not.
    func variable(
        at position: inout Int, until end: Int, identifier: Bool = false
    ) throws -> (value: Int, bits: Int) {
        let first = try byte(at: &position, until: end)
        let width = first.leadingZeroBitCount + 1
        guard width <= (identifier ? 4 : 8) else { throw MatroskaIssue.invalidFile }
        var value = Int(first)
        if !identifier { value -= 1 << (8 - width) }
        for _ in 1..<width { value = value << 8 | Int(try byte(at: &position, until: end)) }
        return (value, width * 7)
    }

    func elements(in range: Range<Int>, consume: (Element) throws -> Void) throws {
        var position = range.lowerBound
        while position < range.upperBound {
            elements += 1
            guard elements <= 3_000_000 else { throw MatroskaIssue.resourceLimit }
            if elements % 128 == 0 { try Task.checkCancellation() }
            let id = try variable(at: &position, until: range.upperBound, identifier: true).value
            let length = try variable(at: &position, until: range.upperBound)
            let unknown = length.value == (1 << length.bits) - 1
            if unknown && id != 0x18538067 { throw MatroskaIssue.unsupportedLayout }
            let count = unknown ? range.upperBound - position : length.value
            guard count <= range.upperBound - position else { throw MatroskaIssue.invalidFile }
            let end = position + count
            try consume(Element(id: id, payload: position..<end))
            position = end
        }
    }

    func integer(_ element: Element) throws -> Int {
        guard element.size <= 8 else { throw MatroskaIssue.invalidFile }
        var result: UInt64 = 0
        var position = element.payload.lowerBound
        while position < element.payload.upperBound {
            result = result << 8 | UInt64(try byte(at: &position, until: element.payload.upperBound))
        }
        guard let value = Int(exactly: result) else { throw MatroskaIssue.invalidFile }
        return value
    }

    func text(_ element: Element) throws -> String {
        let bytes = try read(element.payload.lowerBound, count: element.size, limit: 1024)
        guard let result = String(data: bytes.prefix { $0 != 0 }, encoding: .utf8) else {
            throw MatroskaIssue.invalidFile
        }
        return result
    }
}

public enum MatroskaIssue: LocalizedError, Sendable, Equatable {
    case invalidFile, resourceLimit, unsupportedLayout, encoded, video, audio, subtitle, timing, write, verification
    public var errorDescription: String? {
        switch self {
        case .invalidFile: "MKV 文件不完整或内部结构无效。请检查原文件。"
        case .resourceLimit: "MKV 文件的轨道、分段或单帧超出处理范围。"
        case .unsupportedLayout: "这种 MKV 封装暂不支持，请使用兼容的 MP4 或 MOV 文件。"
        case .encoded: "无法导入带加密或轨道压缩的 MKV。"
        case .video: "MKV 需要单路 H.264 或 HEVC 视频，并且设备必须支持解码。"
        case .audio: "MKV 的音轨不兼容。请选择 AAC-LC 或支持的单声道、立体声 FLAC 版本。"
        case .subtitle: "MKV 包含无法保留的字幕轨，请使用兼容版本。"
        case .timing: "无法还原 MKV 的播放时间，请使用其他版本。"
        case .write: "无法保存 MKV 的本机播放副本，请检查剩余空间和编码。"
        case .verification: "未能验证换封装后的音视频，已取消导入。"
        }
    }
}

extension MatroskaReader {
    /// Matroska block lacing. The final size is always implied by the block end.
    func frameSizes(at position: inout Int, until end: Int, mode: Int) throws -> [Int] {
        let limit = 24 << 20
        if mode == 0 {
            guard (1...limit).contains(end - position) else { throw MatroskaIssue.invalidFile }
            return [end - position]
        }
        let count = Int(try byte(at: &position, until: end)) + 1
        guard count > 1 else { throw MatroskaIssue.invalidFile }
        var sizes: [Int] = []
        var sum = 0
        switch mode {
        case 1:  // Xiph
            for _ in 1..<count {
                var value = 0
                while true {
                    let length = Int(try byte(at: &position, until: end))
                    value += length
                    guard value <= limit else { throw MatroskaIssue.resourceLimit }
                    if length < 255 { break }
                }
                guard value > 0 else { throw MatroskaIssue.invalidFile }
                sum += value
                sizes.append(value)
            }
        case 2:  // Fixed size
            let size = (end - position) / count
            guard (1...limit).contains(size), count * size == end - position else {
                throw MatroskaIssue.invalidFile
            }
            return Array(repeating: size, count: count)
        case 3:  // EBML, first absolute size followed by signed changes.
            var value = try variable(at: &position, until: end).value
            guard (1...limit).contains(value) else { throw MatroskaIssue.invalidFile }
            sizes.append(value)
            sum = value
            for _ in 2..<count {
                let difference = try variable(at: &position, until: end)
                value += difference.value - ((1 << (difference.bits - 1)) - 1)
                guard (1...limit).contains(value) else { throw MatroskaIssue.invalidFile }
                sum += value
                sizes.append(value)
            }
        default: throw MatroskaIssue.invalidFile
        }
        let final = end - position - sum
        guard (1...limit).contains(final) else { throw MatroskaIssue.invalidFile }
        sizes.append(final)
        return sizes
    }
}
