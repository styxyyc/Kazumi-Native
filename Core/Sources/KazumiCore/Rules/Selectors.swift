import CXPath
import CoreFoundation
import Foundation

/// Encode the supplied characters before percent-escaping bytes. Applying
/// UTF-8 percent escaping to a GBK string corrupts the form on the wire.
enum RuleTextEncoding {
    case utf8, gbk, gb18030

    init(_ value: String) {
        switch value.trimmed.lowercased().replacingOccurrences(of: "-", with: "") {
        case "gbk", "gb2312", "cp936": self = .gbk
        case "gb18030": self = .gb18030
        default: self = .utf8
        }
    }

    var encoding: String.Encoding {
        if self == .utf8 { return .utf8 }
        let code: CFStringEncodings = self == .gbk ? .GBK_95 : .GB_18030_2000
        return String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(code.rawValue)))
    }

    func escaped(_ keyword: String) throws -> String {
        if self == .utf8 { return keyword.queryEncoded }
        guard let bytes = keyword.data(using: encoding, allowLossyConversion: false) else {
            throw MediaError.message("搜索词含有该站点编码不支持的字符。")
        }
        let digits = Array("0123456789ABCDEF".utf8)
        var output = [UInt8]()
        for byte in bytes {
            switch byte {
            case 48...57, 65...90, 97...122, 45, 46, 95, 126: output.append(byte)
            default: output += [37, digits[Int(byte >> 4)], digits[Int(byte & 15)]]
            }
        }
        return String(decoding: output, as: UTF8.self)
    }
}

extension SourceRule {
    func validateSelectors(_ keys: [String]) throws {
        for key in keys {
            // Limit the supplied bytes before expanding the selector to XPath 1.0.
            let input = raw[key].text.utf8
            guard input.count <= 2048, !input.contains(0), kz_valid(selector(key)) != 0 else {
                throw MediaError.message("XPath 表达式无效，请检查规则。")
            }
        }
    }

    var textEncoding: RuleTextEncoding {
        let name =
            raw["searchEncoding"].text.nonEmpty ?? raw["charset"].text.nonEmpty
            ?? raw["encoding"].text.nonEmpty ?? raw["searchCharset"].text
        return RuleTextEncoding(name)
    }
}

/// A node may only be used while its owning HTML document is in scope.
final class HTMLDocument {
    private let doc: OpaquePointer
    let utf8: Data

    /// Prefer valid UTF-8, including pages with a stale legacy meta tag.
    /// Convert only declared Chinese encodings. Never guess a site from bytes.
    static func normalized(_ data: Data, declared: RuleTextEncoding = .utf8) throws -> Data {
        let header = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()
        guard
            declared != .utf8
                || header.range(
                    of: #"<meta\b[^>]*\bcharset\s*=\s*["']?\s*(?:gbk|gb2312|gb18030)\b"#,
                    options: .regularExpression)
                    != nil,
            String(data: data, encoding: .utf8) == nil
        else { return data }
        let chinese = RuleTextEncoding.gb18030.encoding
        guard let value = String(data: data, encoding: chinese), value.utf8.count <= 6 << 20 else {
            throw MediaError.unexpectedData
        }
        return Data(value.utf8)
    }

    init(_ data: Data, declared: RuleTextEncoding = .utf8) throws {
        guard data.count <= 6 << 20 else { throw MediaError.tooLarge }
        utf8 = try Self.normalized(data, declared: declared)
        guard let handle = utf8.withUnsafeBytes({ kz_open($0.baseAddress, $0.count) }) else {
            throw MediaError.message("无法读取网页，请检查响应格式。")
        }
        doc = handle
    }

    deinit { kz_close(doc) }

    func query(_ expression: String, in node: OpaquePointer? = nil, limit: Int = 3000) throws -> [OpaquePointer] {
        // Kazumi's leading // is relative inside each search hit or road, including both sides of a union.
        let path =
            node == nil
            ? expression
            : scoped(expression)
        guard let list = kz_query(doc, node, path) else { throw MediaError.message("XPath 未能返回节点列表。") }
        defer { kz_release(list) }
        let n = min(Int(kz_count(list)), limit)
        return (0..<n).compactMap { kz_at(list, Int32($0)) }
    }

    private func scoped(_ expression: String) -> String {
        expression.replacing(#/'[^']*'|"[^"]*"|(^|[|(,])\s*///#) { match in
            match.1.map { "\($0).//" } ?? String(match.0)
        }
    }

