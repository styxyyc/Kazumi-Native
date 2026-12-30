import CoreFoundation
import Foundation

public enum SubtitleEncoding: String, Sendable, CaseIterable, Codable {
    case automatic = "自动"
    case traditional = "繁体中文 · Big5"
    case simplified = "简体中文 · GB18030"
    case japanese = "日文 · Shift JIS"

    private static func legacy(_ charset: CFStringEncodings) -> String.Encoding {
        .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(charset.rawValue)))
    }
    fileprivate func decode(_ data: Data) -> String? {
        switch self {
        case .automatic:
            if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
                return String(data: data, encoding: .utf16)
            }
            return String(data: data, encoding: .utf8) ?? Self.simplified.decode(data)
        case .traditional: return String(data: data, encoding: Self.legacy(.big5))
        case .simplified: return String(data: data, encoding: Self.legacy(.GB_18030_2000))
        case .japanese: return String(data: data, encoding: .shiftJIS)
        }
    }
}

public struct SubtitleCue: Hashable, Sendable {
    public let start: Double
    public let end: Double
    public let text: String
    var script = ASSStyle()

    /// A line that straddles the beginning is visible at zero. A line wholly
    /// outside this video has no useful playback destination.
    public func playbackTime(offset: Double, duration: Double) -> Double? {
        guard offset.isFinite, duration > 0, end + offset > 0, start + offset < duration else { return nil }
        return max(0, start + offset)
    }
}

public struct SubtitleTrack: Sendable {
    public let id = UUID()
    public enum Format: String, Sendable { case timed = "SRT / WebVTT", script = "ASS / SSA" }
    public let cues: [SubtitleCue]
    public let format: Format
    public let dialogueStyles: [String]
    private let ends: [Double]
    private let canvas: ASSCanvas?

    public init(data: Data, encoding: SubtitleEncoding = .automatic) throws {
        guard data.count <= 6 << 20 else { throw MediaError.tooLarge }
        guard let string = encoding.decode(data), !string.contains("\0") else {
            throw MediaError.message("无法读取字幕文字。请核对文件编码后重新导入。")
        }
        let normalized = string.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        // Keep resource use bounded for malformed files with millions of empty lines.
        guard normalized.utf8.lazy.filter({ $0 == 10 }).prefix(400_001).count <= 400_000 else {
            throw MediaError.tooLarge
        }
        let lines = normalized.components(separatedBy: "\n")
        let script = lines.contains { $0.trimmed.caseInsensitiveCompare("[Events]") == .orderedSame }
        format = script ? .script : .timed
        if script {
            let header = normalized.utf8.prefix(256 * 1024)
            canvas = ASSCanvas(header: String(decoding: header, as: UTF8.self))
        } else {
            canvas = nil
        }
        var choices: [String: String] = [:]
        let parsed = script ? try Self.parseScript(lines, choices: &choices) : try Self.parseTimedText(lines)
        dialogueStyles = choices.values.sorted()
        guard !parsed.isEmpty else { throw MediaError.message("没有找到有效的 SRT、WebVTT、ASS 或 SSA 字幕时间轴。") }
        cues = parsed.sorted { $0.start < $1.start }
        // Max end times allow long-running dialogue to survive seeks past many shorter captions.
        var size = 1
        while size < cues.count { size *= 2 }
        var tree = [Double](repeating: 0, count: size * 2)
        for i in cues.indices { tree[i + size] = cues[i].end }
        for i in (1..<size).reversed() { tree[i] = max(tree[2 * i], tree[2 * i + 1]) }
        ends = tree
    }

    private static func parseTimedText(_ lines: [String]) throws -> [SubtitleCue] {
        var parsed: [SubtitleCue] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            i += 1
            guard line.utf8.count < 800, line.contains("-->") else { continue }
            let fields = line.components(separatedBy: "-->")
            guard fields.count == 2, let start = timestamp(fields[0]), let end = timestamp(fields[1]), end > start
            else { continue }
            var text: [String] = []
            while i < lines.count, let value = lines[i].nonEmpty, !value.contains("-->") {
                if text.count < 8 { text.append(String(value.prefix(600))) }
                i += 1
            }
            let displayed = text.joined(separator: "\n")
                .replacingOccurrences(of: #"<[^<>]+>|\{\\[^{}]*\}"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            if let value = displayed.nonEmpty { parsed.append(SubtitleCue(start: start, end: end, text: value)) }
            if parsed.count > 100_000 { throw MediaError.tooLarge }
        }
        return parsed
    }

