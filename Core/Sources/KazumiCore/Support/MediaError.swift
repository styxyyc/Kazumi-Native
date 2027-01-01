import Foundation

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