    func value(_ expression: String, in node: OpaquePointer, attribute: String? = nil) throws -> String {
        let path = scoped(expression)
        var raw: UnsafeMutablePointer<CChar>?
        guard kz_value(doc, node, path, attribute, &raw) != 0 else {
            throw MediaError.message("XPath 未能返回节点或字符串。")
        }
        let first = raw.map { String(cString: $0).trimmed } ?? ""
        if let raw { kz_free(raw) }
        if !first.isEmpty && !(attribute == "href" && first.hasPrefix("#")) { return first }
        // A scalar XPath is final. For a node list skip empty placeholders
        // within this row, never borrowing a field from the next search hit.
        guard let nodes = try? query(expression, in: node, limit: 50) else { return "" }
        for candidate in nodes {
            if attribute == "href" {
                if let href = link(candidate) { return href }
            } else if let name = text(candidate).nonEmpty ?? text(candidate, attribute: "title").nonEmpty
                ?? text(candidate, attribute: "aria-label").nonEmpty
            {
                return name
            }
        }
        return ""
    }

    func link(_ node: OpaquePointer) -> String? {
        guard let owner = kz_link_element(node) else { return nil }
        if let value = text(node, attribute: "href").nonEmpty, !value.hasPrefix("#") { return value }
        return text(owner, attribute: "data-href").nonEmpty ?? text(owner, attribute: "data-url").nonEmpty
    }

    func episodeLabel(_ node: OpaquePointer) -> String {
        guard let link = kz_link_element(node) else { return "" }
        let visible = text(link)
        if !visible.isEmpty {
            // Preserve boundaries between adjacent numbers. "2 0" does not mean 20.
            return visible.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        // On an icon-only link use just an explicit episode label. Do not infer
        // an episode from the URL, a row position or conflicting descriptions.
        let labels = ["aria-label", "title"].map { text(link, attribute: $0) }.filter { !$0.isEmpty }
        guard let first = labels.first, let number = SourceEpisode.bareNumber(in: first),
            (1...100_000).contains(number),
            labels.dropFirst().allSatisfy({ SourceEpisode.bareNumber(in: $0) == number })
        else { return "" }
        return first
    }

    func text(_ node: OpaquePointer?, attribute: String? = nil) -> String {
        guard let node, let string = kz_read(node, attribute) else { return "" }
        defer { kz_free(string) }
        return String(cString: string).trimmed
    }
}

struct JSONPath: Sendable {
    private enum Step: Sendable { case key(String), index(Int), all }
    private let steps: [Step]

    init(_ expression: String) throws {
        let invalid = MediaError.message("JSONPath 无效，仅支持属性、数组索引、引号键和 [*]。")
        guard expression.first == "$", expression.utf8.count <= 512 else { throw invalid }
        var path = expression.dropFirst()
        var segments: [Step] = []
        while let ch = path.first {
            path.removeFirst()
            switch ch {
            case ".":
                let key = path.prefix { $0.isLetter || $0.isNumber || "_$-".contains($0) }
                guard !key.isEmpty else { throw invalid }
                segments.append(.key(String(key)))
                path.removeFirst(key.count)
            case "[":
                if let quote = path.first, quote == "\"" || quote == "'" {
                    path.removeFirst()
                    var key = ""
                    while let c = path.first, c != quote {
                        path.removeFirst()
                        if c == "\\" {
                            guard let escaped = path.popFirst() else { throw invalid }
                            key.append(escaped)
                        } else {
                            key.append(c)
                        }
                    }
                    guard path.popFirst() == quote, path.popFirst() == "]" else { throw invalid }
                    segments.append(.key(key))
                } else {
                    guard let end = path.firstIndex(of: "]") else { throw invalid }
                    let content = String(path[..<end]).trimmed
                    if content == "*" {
                        segments.append(.all)
                    } else if let index = Int(content), index >= 0 {
                        segments.append(.index(index))
                    } else {
                        throw invalid
                    }
                    path = path[path.index(after: end)...]
                }
            default: throw invalid
            }
        }
        steps = segments
    }

    func values(_ root: JSONValue) -> [JSONValue] {
        var nodes = [root]
        for step in steps {
            var result: [JSONValue] = []
            for node in nodes {
                switch step {
                case .key(let name):
                    if let value = node.object[name] { result.append(value) }
                case .index(let index):
                    if node.items.indices.contains(index) { result.append(node.items[index]) }
                case .all:
                    if case .object(let obj) = node {
                        result.append(contentsOf: obj.keys.sorted().compactMap { obj[$0] }.prefix(5000))
                    } else {
                        result.append(contentsOf: node.items.prefix(5000))
                    }
                }
                if result.count >= 5000 { break }
            }
            nodes = Array(result.prefix(5000))
        }
        return nodes
    }

    func first(_ root: JSONValue) -> JSONValue { values(root).first ?? .null }
}
