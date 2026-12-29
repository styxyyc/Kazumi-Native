import Foundation
import Synchronization
import Testing
@testable import KazumiCore

@Suite struct PlaybackRelayTests {
    private let root = "https://provider.example.org/entry.m3u8"
    private let vod = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-ALLOW-CACHE:NO
        #EXT-X-TARGETDURATION:4
        #EXTINF:4,unused
        tile.jpg?token=fixture
        #EXT-X-DISCONTINUITY
        #EXTINF:4,
        2.ts
        #EXT-X-ENDLIST
        """

    private final class Fixture: HLSFetching {
        let mapping: [String: HLSResponse]
        let requests = Mutex<[URLRequest]>([])
        let stopped = Mutex(false)
        let segmentClock: NetworkTestClock?
        init(_ mapping: [String: HLSResponse], delayingSegmentsWith clock: NetworkTestClock? = nil) {
            self.mapping = mapping
            segmentClock = clock
        }
        func stop() { stopped.withLock { $0 = true } }
        func send(_ request: URLRequest, limit: Int) async throws -> HLSResponse {
            requests.withLock { $0.append(request) }
            guard !stopped.withLock({ $0 }), let url = request.url, let value = mapping[url.path] else {
                throw URLError(.badServerResponse)
            }
            if let segmentClock, url.path != "/entry.m3u8" {
                try await segmentClock.clock.sleep(segmentClock.now + .seconds(1))
            }
            return value
        }
    }

    private func origin(_ client: Fixture, route: CatalogRouting, rule: SourceRule? = nil) throws -> HLSOrigin {
        let address = try WebAddress.checked(root)
        let token = PlaybackToken(showID: 3, episode: 5)
        let grant = try #require(
            try HLSGrant.selected(
                page: address, media: address, rule: rule,
                snapshot: route.snapshot, token: token))
        return HLSOrigin(grant: grant, routing: route, client: client)
    }

    private func explicit() throws -> CatalogRouting {
        CatalogRouting(.proxy(try CatalogProxy(kind: .http, host: "127.0.0.1", port: 18374)))
    }

    @Test func redirectsRenditionsAndByteRangesStayLocal() throws {
        let url = try WebAddress.checked(root)
        let base = try WebAddress.checked("https://provider.example.org/final/master")
        let master = """
            #EXTM3U
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="声道, 二",URI="sound"
            #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="text",NAME="字幕",URI="zh.m3u8"
            #EXT-X-STREAM-INF:BANDWIDTH=240000,CODECS="avc1.64001f,mp4a.40.2",AUDIO="audio",SUBTITLES="text"
            video?ticket=fixture
            """
        var items: [HLSResource] = []
        let data = try HLSManifest.rewrite(Data(master.utf8), parent: HLSResource(url), base: base) { item in
            items.append(item)
            return "/opaque/\(items.count).m3u8"
        }
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("ticket") && !text.contains("sound") && text.contains("声道, 二"))
        #expect(items.map(\.track) == [.audio, .text, .video])
        #expect(items.map(\.url.path) == ["/final/sound", "/final/zh.m3u8", "/final/video"])
        let media = """
            #EXTM3U
            #EXT-X-TARGETDURATION:4
            #EXT-X-MAP:URI="all.mp4",BYTERANGE="8@0"
            #EXTINF:4,
            #EXT-X-BYTERANGE:20@8
            all.mp4
            #EXTINF:4,
            #EXT-X-BYTERANGE:18
            all.mp4
            #EXT-X-ENDLIST
            """
        let child = try #require(items.last)
        var fragments = [HLSResource]()
        let video = try HLSManifest.rewrite(Data(media.utf8), parent: child, base: child.url) { item in
            fragments.append(item)
            return "/opaque/\(fragments.count)." + item.suffix
        }
        #expect(fragments.map(\.bytes) == [0..<8, 8..<28, 28..<46])
        #expect(!String(decoding: video, as: UTF8.self).contains("BYTERANGE"))
    }

    @Test func invalidOrUnapprovedMediaCannotEscape() throws {
        let url = try WebAddress.checked(root)
        let media = HLSResource(url)
        let tag = "#EXT-X-ALLOW-CACHE:NO"
        for manifest in [
            "<html>blocked</html>",
            vod.replacingOccurrences(of: tag, with: "#EXT-X-KEY:METHOD=AES-128,URI=\"key\""),
            vod.replacingOccurrences(of: tag, with: "#EXT-X-CONTENT-STEERING:SERVER-URI=\"external\""),
            vod.replacingOccurrences(of: tag, with: "#EXT-X-ALLOW-CACHE:NO,URI=\"extra\""),
            vod.replacingOccurrences(of: tag, with: "#EXT-X-MAP:URI=\"a\",URI=\"b\""),
            vod.replacingOccurrences(of: "2.ts", with: "//cdn.example.org/foreign"),
            vod.replacingOccurrences(of: "2.ts", with: "https://127.0.0.1/private"),
            vod.replacingOccurrences(of: "2.ts", with: "data:text/html,invalid"),
            vod.replacingOccurrences(of: "2.ts", with: "https://provider.example.org:80/2.ts"),
            vod.replacingOccurrences(of: "2.ts", with: "https://user@provider.example.org/2.ts"),
            vod.replacingOccurrences(of: "#EXT-X-ENDLIST", with: ""),
        ] {
            #expect(throws: PlaybackFailure.self) {
                try HLSManifest.rewrite(Data(manifest.utf8), parent: media, base: url) { _ in "/local" }
            }
        }
        let item = HLSResource(url, kind: .segment)
        #expect(throws: PlaybackFailure.self) { try HLSPayload.type(of: Data("<html>".utf8), for: item) }
        let route = try explicit()
        let other = try WebAddress.checked("https://cdn.example.org/media.m3u8")
        let token = PlaybackToken(showID: 2, episode: 3)
        #expect(throws: PlaybackFailure.self) {
            try HLSGrant.selected(page: url, media: other, rule: nil, snapshot: route.snapshot, token: token)
        }
    }

    @Test func onlyTheSelectedRulePageCanGrantCDNReferences() async throws {
        let json = #"""
            {"name":"Relay","baseURL":"https://provider.example.org/","referer":"https://provider.example.org/",
            "searchURL":"https://provider.example.org/search?q=@keyword","searchList":"//li","searchName":"//a",
            "searchResult":"//a","chapterRoads":"//ul","chapterResult":"//li/a","useWebview":true}
            """#
        let rule = try #require(SourceRule.importing(json).first)
        let page = rule.base.appending(path: "play/1")
        let token = PlaybackToken(showID: 3, episode: 1)
        let system = CatalogRouting()
        let cdn = try WebAddress.checked("https://master.example.org/entry.m3u8")
        let proxy = try explicit().snapshot
        let mp4 = cdn.deletingLastPathComponent().appending(path: "movie.MP4")
        #expect(try HLSGrant.canSkipProxyMP4(page: page, media: mp4, rule: rule, snapshot: proxy))
        #expect(try !HLSGrant.canSkipProxyMP4(page: page, media: mp4, rule: rule, snapshot: system.snapshot))
        #expect(throws: PlaybackFailure.self) {
            try HLSGrant.canSkipProxyMP4(page: cdn, media: mp4, rule: rule, snapshot: proxy)
        }
        #expect(throws: PlaybackFailure.self) {
            try HLSGrant.selected(page: page, media: mp4, rule: rule, snapshot: proxy, token: token)
        }
        let grant = try #require(
            try HLSGrant.selected(
                page: page, media: cdn, rule: rule, snapshot: system.snapshot, token: token, resumeAt: 4))
        let playlist = vod.replacingOccurrences(of: "2.ts", with: "https://segments.example.org/2.ts")
        let fixture = Fixture([
            "/entry.m3u8": .init(data: Data(playlist.utf8), status: 200),
            "/2.ts": .init(data: Data(), status: 302, location: "https://outside.example.org/other.ts"),
        ])
        let origin = HLSOrigin(grant: grant, routing: system, client: fixture)
        let (body, base) = try await origin.fetch(HLSResource(cdn))
        var rows = [HLSResource]()
        _ = try HLSManifest.rewrite(body, parent: HLSResource(cdn), base: base, grant: grant) { item in
            rows.append(item)
            return "/local"
        }
        #expect(rows.map(\.coversResume) == [false, true])
        let segment = try #require(rows.last)
        #expect(segment.url.host() == "segments.example.org" && !segment.siteContext)
        await #expect(throws: PlaybackFailure.self) { try await origin.fetch(segment) }
        let requests = fixture.requests.withLock { $0 }
        #expect(requests.count == 2)
        for request in requests {
            #expect(request.value(forHTTPHeaderField: "Referer") == rule.referrer)
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        }
        for raw in [
            "http://media.example.org/a", "https://localhost/a", "https://127.1/a", "https://192.168.1.1/a",
            "https://user@media.example.org/a", "https://media.example.org/a#part",
        ] {
            let unsafe = try #require(URL(string: raw))
            #expect(!grant.permits(unsafe))
            let invalid = vod.replacingOccurrences(of: "2.ts", with: raw)
            #expect(throws: PlaybackFailure.self) {
                try HLSManifest.rewrite(Data(invalid.utf8), parent: HLSResource(cdn), base: cdn, grant: grant) {
                    _ in "/local"
                }
            }
        }
    }

    @Test func unexpectedProxyOrRedirectStopsBeforeFurtherRequests() async throws {
        let route = try explicit()
        let media = HLSResource(try WebAddress.checked(root))
        for response in [
            HLSResponse(data: Data(vod.utf8), status: 200),
            HLSResponse(
                data: Data(), status: 302, location: "https://outside.example.org/asset", proxyObserved: true),
            HLSResponse(data: Data(), status: 403, proxyObserved: true),
        ] {
            let fixture = Fixture(["/entry.m3u8": response])
            let source = try origin(fixture, route: route)
            await #expect(throws: PlaybackFailure.self) { try await source.fetch(media) }
            #expect(fixture.requests.withLock { $0.count } == 1)
        }
    }

    @Test func oneTransientRetryOnlyAndRespectRetryAfter() async throws {
        for (delay, count) in [(nil as String?, 2), ("60", 1)] {
            let fixture = Fixture([
                "/entry.m3u8": .init(data: Data(), status: 503, retryAfter: delay, proxyObserved: true)
            ])
            let source = try origin(fixture, route: explicit())
            let item = try HLSResource(WebAddress.checked(root))
            do {
                _ = try await source.fetch(item)
                Issue.record("持续 503 不应返回清单")
            } catch let error as PlaybackFailure {
                #expect(error.stage == .manifest && error.reason.status == 503)
            }
            #expect(fixture.requests.withLock { $0.count } == count)
        }
    }

    @Test func loopbackServesRegisteredRangesAndRevokesOnEpochChange() async throws {
        let route = try explicit()
        var media = Data(repeating: 0, count: 188 * 4)
        for i in 0..<4 { media[i * 188] = 0x47 }
        let fixture = Fixture([
            "/entry.m3u8": .init(data: Data(), status: 302, location: "/final/list", proxyObserved: true),
            "/final/list": .init(data: Data(vod.utf8), status: 200, proxyObserved: true),
            "/final/tile.jpg": .init(data: media, status: 200, proxyObserved: true),
        ])
        let source = try origin(fixture, route: route)
        let relay = try await PlaybackRelay.open(origin: source)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForResource = 4
        let client = URLSession(configuration: config)
        defer { relay.stop(); client.invalidateAndCancel() }
        let entry = try #require(relay.localURL)
        #expect(entry.host() == "127.0.0.1" && entry.port != nil)
        let (body, metadata) = try await client.data(from: entry)
        let text = String(decoding: body, as: UTF8.self)
        #expect((metadata as? HTTPURLResponse)?.statusCode == 200)
        #expect(!text.contains("fixture") && !text.contains("ALLOW-CACHE") && text.contains("#EXT-X-DISCONTINUITY"))
        let part = try #require(text.split(separator: "\n").first { $0.hasPrefix("/") })
        let url = try #require(URL(string: String(part), relativeTo: entry)?.absoluteURL)
        var request = URLRequest(url: url)
        request.setValue("bytes=0-31", forHTTPHeaderField: "Range")
        request.setValue("local-only", forHTTPHeaderField: "X-Local")
        let old = route.snapshot
        route.setRuleMode(.ghProxy)
        route.setCatalogSources(try .init(mode: .preferMirror, address: "https://read.example.org/"))
        #expect(old.epoch != route.snapshot.epoch)
        #expect(old.transportEpoch == route.snapshot.transportEpoch)
        #expect(relay.localURL == entry)
        let (chunk, response) = try await client.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        #expect(chunk == Data(media.prefix(32)) && http.statusCode == 206 && http.mimeType == "video/mp2t")
        #expect(http.value(forHTTPHeaderField: "Content-Range") == "bytes 0-31/752")
        let unknown = entry.deletingLastPathComponent().appendingPathComponent("unregistered.ts")
        let (_, rejected) = try await client.data(from: unknown)
        #expect((rejected as? HTTPURLResponse)?.statusCode == 404)
        let upstream = fixture.requests.withLock { $0 }
        #expect(upstream.count == 3 && upstream.last?.value(forHTTPHeaderField: "X-Local") == nil)
        #expect(upstream.last?.value(forHTTPHeaderField: "Range") == nil)
        route.resetHealth()
        #expect(relay.localURL == nil)
        await #expect(throws: (any Error).self) { try await client.data(from: entry) }
        relay.stop()
        #expect(fixture.stopped.withLock { $0 })
        #expect(fixture.requests.withLock { $0.count } == 3)
    }

    @Test func seekingSharesOnlyTheRegisteredFragmentWhileItIsLoading() async throws {
        let clock = NetworkTestClock()
        var media = Data(repeating: 0, count: 188 * 4)
        for i in 0..<4 { media[i * 188] = 0x47 }
        media[751] = 42
        let segment = HLSResponse(data: media, status: 200, proxyObserved: true)
        let fixture = Fixture([
            "/entry.m3u8": .init(data: Data(vod.utf8), status: 200, proxyObserved: true),
            "/tile.jpg": segment, "/2.ts": segment,
        ], delayingSegmentsWith: clock)
        let registry = HLSRegistry(origin: try origin(fixture, route: explicit()))
        func request(_ path: String, range: String = "") throws -> HLSLocalRequest {
            let header = "GET \(path) HTTP/1.1\r\nHost: 127.0.0.1:12345\r\n\(range)\r\n"
            return try HLSLocalRequest(Data(header.utf8), port: 12345)
        }
        let playlist = try await registry.respond(request(registry.rootPath))
        let paths = String(decoding: playlist, as: UTF8.self).split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("/") }.map(String.init)
        try #require(paths.count == 2)
        let original = try request(paths[0])
        let head = try request(paths[0], range: "Range: bytes=0-31\r\n")
        let tail = try request(paths[0], range: "Range: bytes=-16\r\n")
        let buffered = Task { try await registry.respond(original) }
        try await eventually { clock.pending == 1 }
        let first = Task { try await registry.respond(head) }
        let last = Task { try await registry.respond(tail) }
        try await eventually { await registry.readerCount == 3 }
        buffered.cancel()
        await #expect(throws: CancellationError.self) { try await buffered.value }
        #expect(clock.pending == 1)
        clock.advance(.seconds(1))
        #expect(try await first.value == head.response(media, type: "video/mp2t"))
        #expect(try await last.value == tail.response(media, type: "video/mp2t"))
        #expect(fixture.requests.withLock { $0.compactMap { $0.url?.path } } == ["/entry.m3u8", "/tile.jpg"])

        let other = try request(paths[1])
        let skipped = Task { try await registry.respond(other) }
        try await eventually { clock.pending == 1 }
        skipped.cancel()
        await #expect(throws: CancellationError.self) { try await skipped.value }
        try await eventually { clock.pending == 0 }
        #expect(await registry.readerCount == 0)

        let pending = (0..<2).map { _ in Task { try await registry.respond(other) } }
        try await eventually { await registry.readerCount == 2 && clock.pending == 1 }
        await registry.stop()
        for reader in pending {
            await #expect(throws: CancellationError.self) { try await reader.value }
        }
        try await eventually { clock.pending == 0 }
    }

    @Test func requestGrammarOnlyAllowsLocalReads() throws {
        func parse(_ path: String, host: String = "127.0.0.1:12345", headers: String = "") throws -> HLSLocalRequest
        {
            try HLSLocalRequest(Data("\(path) HTTP/1.1\r\nHost: \(host)\r\n\(headers)\r\n".utf8), port: 12345)
        }
        #expect(throws: HLSLocalRequest.Invalid.self) { try parse("POST /a") }
        #expect(throws: HLSLocalRequest.Invalid.self) { try parse("GET /a?url=external") }
        #expect(throws: HLSLocalRequest.Invalid.self) { try parse("GET /a", host: "localhost:12345") }
        #expect(throws: HLSLocalRequest.Invalid.self) { try parse("GET /a", headers: "Range: bytes=0-3,6-7\r\n") }
        let head = try parse("HEAD /a", headers: "Range: bytes=-2\r\n")
        let response = try head.response(Data("abc".utf8), type: "video/mp4")
        let raw = String(decoding: response, as: UTF8.self)
        #expect(raw.contains("Content-Length: 2") && raw.hasSuffix("\r\n\r\n"))
    }
}
