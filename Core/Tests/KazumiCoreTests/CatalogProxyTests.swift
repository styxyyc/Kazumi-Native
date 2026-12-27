import Foundation
import Network
import Testing
@testable import KazumiCore

@Test func publicProxyEndpointsAndSystemRoutes() throws {
    let tls = try CatalogProxy(kind: .https, host: "  Proxy.Example.COM ", port: 8443)
    #expect(tls.endpointLabel == "proxy.example.com:8443")
    let ipv6 = try CatalogProxy(kind: .socks5, host: "[::1]", port: 1080)
    #expect(ipv6.endpointLabel == "[::1]:1080")
    let manual = try CatalogProxy(kind: .http, host: "192.0.2.1", port: 8080)
    for endpoint in [tls, ipv6, manual] {
        let copy = try JSONDecoder().decode(CatalogProxy.self, from: JSONEncoder().encode(endpoint))
        #expect(copy == endpoint)
        let config = URLSessionConfiguration.ephemeral
        try CatalogRoute.proxy(copy).apply(to: config)
        #expect(config.proxyConfigurations.count == 1)
        #expect(config.proxyConfigurations[0].allowFailover == false)
    }
    for host in [
        "", "proxy.example.com:8443", "socks5://proxy", "a@b", "proxy/path", "%40", "host..test",
        "127.0.0.300", "-proxy", "991", "0.0.0.0", "127.1", "0x7f000001", "255.255.255.255", "224.0.0.1", "[::]",
        "fe80::1%en0",
    ] {
        #expect(throws: MediaError.self) { try CatalogProxy(kind: .http, host: host, port: 8080) }
    }
    #expect(throws: MediaError.self) { try CatalogProxy(kind: .http, host: "gateway.local", port: 0) }
    let malformed = Data(#"{"kind":"https","host":"user@server","port":8443}"#.utf8)
    #expect(throws: MediaError.self) { try JSONDecoder().decode(CatalogProxy.self, from: malformed) }
}

@Test func authenticatedRequestsDoNotFollowCatalogProxy() async throws {
    let router = CatalogRouting()
    let normal = HTTPClient(routing: router)
    let account = HTTPClient(privateSession: true, routing: router)
    let rule = HTTPClient(temporaryCookies: true, routing: router)
    var publicRequest = URLRequest(url: try WebAddress.checked("https://catalog.example.org/"))
    #expect(normal.route(for: publicRequest) == .system)
    let endpoint = try CatalogProxy(kind: .https, host: "proxy.example.org", port: 443)
    router.select(.proxy(endpoint))
    #expect(normal.route(for: publicRequest) == .proxy(endpoint))
    #expect(rule.route(for: publicRequest) == .proxy(endpoint))
    #expect(account.route(for: publicRequest) == .system)
    publicRequest.setValue("Bearer testing", forHTTPHeaderField: "Authorization")
    #expect(normal.route(for: publicRequest) == .system)
    publicRequest.setValue(nil, forHTTPHeaderField: "Authorization")
    router.select(.invalid)
    await #expect(throws: MediaError.self) { try await normal.data(for: publicRequest, retry: false) }
    router.select(.system)
    #expect(rule.route(for: publicRequest) == .system)
}
