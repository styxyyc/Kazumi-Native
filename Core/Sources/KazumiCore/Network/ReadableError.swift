import Foundation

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