    private static func parseScript(_ lines: [String], choices: inout [String: String]) throws -> [SubtitleCue] {
        var parsed: [SubtitleCue] = []
        let styles = ASSStyle.read(lines)
        var inEvents = false
        var columns = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        for raw in lines {
            let line = raw.trimmed
            if line.hasPrefix("[") { inEvents = line.lowercased() == "[events]"; continue }
            guard inEvents, line.utf8.count < 32_768, let split = line.firstIndex(of: ":") else { continue }
            let kind = line[..<split].lowercased()
            let body = line[line.index(after: split)...]
            if kind == "format" {
                columns = body.split(separator: ",", maxSplits: 30, omittingEmptySubsequences: false).map {
                    String($0).trimmed.lowercased()
                }
                continue
            }
            guard kind == "dialogue", columns.last == "text",
                let a = columns.firstIndex(of: "start"), let b = columns.firstIndex(of: "end")
            else { continue }
            let row = body.split(separator: ",", maxSplits: columns.count - 1, omittingEmptySubsequences: false)
            guard row.count == columns.count, let start = timestamp(String(row[a])),
                let end = timestamp(String(row[b])),
                end > start, let last = row.last
            else { continue }
            let effect = columns.firstIndex(of: "effect").map { String(row[$0]) } ?? ""
            guard let dialogue = ASSLine(textField: String(last), effect: effect) else { continue }
            let label = columns.firstIndex(of: "style").map { String(row[$0]).trimmed } ?? "Default"
            let name = label.lowercased()
            var style = styles[name] ?? styles["default"] ?? ASSStyle()
            if dialogue.allowsStyleChoice, !label.isEmpty, label.utf8.count <= 128,
                label.rangeOfCharacter(from: .controlCharacters) == nil,
                choices[name] != nil || choices.count < 32
            {
                if choices[name] == nil { choices[name] = label }
                style.dialogueName = name
            }
            style.apply(dialogue.placement, fields: row, columns: columns)
            parsed.append(SubtitleCue(start: start, end: end, text: dialogue.text, script: style))
            if parsed.count > 100_000 { throw MediaError.tooLarge }
        }
        return parsed
    }

