import Foundation
@testable import KazumiCore
import Network
import WebKit
import XCTest
@testable import Kazumi

@MainActor
final class NetworkIntegrationTests: XCTestCase {
    func testAutomaticDefaultsKeepExplicitOptOutAndPersistOnlyValidLocalChoices() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let router = CatalogRouting()
        let initial = CatalogNetwork(defaults: defaults, routing: router)
        XCTAssertEqual(initial.ruleMode, .automatic)
        XCTAssertEqual(initial.catalogSources.mode, .automatic)
        XCTAssertNil(initial.catalogSources.mirror)
        defaults.set(false, forKey: "allowReviewedRuleMirrors")
        let legacy = CatalogNetwork(defaults: defaults, routing: router)
        XCTAssertEqual(legacy.ruleMode, .raw)
        legacy.selectRuleMode(.ghProxy)
        let mirror = try PublicCatalogSources(mode: .preferMirror, address: "https://mirror.example.org/bgm")
        legacy.selectCatalogSources(mirror)
        let saved = CatalogNetwork(defaults: defaults, routing: router)
        XCTAssertEqual(saved.ruleMode, .ghProxy)
        XCTAssertEqual(saved.catalogSources, mirror)
        XCTAssertEqual(router.snapshot.catalogSources, mirror)
        XCTAssertEqual(router.snapshot.route, .system)
        XCTAssertThrowsError(try PublicCatalogSources(mode: .automatic, address: "https://user@mirror.example.org"))
        XCTAssertEqual(saved.catalogSources, mirror)
        saved.selectCatalogSources(.init())
        XCTAssertNil(CatalogNetwork(defaults: defaults, routing: router).catalogSources.mirror)
    }

    func testConfigurationRecoveryAndClearing() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let routes = CatalogRouting()
        let key = "public"
        let empty = CatalogNetwork(defaults: defaults, routing: routes, key: key)
        XCTAssertEqual(empty.route, .system)
        XCTAssertTrue(empty.catalogEnabled)
        empty.setCatalogEnabled(false)
        XCTAssertFalse(routes.snapshot.catalogEnabled)
        let proxy = try CatalogProxy(kind: .https, host: "proxy.example.org", port: 8443)
        try empty.save(proxy)
        XCTAssertEqual(routes.route, .proxy(proxy))
        let restored = CatalogNetwork(defaults: defaults, routing: routes, key: key)
        XCTAssertEqual(restored.route, .proxy(proxy))
        XCTAssertFalse(restored.catalogEnabled)
        restored.recordLookup(since: .now, playlist: UUID())
        let epoch = routes.snapshot.epoch
        restored.clearHistory()
        XCTAssertNil(restored.playback)
        XCTAssertNotEqual(routes.snapshot.epoch, epoch)
        XCTAssertEqual(routes.route, .proxy(proxy))
        XCTAssertFalse(routes.snapshot.catalogEnabled)
        defaults.set(Data([0, 23, 1]), forKey: key)
        let corrupt = CatalogNetwork(defaults: defaults, routing: routes, key: key)
        XCTAssertEqual(corrupt.route, .invalid)
        XCTAssertEqual(routes.route, .invalid)
        try corrupt.save(nil)
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertEqual(routes.route, .system)
    }

    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    func testMatchingAndFrameShareOneClockOnlyForTheWinningQueue() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let routes = CatalogRouting()
        let network = CatalogNetwork(defaults: defaults, routing: routes)
        let timer = PlaybackTestClock()
        let start = timer.now
        timer.advance(.milliseconds(1250))
        network.recordLookup(since: start, playlist: nil, clock: timer.clock)
        let miss = try XCTUnwrap(network.playback?.summary.first { $0.step == .playback(.matching) })
        XCTAssertEqual(miss.result, .failed(.noMatch))
        XCTAssertEqual(miss.elapsedMilliseconds, 1250)

        let id = UUID()
        let retry = timer.now
        timer.advance(.milliseconds(420))
        network.recordLookup(since: retry, playlist: id, clock: timer.clock)
        timer.advance(.milliseconds(80))
        let report = network.beginPlayback(playlist: id, local: false)
        timer.advance(.milliseconds(900))
        report.reached(.firstFrame)
        XCTAssertEqual(report.summary.first { $0.step == .playback(.matching) }?.elapsedMilliseconds, 420)
        XCTAssertEqual(report.summary.first { $0.step == .playback(.firstFrame) }?.elapsedMilliseconds, 1400)

        let next = network.beginPlayback(playlist: id, local: false)
        XCTAssertTrue(next.summary.allSatisfy { $0.result == .notObserved })
        network.recordLookup(since: retry, playlist: id, clock: timer.clock)
        routes.resetHealth()
        let afterChange = network.beginPlayback(playlist: id, local: false)
        XCTAssertTrue(afterChange.summary.allSatisfy { $0.result == .notObserved })
    }
    #endif

    func testReadyProxyMP4ConfirmsOnlyMediaTransfer() throws {
        let proxy = try CatalogProxy(kind: .http, host: "127.0.0.1", port: 18374)
        let report = PlaybackObservations(local: false, route: .proxy(proxy))
        XCTAssertFalse(report.summary.contains(where: \.proxyObserved))
        report.reached(.preparing)
        report.receivedMP4Data()
        let rows = report.summary
        let media = try XCTUnwrap(rows.first { $0.step == .playback(.segment) })
        XCTAssertEqual(media.target, .mp4Range)
        XCTAssertEqual(media.result, .observed)
        XCTAssertEqual(rows.filter(\.proxyObserved), [media])
        for stage in [PlaybackStage.manifest, .audio] {
            XCTAssertEqual(rows.first { $0.step == .playback(stage) }?.result, .notObserved)
        }
    }

    func testWKStoreNeverFallsBackOrPersists() throws {
        let proxy = try CatalogProxy(kind: .http, host: "127.0.0.1", port: 18374)
        let first = try ProviderWebsite.makeStore(for: .proxy(proxy))
        let other = try ProviderWebsite.makeStore(for: .system)
        XCTAssertFalse(first === other)
        XCTAssertFalse(first.isPersistent)
        XCTAssertFalse(other.isPersistent)
        XCTAssertEqual(first.proxyConfigurations.count, 1)
        XCTAssertEqual(first.proxyConfigurations.first?.allowFailover, false)
        XCTAssertTrue(other.proxyConfigurations.isEmpty)
        XCTAssertThrowsError(try ProviderWebsite.makeStore(for: .invalid))
    }

    #if (targetEnvironment(simulator) || os(macOS))
    func testRelayRejectsDeniedProxyBeforeServingMedia() async throws {
        let root = try XCTUnwrap(URL(string: "http://127.0.0.1:18374/"))
        let check = URLSession(configuration: .ephemeral)
        defer { check.invalidateAndCancel() }
        let ready = try? await check.data(for: URLRequest(url: root.appending(path: "ready"), timeoutInterval: 3))
        try XCTSkipUnless(ready?.0 == Data("kazumi-local-v1".utf8), "需先运行本机 OfflineFixture.py")
        let proxy = try CatalogProxy(kind: .http, host: "127.0.0.1", port: 18374)
        let route = CatalogRouting(.proxy(proxy))
        let id = UUID().uuidString.lowercased()
        let url = try WebAddress.checked("https://" + id + ".proxy-test.invalid/entry.m3u8")
        let grant = try XCTUnwrap(
            HLSGrant.selected(
                page: url, media: url, rule: nil, snapshot: route.snapshot,
                token: PlaybackToken(showID: 3, episode: 1)))
        let origin = try HLSOrigin(grant: grant, routing: route, client: HLSHTTPClient(route: route.route))
        do {
            let relay = try await PlaybackRelay.open(origin: origin)
            relay.stop()
            XCTFail("代理拒绝隧道时不得建立播放回环")
        } catch let error as PlaybackFailure {
            XCTAssertEqual(error.stage, .manifest)
        }
        let proof = try await check.data(from: root.appending(path: "proxy-result-" + id))
        XCTAssertEqual(proof.0, Data("connect-received".utf8))
    }

    func testSelectedPageResolvesOnlyTheDeclaredRelativeMediaWithoutLoadingIt() async throws {
        let route = CatalogRouting(.proxy(try CatalogProxy(kind: .http, host: "127.0.0.1", port: 18374)))
        let page = try WebAddress.checked("https://site.example.org/play/1")
        let sample = """
            <html><head><meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <base href="https://media.example.org/season01/player/"></head>
            <body><video data-src="http://127.0.0.1/no.m3u8"></video>
            <video><source data-src="../part.m3u8?episode=1"></video></body></html>
            """
        let result = try await PageResolver(routing: route).resolve(page, html: sample)
        XCTAssertEqual(result.absoluteString, "https://media.example.org/season01/part.m3u8?episode=1")
    }

    func testPageResolverUsesTheConfiguredConnectEndpoint() async throws {
        let root = try XCTUnwrap(URL(string: "http://127.0.0.1:18374/"))
        let check = URLSession(configuration: .ephemeral)
        defer { check.invalidateAndCancel() }
        let ready = try? await check.data(for: URLRequest(url: root.appending(path: "ready"), timeoutInterval: 3))
        try XCTSkipUnless(ready?.0 == Data("kazumi-local-v1".utf8), "需先运行本机 OfflineFixture.py")
        let proxy = try CatalogProxy(kind: .http, host: "127.0.0.1", port: 18374)
        let resolver = PageResolver(routing: CatalogRouting(.proxy(proxy)))
        let id = UUID().uuidString.lowercased()
        let address = try WebAddress.checked("https://" + id + ".proxy-test.invalid/page")
        do {
            _ = try await resolver.resolve(address)
            XCTFail("拒绝隧道时不应取得媒体地址")
        } catch {
            XCTAssertTrue(error is PlaybackFailure)
        }
        let proof = try await check.data(from: root.appending(path: "proxy-result-" + id))
        XCTAssertEqual(proof.0, Data("connect-received".utf8))
    }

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
