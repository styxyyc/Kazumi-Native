import Foundation
import Network

/// A strict route for public content and authorized provider sessions.
/// Account and WebDAV credentials never enter this configuration.
public struct CatalogProxy: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case https, http, socks5
        public var label: String {
            switch self {
            case .https: "HTTPS CONNECT"
            case .http: "HTTP CONNECT"
            case .socks5: "SOCKS5"
            }
        }
    }

    public let kind: Kind
    public let host: String
    public let port: UInt16
    public var endpointLabel: String {
        let name = host.contains(":") ? "[\(host)]" : host
        return name + ":" + String(port)
    }

    public init(kind: Kind, host: String, port: UInt16) throws {
        guard port > 0 else { throw MediaError.message("端口需在 1 到 65535 之间。") }
        guard let address = ServerHost.normalized(host) else {
            throw MediaError.message("请只填写代理主机名或 IP 地址。端口需单独填写，不能包含协议、账号或路径。")
        }
        self.kind = kind
        self.host = address
        self.port = port
    }

    enum CodingKeys: String, CodingKey { case kind, host, port }
    public init(from decoder: any Decoder) throws {
        let value = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            kind: value.decode(Kind.self, forKey: .kind), host: value.decode(String.self, forKey: .host),
            port: value.decode(UInt16.self, forKey: .port))
    }

    public func configuration() throws -> ProxyConfiguration {
        guard let number = NWEndpoint.Port(rawValue: port) else { throw MediaError.badAddress }
        let remote = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: number)
        var configuration: ProxyConfiguration
        switch kind {
        case .socks5: configuration = .init(socksv5Proxy: remote)
        case .https: configuration = .init(httpCONNECTProxy: remote, tlsOptions: NWProtocolTLS.Options())
        case .http: configuration = .init(httpCONNECTProxy: remote)
        }
        configuration.allowFailover = false
        return configuration
    }
}

public enum CatalogRoute: Equatable, Sendable {
    case system
    case proxy(CatalogProxy)
    case invalid

    public func apply(to configuration: URLSessionConfiguration) throws {
        switch self {
        case .system: break
        case .proxy(let proxy): configuration.proxyConfigurations = [try proxy.configuration()]
        case .invalid: throw NetworkFailure(.policy, proxy: true)
        }
    }
}
