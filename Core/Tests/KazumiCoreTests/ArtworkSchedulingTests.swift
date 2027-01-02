import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import KazumiCore

private actor ArtworkFixture {
    private(set) var requests: [URLRequest] = []
    private(set) var routes: [CatalogRoute] = []
    private var pending: [Int: CheckedContinuation<HTTPPayload, Error>] = [:]
    var active: Int { pending.count }
    private(set) var peak = 0

    func fetch(_ request: URLRequest, _ snapshot: NetworkSnapshot) async throws -> HTTPPayload {
        routes.append(snapshot.route)
        let index = requests.count
        requests.append(request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[index] = continuation
                peak = max(peak, pending.count)
            }
        } onCancel: {
            Task { await self.resolve(index, .failure(CancellationError())) }
        }
    }

    func resolve(_ index: Int, _ response: Result<HTTPPayload, Error>) {
        pending.removeValue(forKey: index)?.resume(with: response)
    }

    func reply(_ index: Int, body: String = "decoded") {
        resolve(index, .success(HTTPPayload(data: Data(body.utf8), cacheControl: "max-age=120")))
    }
}

@Suite struct ArtworkSchedulingTests {
    private let fixture = ArtworkFixture()
    private let gate = RequestGate(slots: 6)
    private let clock = NetworkTestClock()
    private let router = CatalogRouting()
    private let host = "lain.bgm.tv"
    private let scheduler: ArtworkRequestScheduler
    private let http: HTTPClient

    init() {
        let f = fixture
        let client = HTTPClient(
            routing: router, clock: clock.clock,
            transport: { request, snapshot in try await f.fetch(request, snapshot) })
        http = client
        let timer = clock
        let base = timer.now
        let date = Date()
        scheduler = ArtworkRequestScheduler(
            http: client, gate: gate, clock: timer.clock,
            now: { date.addingTimeInterval((timer.now - base) / .seconds(1)) })
    }

    private func start(
        _ id: Int = 1, automatic: Bool = true, lowPower: Bool = false
    ) -> Task<LoadedArtwork<Int>, Error> {
        Task {
            let url = try WebAddress.checked("https://lain.bgm.tv/pic/cover/m/ab/cd/\(id)_test.jpg")
            return try await scheduler.load(url, allowAcceleration: automatic, lowPower: lowPower) {
                $0 == Data("decoded".utf8) ? id : nil
            }
        }
    }

    @Test func delayedHedgeChoosesDecodedResponseAndCachedDisplayDoesNotResetMemory() async throws {
        router.observe(.init(status: .satisfied, interfaces: [.wifi]))
        let attempt = start()
        try await eventually { await fixture.requests.count == 1 && clock.pending == 2 }
        clock.advance(.milliseconds(599))
        #expect(await fixture.requests.count == 1)
        clock.advance(.milliseconds(1))
        try await eventually { await fixture.requests.count == 2 }
        await fixture.reply(1)
        let winner = try await attempt.value
        #expect(winner.source == .accelerator)
        #expect(winner.image == 1 && winner.validUntil != nil)
        try await eventually { await fixture.active == 0 }
        let url = try WebAddress.checked("https://lain.bgm.tv/pic/cover/m/ab/cd/1_test.jpg")
        let cached = try await scheduler.load(url, allowAcceleration: true, cached: 2) { _ in nil }
        #expect(cached.source == .cache && cached.image == 2 && cached.validUntil == nil)
        let key = EndpointHealth.Key(router.snapshot, .artwork, host)
        #expect(await http.executor.health.success(key) == nil)
        let next = start()
        try await eventually { await fixture.requests.count == 3 }
        #expect(await fixture.requests.last?.url?.host == "wsrv.nl")
        await fixture.reply(2)
        _ = try await next.value
        router.observe(.init(status: .satisfied, interfaces: [.wifi]))
        router.observe(.init(status: .satisfied, interfaces: [.cellular]))
        let changed = start()
        try await eventually { await fixture.requests.count == 4 }
        #expect(await fixture.requests.last?.url?.host == host)
        await fixture.reply(3)
        _ = try await changed.value
    }