    /// Read dialogue only. Never execute override tags or treat vector paths and font data as text.
    public static func scriptText(_ input: String) -> String? {
        var drawing = false
        var result = ""
        var rest = input[...]
        while !rest.isEmpty {
            let boundary = rest.firstIndex(of: "{") ?? rest.endIndex
            if !drawing { result += rest[..<boundary] }
            guard boundary < rest.endIndex, let closing = rest[boundary...].firstIndex(of: "}") else { break }
            let tags = rest[rest.index(after: boundary)..<closing]
            for tag in tags.split(separator: "\\") {
                if tag.hasPrefix("p"), let value = Int(tag.dropFirst().prefix(while: { $0.isNumber })) {
                    drawing = value > 0
                }
                if tag.hasPrefix("r") { drawing = false }
            }
            rest = rest[rest.index(after: closing)...]
        }
        return String(result.prefix(3200)).replacingOccurrences(of: #"\N"#, with: "\n")
            .replacingOccurrences(of: #"\n"#, with: " ").replacingOccurrences(of: #"\h"#, with: "\u{A0}").nonEmpty
    }

    private static func timestamp(_ input: String) -> Double? {
        guard let value = input.trimmed.split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        let fields = value.replacingOccurrences(of: ",", with: ".").components(separatedBy: ":")
        guard (2...3).contains(fields.count) else { return nil }
        var total = 0.0
        for (i, field) in fields.enumerated() {
            guard !field.isEmpty, field.utf8.count < 18,
                field.allSatisfy({ $0.isNumber || (i == fields.count - 1 && $0 == ".") }),
                let v = Double(field), v.isFinite, v >= 0, i == 0 || v < 60
            else { return nil }
            total = total * 60 + v
        }
        return total < 10_000_000 ? total : nil
    }

    /// Prefer the latest visible group, starting with its first visible translation.
    public func cueIndex(near time: Double) -> Int {
        let active = visibleCues(at: time) { $0 }
        if let last = active.last {
            return active.first { cues[$0].start == cues[last].start } ?? last
        }
        let next = cues.upperBound(time, by: \.start)
        guard next > 0 else { return 0 }
        let previous = cues[next - 1]
        if next < cues.count, time >= previous.end, cues[next].start - time < time - previous.end { return next }
        return cues.upperBound(previous.start.nextDown, by: \.start)
    }

    @concurrent public func matchingCueIndices(_ query: String) async throws -> [Int] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        return try cues.indices.filter { index in
            try Task.checkCancellation()
            return cues[index].text.localizedStandardContains(term)
        }
    }

    public func text(at time: Double) -> String? {
        let active = visibleCues(at: time) { cues[$0].text }
        return active.isEmpty ? nil : active.joined(separator: "\n")
    }

    public func scriptCaptions(at time: Double, secondaryStyle: String = "") -> ScriptCaptions? {
        guard format == .script else { return nil }
        let active = visibleCues(at: time) { cues[$0] }
        guard !active.isEmpty else { return nil }
        let key = dialogueStyles.count > 1 ? secondaryStyle.lowercased() : ""
        return ScriptCaptions(cues: active, canvas: canvas, secondaryStyle: key)
    }

    private func visibleCues<Value>(at time: Double, _ value: (Int) -> Value) -> [Value] {
        guard time.isFinite, time >= 0 else { return [] }
        var active: [Value] = []
        func collect(_ node: Int, _ index: Int, _ width: Int) {
            guard active.count < 8, index < cues.count, cues[index].start <= time, ends[node] > time else { return }
            guard width > 1 else { active.append(value(index)); return }
            let half = width / 2
            collect(node * 2, index, half)
            collect(node * 2 + 1, index + half, half)
        }
        collect(1, 0, ends.count / 2)
        return active
    }
}

private extension Array {
    func upperBound(_ time: Double, by path: KeyPath<Element, Double>) -> Int {
        var lo = 0, hi = count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if self[mid][keyPath: path] <= time { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}

public struct Bullet: Hashable, Sendable {
    public enum Mode: Int, Sendable { case scroll = 1, bottom = 4, top = 5 }
    public let time: Double
    public let mode: Mode
    public let rgb: Int
    public let text: String

    fileprivate init?(_ metadata: String, text: String, dandan: Bool) {
        let fields = metadata.components(separatedBy: ",")
        guard fields.count >= 3, let time = Double(fields[0]), time.isFinite, (0..<10_000_000).contains(time),
            let value = text.nonEmpty
        else { return nil }
        self.time = time
        self.mode = Mode(rawValue: Int(fields[1]) ?? 1) ?? .scroll
        let colorIndex = dandan ? 2 : 3
        let raw = fields.count > colorIndex ? Int(fields[colorIndex]) : nil
        self.rgb = (raw ?? 0xffffff) & 0xffffff
        self.text = String(value.prefix(140))
    }
}

public struct BulletTrack: Sendable {
    public let id = UUID()
    public let comments: [Bullet]

    public init(data: Data) throws {
        guard data.count <= 12 << 20 else { throw MediaError.tooLarge }
        let prefix = String(decoding: data.prefix(512), as: UTF8.self).trimmingCharacters(
            in: .whitespacesAndNewlines.union(.init(charactersIn: "\u{feff}")))
        var records: [Bullet]
        if prefix.hasPrefix("<") {
            guard data.range(of: Data("<!DOCTYPE".utf8)) == nil, data.range(of: Data("<!ENTITY".utf8)) == nil else {
                throw MediaError.message("不支持带外部实体或文档类型声明的弹幕。")
            }
            let xml = XMLParser(data: data)
            let reader = BulletXML()
            xml.delegate = reader
            xml.shouldResolveExternalEntities = false
            xml.externalEntityResolvingPolicy = .never
            guard xml.parse() else { throw MediaError.message("XML 弹幕文件内容有误。") }
            records = reader.items
        } else {
            let value = try JSONValue(data: data)
            let rows = value.items.isEmpty ? value["comments"].items : value.items
            records = rows.prefix(100_000).compactMap { node in
                Bullet(node["p"].text, text: node["m"].text, dandan: true)
            }
        }
        guard !records.isEmpty else { throw MediaError.message("未找到弹幕，支持 Bilibili XML 或含 p、m 字段的弹弹play JSON。") }
        comments = records.sorted { $0.time < $1.time }
    }

    private static func commentFilter(_ blocked: String, hideFixed: Bool) -> (Bullet) -> Bool {
        let filters = blocked.prefix(4096).components(separatedBy: CharacterSet(charactersIn: ",，\n")).compactMap(
            \.nonEmpty
        ).prefix(80)
        return { bullet in
            (!hideFixed || bullet.mode == .scroll)
                && !filters.contains { bullet.text.localizedCaseInsensitiveContains($0) }
        }
    }

    /// Count starts in [0, duration) after filtering, before lane collisions discard comments.
    @concurrent public func distribution(
        duration: Double, offset: Double, filtering blocked: String, hideFixed: Bool
    ) async throws -> [Int] {
        guard duration.isFinite, duration > 0, offset.isFinite else { return [] }
        let include = Self.commentFilter(blocked, hideFixed: hideFixed)
        var counts = [Int](repeating: 0, count: 64)
        for bullet in comments {
            try Task.checkCancellation()
            let time = bullet.time + offset
            if time >= duration { break }
            guard time >= 0, include(bullet) else { continue }
            let index = Int(time / duration * Double(counts.count))
            counts[index] += 1
        }
        return counts.contains(where: { $0 > 0 }) ? counts : []
    }

    public func layout(
        rows: Int, lifetime: Double, filtering blocked: String, hideFixed: Bool, width: Double = 420,
        fontSize: Double = 18
    ) -> [FlyingText] {
        guard lifetime.isFinite, lifetime > 0, width.isFinite, width > 0, fontSize.isFinite, fontSize > 0 else {
            return []
        }
        let include = Self.commentFilter(blocked, hideFixed: hideFixed)
        let count = min(24, max(1, rows))
        var exit = [Double](repeating: 0, count: count)
        var entered = [Double](repeating: 0, count: count)
        var stationary = [Bool](repeating: false, count: count)
        var result: [FlyingText] = []
        for bullet in comments {
            if Task.isCancelled { break }
            guard include(bullet) else { continue }
            let fixed = bullet.mode != .scroll
            let duration = fixed ? min(lifetime, 4) : lifetime
            // A new comment must clear the right edge and cannot overtake its predecessor at the left.
            let length = Double(bullet.text.count) * fontSize
            let gap = min(duration, max(0.35, (length + fontSize) * duration / (width + length)))
            let accepts: (Int) -> Bool = { index in
                if fixed || stationary[index] { return exit[index] <= bullet.time }
                return entered[index] <= bullet.time && exit[index] <= bullet.time + duration - gap
            }
            let lane =
                bullet.mode == .bottom ? exit.indices.last(where: accepts) : exit.indices.first(where: accepts)
            guard let lane else { continue }
            exit[lane] = bullet.time + duration
            entered[lane] = bullet.time + gap
            stationary[lane] = fixed
            result.append(FlyingText(bullet: bullet, row: lane, lifetime: duration))
        }
        return result
    }
}

public struct FlyingText: Sendable {
    public let bullet: Bullet
    public let row: Int
    public let lifetime: Double
}

public extension Array where Element == FlyingText {
    func visible(at time: Double, lifetime: Double) -> ArraySlice<FlyingText> {
        guard time.isFinite, lifetime.isFinite, lifetime > 0 else { return self[0..<0] }
        return self[upperBound(time - lifetime, by: \.bullet.time)..<upperBound(time, by: \.bullet.time)]
    }
}

private final class BulletXML: NSObject, XMLParserDelegate {
    var items: [Bullet] = []
    private var metadata: String?
    private var value = ""
    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]
    ) {
        if elementName == "d" { metadata = attributeDict["p"]; value = "" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if metadata != nil, value.count < 500 { value += String(string.prefix(500)) }
    }
    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
    ) {
        guard elementName == "d", let metadata else { return }
        if items.count < 100_000, let bullet = Bullet(metadata, text: value, dandan: false) { items.append(bullet) }
        self.metadata = nil
    }
}
