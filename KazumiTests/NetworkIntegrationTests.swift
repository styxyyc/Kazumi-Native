import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

@MainActor
final class NetworkIntegrationTests: XCTestCase {
    func testConfigurationRecoveryAndClearing() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let routes = CatalogRouting()
        let key = "public"
        let empty = CatalogNetwork(defaults: defaults, routing: routes, key: key)
        XCTAssertEqual(empty.route, .system)
        let proxy = try CatalogProxy(kind: .https, host: "proxy.example.org", port: 8443)
        try empty.save(proxy)
        XCTAssertEqual(routes.route, .proxy(proxy))
        let restored = CatalogNetwork(defaults: defaults, routing: routes, key: key)
        XCTAssertEqual(restored.route, .proxy(proxy))
        defaults.set(Data([0, 23, 1]), forKey: key)
        let corrupt = CatalogNetwork(defaults: defaults, routing: routes, key: key)
        XCTAssertEqual(corrupt.route, .invalid)
        XCTAssertEqual(routes.route, .invalid)
        try corrupt.save(nil)
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertEqual(routes.route, .system)
    }

    #if (targetEnvironment(simulator) || os(macOS))
    func testLocalProxyReceivesOnlyTheIntendedConnectionRequest() async throws {
        let root = try XCTUnwrap(URL(string: "http://127.0.0.1:18374/"))
        let check = URLSession(configuration: .ephemeral)
        defer { check.invalidateAndCancel() }
        let ready = try? await check.data(for: URLRequest(url: root.appending(path: "ready"), timeoutInterval: 3))
        try XCTSkipUnless(ready?.0 == Data("kazumi-local-v1".utf8), "需先运行本机 OfflineFixture.py")
        let route = CatalogRouting()
        let client = HTTPClient(temporaryCookies: true, routing: route)
        let proxy = try CatalogProxy(kind: .http, host: "127.0.0.1", port: 18374)
        route.select(.proxy(proxy))
        let id = UUID().uuidString.lowercased()
        let url = try WebAddress.checked("https://" + id + ".proxy-test.invalid/")
        do {
            _ = try await client.data(for: URLRequest(url: url, timeoutInterval: 4), retry: false)
            XCTFail("本机服务必须拒绝建立隧道")
        } catch is CancellationError {
            XCTFail("请求被取消")
        } catch {}
        let result = try await check.data(from: root.appending(path: "proxy-result-" + id))
        XCTAssertEqual(result.0, Data("connect-received".utf8))
    }
    #endif
}