    @Test func validationAndConstrainedPathsAreSerialAndHaveAHardDeadline() async throws {
        router.observe(.init(status: .satisfied, interfaces: [.wifi], constrained: true))
        let task = start()
        try await eventually { await fixture.requests.count == 1 && clock.pending == 1 }
        clock.advance(.seconds(1))
        #expect(await fixture.requests.count == 1)
        await fixture.reply(0, body: "<html>login</html>")
        try await eventually { await fixture.requests.count == 2 && clock.pending == 1 }
        #expect(await fixture.peak == 1)
        clock.advance(.seconds(7))
        await #expect(throws: NetworkFailure(.connect)) { try await task.value }
        try await eventually { await fixture.active == 0 }
        #expect(await http.executor.health.success(.init(router.snapshot, .artwork, host)) == nil)
    }

    @Test func twoFailuresAfterSuccessOpenCircuitEvenAfterACacheHit() async throws {
        let first = start(1, automatic: false)
        try await eventually { await fixture.requests.count == 1 }
        await fixture.reply(0)
        _ = try await first.value
        for i in 1...2 {
            let attempt = start(i + 1, automatic: false)
            try await eventually { await fixture.requests.count == i + 1 }
            await fixture.resolve(i, .failure(URLError(.timedOut)))
            await #expect(throws: NetworkFailure(.connect)) { try await attempt.value }
        }
        let url = try WebAddress.checked("https://lain.bgm.tv/pic/cover/m/ab/cd/1.jpg")
        _ = try await scheduler.load(url, allowAcceleration: true, cached: 1) { _ in nil }
        let task = start(4)
        try await eventually { await fixture.requests.count == 4 }
        #expect(await fixture.requests.last?.url?.host == "wsrv.nl")
        await fixture.reply(3)
        _ = try await task.value
    }

    @Test func saturatedOriginsStillLeaveRoomForAutomaticHedges() async throws {
        router.observe(.init(status: .satisfied, interfaces: [.wifi]))
        let jobs = (1...6).map { start($0) }
        defer { for job in jobs { job.cancel() } }
        try await eventually { await fixture.active >= 4 && clock.pending == 12 }
        clock.advance(.milliseconds(600))
        try await eventually { await fixture.requests.contains { $0.url?.host == "wsrv.nl" } }
        var answered = Set<Int>()
        while answered.count < jobs.count {
            let seen = answered
            try await eventually {
                await fixture.requests.enumerated().contains {
                    $0.element.url?.host == "wsrv.nl" && !seen.contains($0.offset)
                }
            }
            for (index, request) in await fixture.requests.enumerated()
                where request.url?.host == "wsrv.nl" && answered.insert(index).inserted {
                await fixture.reply(index)
            }
        }
        for job in jobs { #expect(try await job.value.source == .accelerator) }
        try await eventually { await fixture.active == 0 }
        #expect(await fixture.peak <= 6)
    }

    @Test func sixGlobalSlotsIncludeCancelledAndQueuedLoads() async throws {
        let work = (1...9).map { start($0, automatic: false) }
        try await eventually { await gate.waiting == 3 }
        try await eventually { await fixture.active == 6 }
        #expect(await fixture.peak == 6)
        await fixture.reply(0)
        try await eventually { await fixture.requests.count == 7 }
        for job in work { job.cancel() }
        for job in work { _ = await job.result }
        try await eventually { await gate.waiting == 0 }
        try await eventually { await fixture.active == 0 }
        let next = start(10, automatic: false)
        try await eventually { await fixture.active == 1 }
        let last = await fixture.requests.count - 1
        await fixture.reply(last)
        #expect(try await next.value.image == 10)
        #expect(await fixture.peak == 6)
    }

    @Test func queuedTimeoutDoesNotTripTheOriginCircuit() async throws {
        let busy = RequestGate(slots: 1)
        let scheduler = ArtworkRequestScheduler(http: http, gate: busy, clock: clock.clock)
        let blocker = Task {
            try await busy.perform {
                try await clock.clock.sleep(clock.now + .seconds(40))
            }
        }
        try await eventually { clock.pending == 1 }
        let url = try WebAddress.checked("https://lain.bgm.tv/pic/cover/m/ab/cd/4.jpg")
        for _ in 0..<2 {
            let queued = Task { try await scheduler.load(url, allowAcceleration: false) { _ in 42 } }
            try await eventually { await busy.waiting == 1 && clock.pending == 2 }
            clock.advance(.seconds(8))
            await #expect(throws: NetworkFailure(.connect)) { try await queued.value }
            try await eventually { await busy.waiting == 0 }
        }
        blocker.cancel()
        _ = await blocker.result
        #expect(await fixture.requests.isEmpty)
        #expect(
            try await http.executor.health.acquire(.init(router.snapshot, .artwork, host), service: .artwork) != nil
        )
    }

