import CoreFoundation
import Foundation

/// Preserves arbitrary fields in imported rules without treating them as code.
public enum JSONValue: Sendable, Equatable, Codable {
    case object([String: JSONValue]), array([JSONValue]), string(String)
    case int(Int), double(Double), bool(Bool), null

    public init(data: Data) throws {
        let raw = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        self = try Self.make(raw, depth: 0)
    }

    private static func make(_ raw: Any, depth: Int) throws -> JSONValue {
        guard depth < 64 else { throw MediaError.message("JSON 层级过深") }
        switch raw {
        case let o as [String: Any]:
            return .object(try o.mapValues { try make($0, depth: depth + 1) })
        case let a as [Any]:
            return .array(try a.map { try make($0, depth: depth + 1) })
        case let s as String: return .string(s)
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
            if let i = Int(n.stringValue) { return .int(i) }
            return .double(n.doubleValue)
        default: return .null
        }
    }

    public init(from decoder: Decoder) throws {
        guard decoder.codingPath.count < 80 else { throw MediaError.message("JSON 层级过深") }
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? c.decode(Int.self) {
            self = .int(i)
        } else if let d = try? c.decode(Double.self) {
            self = .double(d)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let arr = try? c.decode([JSONValue].self) {
            self = .array(arr)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case let .object(o): try c.encode(o)
        case let .array(a): try c.encode(a)
        case let .string(s): try c.encode(s)
        case let .double(d): try c.encode(d)
        case let .int(i): try c.encode(i)
        case let .bool(b): try c.encode(b)
        case .null: try c.encodeNil()
        }
    }

    public var object: [String: JSONValue] {
        if case let .object(value) = self { return value }
        return [:]
    }
    public var items: [JSONValue] {
        if case let .array(value) = self { return value }
        return []
    }
    public subscript(_ key: String) -> JSONValue { object[key] ?? .null }
    public var text: String {
        switch self {
        case .string(let s): s
        case .int(let i): String(i)
        case .double(let d): String(d)
        case .bool(let b): String(b)
        default: ""
        }
    }
    public var int: Int? { Int(text) }
    public var number: Double? { Double(text).flatMap { $0.isFinite ? $0 : nil } }
    public var flag: Bool { self == .bool(true) || text == "1" || text.lowercased() == "true" }
    public func encoded(pretty: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting =
            pretty
            ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

public extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nonEmpty: String? { trimmed.isEmpty ? nil : trimmed }
    var queryEncoded: String {
        addingPercentEncoding(
            withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? ""
    }
}

public enum MediaError: LocalizedError, Equatable, Sendable {
    case message(String)
    case status(Int)
    case badAddress
    case unsupportedSearchPost
    case tooLarge
    case unexpectedData
    public var errorDescription: String? {
        switch self {
        case let .message(text): text
        case .status(401): "登录已过期，请重新连接账号。"
        case .status(403): "网站拒绝了访问，请核对权限或更换来源。"
        case .status(404): "没有找到这个资源，请检查地址。"
        case .status(429): "请求过于频繁，请稍后再试。"
        case .status(let code): "服务暂时不可用（HTTP \(code)）。"
        case .badAddress: "请使用有效的公开 HTTPS 地址，且不要在地址中嵌入账号或密码。"
        case .unsupportedSearchPost: "搜索请求要把片名提交到其他站点，这条规则暂不支持。"
        case .tooLarge: "文件或响应过大，已停止读取。"
        case .unexpectedData: "返回的数据格式不符合预期。"
        }
    }
}

public func readableError(_ error: Error) -> String {
    if let failure = error as? NetworkFailure { return failure.localizedDescription }
    if let e = error as? URLError {
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost: return "网络连接已断开，请联网后重试。"
        case .timedOut: return "连接超时，请重试或更换来源。"
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: return "无法连接服务器，请检查网络或更换来源。"
        case .cancelled: return "操作已取消。"
        default: return NetworkFailure.classify(e).localizedDescription
        }
    }
    if error is DecodingError { return "文件内容不完整或版本不兼容。" }
    return error.localizedDescription
}
