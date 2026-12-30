import Foundation

public enum NetworkErrorKind: String, Sendable {
    case offline = "OFFLINE", policy = "POLICY", dns = "DNS", connect = "CONNECT", tls = "TLS"
    case auth = "AUTH", verify = "VERIFY", rateLimit = "RATE_LIMIT"
    case invalidData = "INVALID_DATA", ruleMismatch = "RULE_MISMATCH"
    case noMatch = "NO_MATCH", pageTimeout = "PAGE_TIMEOUT", manifest = "MANIFEST", segment = "SEGMENT"
    case decode = "DECODE", audio = "AUDIO", stall = "STALL", cancelled = "CANCELLED"
}

/// Keep response text, underlying errors, credentials and URLs out of user-facing diagnostics.
public struct NetworkFailure: LocalizedError, Sendable, Equatable {
    public let kind: NetworkErrorKind
    public let status: Int?
    public let retryAfter: Duration?
    public let proxy: Bool

    public init(_ kind: NetworkErrorKind, status: Int? = nil, retryAfter: Duration? = nil, proxy: Bool = false) {
        self.kind = kind
        self.status = status
        self.retryAfter = retryAfter
        self.proxy = proxy
    }

    static func httpDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        return formatter.date(from: value)
    }

    public static func http(_ code: Int, retryAfter: String? = nil, now: Date = Date()) -> Self {
        switch code {
        case 401, 403: return Self(.auth, status: code)
        case 407: return Self(.policy, status: code, proxy: true)
        case 429:
            let delay = retryAfter.flatMap { value -> Duration? in
                // Never add an untrusted Int.max to a monotonic clock.
                if value.trimmed.utf8.allSatisfy({ (48...57).contains($0) }), !value.trimmed.isEmpty {
                    return .seconds(min(Int(value.trimmed) ?? Int.max, 253_402_300_800))
                }
                guard let date = Self.httpDate(value) else { return nil }
                return .seconds(max(0, date.timeIntervalSince(now)))
            }
            return Self(.rateLimit, status: code, retryAfter: delay ?? .seconds(60))
        case 500...599: return Self(.connect, status: code)
        default: return Self(.invalidData, status: code)
        }
    }

    public static func classify(_ error: Error, proxy: Bool = false) -> Self {
        if let error = error as? Self { return error }
        if error is CancellationError { return Self(.cancelled) }
        if let error = error as? URLError {
            switch error.code {
            case .cancelled: return Self(.cancelled)
            case .notConnectedToInternet: return Self(.offline)
            case .cannotFindHost, .dnsLookupFailed: return Self(.dns, proxy: proxy)
            case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .secureConnectionFailed,
                .serverCertificateHasBadDate, .serverCertificateNotYetValid, .clientCertificateRejected,
                .clientCertificateRequired:
                return Self(.tls, proxy: proxy)
            case .cannotConnectToHost, .networkConnectionLost, .timedOut: return Self(.connect, proxy: proxy)
            case .userAuthenticationRequired: return Self(.auth)
            case .dataNotAllowed, .internationalRoamingOff, .appTransportSecurityRequiresSecureConnection,
                .unsupportedURL, .badURL, .redirectToNonExistentLocation, .httpTooManyRedirects:
                return Self(.policy)
            default: return Self(.invalidData)
            }
        }
        if let error = error as? MediaError {
            switch error {
            case .status(let code): return .http(code)
            case .badAddress, .unsupportedSearchPost: return Self(.policy)
            default: break
            }
        }
        return Self(.invalidData)
    }

    public var transient: Bool {
        if let status { return [502, 503, 504].contains(status) }
        return kind == .dns || kind == .connect
    }
    var connectionFailure: Bool { status == nil && (kind == .dns || kind == .connect) }
    public var permitsAlternate: Bool {
        transient || kind == .ruleMismatch || (kind == .invalidData && (status == nil || status == 404))
    }

    public var errorDescription: String? {
        if let status, status != 407, status != 429 { return MediaError.status(status).errorDescription }
        switch kind {
        case .offline: return "当前离线，可继续使用已下载内容。"
        case .policy: return proxy ? "指定代理设置不可用，请检查代理设置。" : "当前设置不允许此连接，请检查网络设置。"
        case .dns: return proxy ? "使用指定代理时域名解析失败，请检查代理设置。" : "域名解析失败，请检查网络或重试。"
        case .connect: return proxy ? "通过指定代理连接失败，请检查代理设置。" : "连接失败或超时，请检查网络或重试。"
        case .tls: return "无法验证安全连接，已停止请求。"
        case .auth: return "访问未获授权，请检查登录状态或权限。"
        case .verify: return "请到原站完成验证。"
        case .rateLimit: return "请求过于频繁，请稍后再试。"
        case .invalidData: return "返回的数据无效，请稍后重试。"
        case .ruleMismatch: return "规则与索引不一致，已保留原有规则。请刷新仓库。"
        case .noMatch: return "未匹配到正确剧集。"
        case .pageTimeout: return "页面解析超时。"
        case .manifest: return "播放清单读取失败。"
        case .segment: return "媒体分片读取失败。"
        case .decode: return "画面解码失败。"
        case .audio: return "音频输出异常。"
        case .stall: return "播放停滞。"
        case .cancelled: return "操作已取消。"
        }
    }
}