    @Test func imageIORejectsHTMLThenDecodesTheAlternateThumbnail() async throws {
        let context = try #require(
            CGContext(
                data: nil, width: 12, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 12, height: 8))
        let encoded = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(
                encoded, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        let url = try WebAddress.checked("https://lain.bgm.tv/pic/cover/m/ab/cd/42_test.png")
        let load = Task {
            try await scheduler.load(url, allowAcceleration: true, lowPower: false) { data -> CGSize? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                    let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                        source, 0,
                        [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceThumbnailMaxPixelSize: 6,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceShouldCacheImmediately: true,
                        ] as CFDictionary)
                else { return nil }
                return CGSize(width: thumbnail.width, height: thumbnail.height)
            }
        }
        defer { load.cancel() }
        try await eventually { await fixture.requests.count == 1 }
        await fixture.reply(0, body: "<html>unavailable</html>")
        try await eventually { await fixture.requests.count == 2 }
        let requests = await fixture.requests
        #expect(requests.map { $0.url?.host } == [host, "wsrv.nl"])
        await fixture.resolve(1, .success(HTTPPayload(data: encoded as Data)))
        let result = try await load.value
        #expect(result.source == .accelerator)
        #expect(result.image == CGSize(width: 6, height: 4))
        let health = http.executor.health
        #expect(await health.success(.init(router.snapshot, .artwork, host)) == nil)
        #expect(await health.success(.init(router.snapshot, .artwork, "wsrv.nl")) != nil)
    }

    @Test func relayPreferenceSurvivesOriginSuccessButCannotOverrideConsent() async throws {
        let url = try WebAddress.checked("https://lain.bgm.tv/pic/cover/m/ab/cd/1_test.jpg")
        for (index, pair) in [(false, ArtworkPreference.relay), (true, .original), (true, .relay)].enumerated() {
            let task = Task {
                try await scheduler.load(url, allowAcceleration: pair.0, preference: pair.1, lowPower: true) { _ in
                    1
                }
            }
            try await eventually { await fixture.requests.count == index + 1 }
            let request = try #require(await fixture.requests.last)
            #expect(request.url?.host == (index == 2 ? "wsrv.nl" : host))
            #expect(request.value(forHTTPHeaderField: "Accept") == "image/*")
            await fixture.reply(index)
            _ = try await task.value
            clock.advance(.seconds(1))
        }
    }

    @Test func canonicalAPIImagesAcceptOnlyOneMatchingPublicRedirect() async throws {
        for (index, pair) in [("subjects", "cover"), ("persons", "mono"), ("characters", "crt")].enumerated() {
            let url = try WebAddress.checked("https://api.bgm.tv/v0/\(pair.0)/42/image?type=medium")
            let task = Task {
                try await scheduler.load(url, allowAcceleration: false) { _ in 1 }
            }
            try await eventually { await fixture.requests.count == index + 1 }
            let source = try #require(await fixture.requests.last)
            #expect(source.url == url)
            #expect(source.value(forHTTPHeaderField: "Accept") == "image/*")
            let target = "https://lain.bgm.tv/pic/\(pair.1)/m/ab/cd/42_safe.jpg"
            var proposed = URLRequest(url: try WebAddress.checked(target))
            proposed.setValue("private", forHTTPHeaderField: "Cookie")
            let clean = try #require(SafeRedirects.redirect(source, to: proposed, scope: .init(managed: .artwork)))
            #expect(clean.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(clean.value(forHTTPHeaderField: "Accept") == "image/*")
            #expect(SafeRedirects.redirect(clean, to: proposed, scope: .init(managed: .artwork)) == nil)
            for bad in [
                target + "?token=example", target.replacingOccurrences(of: "42_", with: "420_"),
                target.replacingOccurrences(of: "lain.bgm.tv", with: "other.example"),
            ] {
                let wrong = URLRequest(url: try WebAddress.checked(bad))
                #expect(SafeRedirects.redirect(source, to: wrong, scope: .init(managed: .artwork)) == nil)
            }
            var signed = source
            signed.setValue("private", forHTTPHeaderField: "X-Signature")
            #expect(SafeRedirects.redirect(signed, to: proposed, scope: .init(managed: .artwork)) == nil)
            await fixture.reply(index)
            #expect(try await task.value.source == .original)
        }
    }

    @Test func noForwardingOfPrivateOrUnknownPathsAndProxyFailureIsTerminal() async throws {
        for name in [
            "https://example.org/pic/cover/m/ab/cd/1.jpg",
            "https://lain.bgm.tv/pic/cover/m/ab/cd/1.jpg?token=example",
            "https://lain.bgm.tv/pic/cover/m/ab/cd/private.jpg",
        ] {
            let url = try WebAddress.checked(name)
            await #expect(throws: NetworkFailure(.policy)) {
                try await scheduler.load(url, allowAcceleration: true) { _ in 1 }
            }
        }
        router.select(.invalid)
        await #expect(throws: NetworkFailure(.policy, proxy: true)) { try await start().value }
        #expect(await fixture.requests.isEmpty)
    }

    @Test func unclassifiedPicturesAreOriginalOnlyAndDoNotAuthorizeRedirects() async throws {
        let urls = try [
            "https://image.tmdb.org/t/p/w300/fixture.jpg",
            "https://lain.bgm.tv/pic/cover/l/0.png",
            "https://catalog.example.org/next.png",
            "https://lain.bgm.tv/pic/cover/m/ab/cd/1.jpg?token=example",
        ].map { try WebAddress.checked($0) }
        for (index, url) in urls.enumerated() {
            #expect(PublicImageID(url) == nil)
            let work = Task {
                try await scheduler.load(url, allowAcceleration: false, preference: .relay) { _ in 1 }
            }
            try await eventually { await fixture.requests.count == index + 1 && clock.pending == 1 }
            let request = try #require(await fixture.requests.last)
            #expect(request.url == url)
            #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
            #expect(request.value(forHTTPHeaderField: "Accept") == "image/*")
            let destination = URLRequest(url: urls[(index + 1) % urls.count])
            #expect(SafeRedirects.redirect(request, to: destination, scope: .init(managed: .unknown)) == nil)
            clock.advance(.seconds(1))
            await fixture.reply(index)
            #expect(try await work.value.source == .original)
        }
        for blocked in [
            "http://image.tmdb.org/p.jpg", "https://fixture@catalog.example.org/p.jpg",
            "https://wsrv.nl/?url=example", "https://wSrv.NL./?url=example", "https://localhost/p.jpg",
        ] {
            let url = try #require(URL(string: blocked))
            await #expect(throws: NetworkFailure(.policy)) {
                try await scheduler.load(url, allowAcceleration: false) { _ in 1 }
            }
        }
        #expect(await fixture.requests.count == urls.count)
        #expect(await http.executor.health.success(.init(router.snapshot, .artwork, host)) == nil)
    }

    @Test func originalOnlyReadsCannotEscapeTheProxyOrJoinAnEarlierEpoch() async throws {
        let proxy = try CatalogProxy(kind: .https, host: "proxy.example.org", port: 8888)
        let url = try WebAddress.checked("https://image.tmdb.org/t/p/w300/fixture.jpg")
        let previous = router.snapshot.epoch
        router.select(.proxy(proxy))
        let epoch = router.snapshot.epoch
        await #expect(throws: CancellationError.self) {
            try await scheduler.load(url, allowAcceleration: false, epoch: previous) { _ in 1 }
        }
        await #expect(throws: CancellationError.self) {
            try await scheduler.load(url, allowAcceleration: false, cached: 1, epoch: previous) { _ in 1 }
        }
        let work = Task {
            try await scheduler.load(url, allowAcceleration: false, epoch: epoch) { _ in 1 }
        }
        try await eventually { await fixture.active == 1 }
        router.select(.invalid)
        await #expect(throws: CancellationError.self) { try await work.value }
        try await eventually { await fixture.active == 0 }
        await #expect(throws: NetworkFailure(.policy, proxy: true)) {
            try await scheduler.load(url, allowAcceleration: false) { _ in 1 }
        }
        router.select(.proxy(proxy))
        let next = Task { try await scheduler.load(url, allowAcceleration: false) { _ in 1 } }
        try await eventually { await fixture.requests.count == 2 && clock.pending == 1 }
        clock.advance(.seconds(8))
        await #expect(throws: NetworkFailure(.connect, proxy: true)) { try await next.value }
        try await eventually { await fixture.active == 0 }
        #expect(await fixture.routes == [.proxy(proxy), .proxy(proxy)])
    }

    @Test func originalProviderThrottlingDoesNotSuppressBangumiOrPermitMirrorRetry() async throws {
        let url = try WebAddress.checked("https://image.tmdb.org/t/p/w300/fixture.jpg")
        let work = Task { try await scheduler.load(url, allowAcceleration: false) { _ in 1 } }
        try await eventually { await fixture.active == 1 }
        let failure = NetworkFailure.http(429, retryAfter: "60")
        await fixture.resolve(0, .failure(failure))
        await #expect(throws: failure) { try await work.value }
        await #expect(throws: failure) {
            try await scheduler.load(url, allowAcceleration: false) { _ in 1 }
        }
        let first = start(3)
        try await eventually { await fixture.requests.count == 2 }
        #expect(await fixture.requests.last?.url?.host == host)
        await fixture.reply(1)
        #expect(try await first.value.source == .original)
    }

    @Test func decodedPublicImageSurvivesHandoverOfflineWithoutRefreshingHealthOrExpiry() async throws {
        let url = try WebAddress.checked("https://lain.bgm.tv/pic/cover/m/ab/cd/5.jpg")
        let cache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 0, directory: nil)
        let request = ArtworkRequestScheduler.imageRequest(url)
        let online = Task {
            try await scheduler.load(url, allowAcceleration: false, responseCache: cache) { _ in 5 }
        }
        try await eventually { await fixture.active == 1 }
        await fixture.reply(0)
        let loaded = try await online.value
        #expect(loaded.source == .original)
        #expect(cache.cachedResponse(for: request) == nil)
        loaded.storeResponse()
        #expect(cache.cachedResponse(for: request)?.data == Data("decoded".utf8))
        router.observe(.init(status: .unsatisfied, interfaces: []))
        clock.advance(.seconds(119))
        let saved = try await scheduler.load(url, allowAcceleration: false, responseCache: cache) {
            $0 == Data("decoded".utf8) ? 5 : nil
        }
        #expect(saved.source == .cache && saved.image == 5)
        #expect(saved.validUntil == loaded.validUntil)
        saved.storeResponse()
        #expect(await http.executor.health.success(.init(router.snapshot, .artwork, host)) == nil)
        clock.advance(.seconds(2))
        await #expect(throws: NetworkFailure(.offline)) {
            try await scheduler.load(url, allowAcceleration: false, responseCache: cache) { _ in 5 }
        }
        #expect(await fixture.requests.count == 1)
    }

    @Test func offlineDetailReusesOnlyTheSameCoverRevisionAndKeepsTheDeadline() async throws {
        let thumbnail = try WebAddress.checked("https://lain.bgm.tv/r/400/pic/cover/l/ab/cd/5_first.jpg")
        let detail = try WebAddress.checked("https://lain.bgm.tv/pic/cover/l/ab/cd/5_first.jpg")
        let changed = try WebAddress.checked("https://lain.bgm.tv/pic/cover/l/ab/cd/5_next.jpg")
        let cache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 0, directory: nil)
        let online = Task {
            try await scheduler.load(thumbnail, allowAcceleration: false, responseCache: cache) { _ in 5 }
        }
        try await eventually { await fixture.active == 1 }
        await fixture.reply(0)
        let original = try await online.value
        original.storeResponse()
        router.setCatalogEnabled(false)
        let saved = try await scheduler.load(detail, allowAcceleration: false, responseCache: cache) {
            $0 == Data("decoded".utf8) ? 5 : nil
        }
        #expect(saved.source == .cachedVariant && saved.image == 5)
        #expect(saved.validUntil == original.validUntil)
        saved.storeResponse()
        #expect(cache.cachedResponse(for: ArtworkRequestScheduler.imageRequest(detail)) == nil)
        await #expect(throws: NetworkFailure(.policy)) {
            try await scheduler.load(changed, allowAcceleration: false, responseCache: cache) { _ in 1 }
        }
        clock.advance(.seconds(121))
        await #expect(throws: NetworkFailure(.policy)) {
            try await scheduler.load(detail, allowAcceleration: false, responseCache: cache) { _ in 1 }
        }
        #expect(await fixture.requests.count == 1)
    }

    @Test func thumbnailRescuesConnectionFailureButNeverHidesProxyFailureOrReportsSuccess() async throws {
        let thumbnail = try WebAddress.checked("https://lain.bgm.tv/r/400/pic/cover/l/ab/cd/6_stamp.jpg")
        let detail = try WebAddress.checked("https://lain.bgm.tv/pic/cover/l/ab/cd/6_stamp.jpg")
        let cache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 0, directory: nil)
        let start = Date().addingTimeInterval(-2)
        ArtworkResponse(url: thumbnail, bytes: Data([6]), start: start, expiry: start.addingTimeInterval(120))
            .store(in: cache, now: Date())
        func open() -> Task<LoadedArtwork<Int>, Error> {
            Task {
                try await scheduler.load(
                    detail, allowAcceleration: false, lowPower: false, responseCache: cache
                ) { data in data == Data([6]) ? 6 : nil }
            }
        }
        router.observe(.init(status: .satisfied, interfaces: [.wifi]))
        let failed = open()
        try await eventually { await fixture.active == 1 && clock.pending == 1 }
        clock.advance(.seconds(8))
        let saved = try await failed.value
        #expect(saved.source == .cachedVariant && saved.image == 6)
        #expect(await http.executor.health.success(.init(router.snapshot, .artwork, host)) == nil)
        router.select(.proxy(try CatalogProxy(kind: .https, host: "proxy.example.org", port: 8888)))
        let viaProxy = open()
        try await eventually { await fixture.requests.count == 2 }
        await fixture.resolve(1, .failure(URLError(.cannotConnectToHost)))
        await #expect(throws: NetworkFailure(.connect, proxy: true)) { try await viaProxy.value }
        #expect(await fixture.requests.map(\.url) == [detail, detail])
    }

    @Test func cachedAcceleratorIsInvisibleWithPermissionOffOrOriginalOnly() async throws {
        let url = try WebAddress.checked("https://lain.bgm.tv/pic/cover/m/ab/cd/7.jpg")
        let cache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 0, directory: nil)
        let online = Task {
            try await scheduler.load(
                url, allowAcceleration: true, preference: .relay, lowPower: true, responseCache: cache
            ) { _ in 7 }
        }
        try await eventually { await fixture.active == 1 }
        #expect(await fixture.requests.first?.url?.host == "wsrv.nl")
        await fixture.reply(0)
        try await online.value.storeResponse()
        router.observe(.init(status: .unsatisfied, interfaces: []))
        for (allow, choice) in [(true, ArtworkPreference.original), (false, .automatic), (false, .relay)] {
            await #expect(throws: NetworkFailure(.offline)) {
                try await scheduler.load(
                    url, allowAcceleration: allow, preference: choice, responseCache: cache
                ) { _ in 7 }
            }
        }
        let hit = try await scheduler.load(url, allowAcceleration: true, responseCache: cache) { _ in 7 }
        #expect(hit.source == .cache && hit.image == 7)
        #expect(await fixture.requests.count == 1)
    }

    @Test func cachePublicationExcludesRejectedResponsesPrivateOriginalsAndOldEpochs() async throws {
        let cache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 0, directory: nil)
        let publicURL = try WebAddress.checked("https://lain.bgm.tv/pic/cover/m/ab/cd/8.jpg")
        let unknown = try WebAddress.checked("https://catalog.example.org/p.png?token=example")
        for (index, directive) in ["no-store", "private", "max-age=0", "max-age=600", "max-age=900"].enumerated() {
            let url = index == 3 ? unknown : publicURL
            let work = Task {
                try await scheduler.load(url, allowAcceleration: false, responseCache: cache) { _ in 8 }
            }
            try await eventually { await fixture.requests.count == index + 1 }
            let payload = HTTPPayload(data: Data([8]), cacheControl: directive)
            await fixture.resolve(index, .success(payload))
            let value = try await work.value
            if index == 4 { router.resetHealth() }
            value.storeResponse()
            #expect(cache.cachedResponse(for: ArtworkRequestScheduler.imageRequest(url)) == nil)
        }
    }

    @Test func cancelledCacheDecodeNeverStartsACandidate() async throws {
        let url = try WebAddress.checked("https://lain.bgm.tv/pic/cover/m/ab/cd/91.jpg")
        let cache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 0, directory: nil)
        let start = Date().addingTimeInterval(-5)
        let entry = ArtworkResponse(
            url: url, bytes: Data([1]), start: start, expiry: start.addingTimeInterval(60))
        entry.store(in: cache, now: start)
        router.observe(.init(status: .unsatisfied, interfaces: []))
        await #expect(throws: CancellationError.self) {
            try await scheduler.load(url, allowAcceleration: true, responseCache: cache) { _ -> Int? in
                throw URLError(.cancelled)
            }
        }
        #expect(await fixture.requests.isEmpty)
    }

    @Test func legacyResponsesNeedValidDatesAndDecodedBytesWithinSevenDays() async throws {
        let cache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 0, directory: nil)
        let url = try WebAddress.checked("https://lain.bgm.tv/pic/cover/m/ab/cd/6.jpg")
        let request = ArtworkRequestScheduler.imageRequest(url)
        let date = "Thu, 01 Jan 1970 00:00:10 GMT"
        let origin = Date(timeIntervalSince1970: 10)
        func seed(_ headers: [String: String]) throws {
            let response = try #require(
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers))
            let cached = CachedURLResponse(response: response, data: Data("<html>".utf8))
            cache.storeCachedResponse(cached, for: request)
        }
        try seed([:])
        #expect(ArtworkResponse.read(url, in: cache, now: origin) == nil)
        try seed(["Date": date, "Cache-Control": "private"])
        #expect(ArtworkResponse.read(url, in: cache, now: origin) == nil)
        try seed(["Date": date, "Cache-Control": "max-age=30", "Age": "10"])
        #expect(ArtworkResponse.read(url, in: cache, now: origin.addingTimeInterval(21)) == nil)
        try seed(["Date": date, "Cache-Control": "max-age=864000"])
        #expect(ArtworkResponse.read(url, in: cache, now: origin.addingTimeInterval(7 * 86400)) == nil)
        #expect(ArtworkResponse.read(url, in: cache, now: origin)?.expiry == origin.addingTimeInterval(7 * 86400))
        let loader = ArtworkRequestScheduler(http: http, gate: gate, clock: clock.clock, now: { origin })
        let task = Task {
            try await loader.load(url, allowAcceleration: false, responseCache: cache) {
                $0 == Data("decoded".utf8) ? 6 : nil
            }
        }
        try await eventually { await fixture.active == 1 }
        #expect(await http.executor.health.success(.init(router.snapshot, .artwork, host)) == nil)
        await fixture.reply(0)
        let loaded = try await task.value
        #expect(loaded.source == .original && loaded.image == 6)
        loaded.storeResponse()
        #expect(cache.cachedResponse(for: request)?.data == Data("decoded".utf8))
    }
}
