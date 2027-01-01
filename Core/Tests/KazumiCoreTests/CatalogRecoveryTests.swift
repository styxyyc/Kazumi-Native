import Foundation
import Testing
@testable import KazumiCore

private actor CatalogServer {
    typealias Reply = Result<String, NetworkFailure>
    private var replies: [Reply]
    private let clock: NetworkTestClock?
    private let advance: [Duration]
    private(set) var calls: [URLRequest] = []

    init(_ replies: [Reply], clock: NetworkTestClock? = nil, advance: [Duration] = []) {
        self.replies = replies
        self.clock = clock
        self.advance = advance
    }

    func send(_ request: URLRequest, _ snapshot: NetworkSnapshot) throws -> HTTPPayload {
        let index = calls.count
        calls.append(request)
        if advance.indices.contains(index) { clock?.advance(advance[index]) }
        guard !replies.isEmpty else { throw NetworkFailure(.policy) }
        let reply = try replies.removeFirst().get()
        return HTTPPayload(data: Data(reply.utf8), cacheControl: "max-age=60")
    }

    nonisolated func api(clock: NetworkTestClock? = nil, route: CatalogRoute = .system) -> Bangumi {
        let router = CatalogRouting(route)
        router.setCatalogSources(PublicCatalogSources().originalOnly)
        let timer = clock?.clock ?? NetworkClock()
        let http = HTTPClient(routing: router, clock: timer, transport: { try await self.send($0, $1) })
        return Bangumi(
            http: http, operation: CatalogOperation(routing: router, budget: .init(.seconds(8), clock: timer)))
    }
}

@Suite struct CatalogRecoveryTests {
    #if canImport(KazumiECH)
    @Test func echRespectsOriginProxyAndPrivacyBoundaries() throws {
        let routing = CatalogRouting()
        let api = Bangumi()
        let request = try api.request("/calendar")
        #expect(CatalogECH.eligible(request, snapshot: routing.snapshot))
        let cover = try WebAddress.checked("https://lain.bgm.tv/pic/cover/l/ab/cd/42_test.jpg")
        #expect(CatalogECH.eligible(URLRequest(url: cover), snapshot: routing.snapshot))
        let unknown = try WebAddress.checked("https://lain.bgm.tv/private/file")
        #expect(!CatalogECH.eligible(URLRequest(url: unknown), snapshot: routing.snapshot))
        let account = try api.request("/v0/me", token: "fixture")
        #expect(!CatalogECH.eligible(account, snapshot: routing.snapshot))
        #expect(!CatalogECH.eligible(try api.request("/v0/me"), snapshot: routing.snapshot))
        let params = ["limit":"24", "offset":"0"]
        let trending = try api.request("/v0/search/subjects", parameters: params, body: SearchOptions(sort: .heat).body)
        #expect(CatalogECH.eligible(trending, snapshot: routing.snapshot))
        let typed = try api.request("/v0/search/subjects", parameters: params, body: SearchOptions("fixture").body)
        #expect(!CatalogECH.eligible(typed, snapshot: routing.snapshot))
        let mirror = try #require(PublicCatalogPolicy.candidates(for: request, category: .publicCatalog).last)
        #expect(!CatalogECH.eligible(mirror, snapshot: routing.snapshot))
        routing.setCatalogSources(PublicCatalogSources().originalOnly)
        #expect(!CatalogECH.eligible(request, snapshot: routing.snapshot))
        routing.setCatalogSources(.init())
        routing.select(.proxy(try CatalogProxy(kind: .http, host: "proxy.example.org", port: 8080)))
        #expect(!CatalogECH.eligible(request, snapshot: routing.snapshot))
        routing.select(.invalid)
        #expect(!CatalogECH.eligible(request, snapshot: routing.snapshot))
    }
    #endif

    @Test func automaticCatalogRecoversUsingTheMatchingPublicHost() async throws {
        let server = CatalogServer([.failure(.init(.connect)), .success(#"{"id":42,"name":"条目"}"#)])
        let api = Bangumi(http: HTTPClient(routing: CatalogRouting()) { try await server.send($0, $1) })
        #expect(try await api.detail(42).id == 42)
        #expect(await server.calls.map(\.url?.host) == ["api.bgm.tv", "api.agm.lat"])
        let next = try api.request("/p1/trending/subjects", parameters: ["limit": "24"], next: true)
        let requests = try PublicCatalogPolicy.candidates(for: next, category: .publicCatalog)
        #expect(requests.last?.url?.absoluteString == "https://next.agm.lat/p1/trending/subjects?limit=24")
        let cover = "https://lain.agm.lat/r/400/pic/cover/l/ab/cd/42_test.jpg"
        #expect(Show.picture(cover)?.host == "lain.bgm.tv")
        #expect(Show.picture(cover + "?token=sample") == nil)
        let preferred = try PublicCatalogSources(mode: .preferMirror, address: "")
        let prioritized = try PublicCatalogPolicy.candidates(for: next, category: .publicCatalog, sources: preferred)
        #expect(prioritized == Array(requests.reversed()))
        let search = try api.request("/search/subject/private")
        #expect(try PublicCatalogPolicy.candidates(for: search, category: .search) == [search])
        #expect(try PublicCatalogPolicy.candidates(for: next, category: .publicCatalog, sources: PublicCatalogSources().originalOnly) == [next])
    }

    @Test func publicMirrorBuildsOnlyAnonymousWhitelistedGETs() throws {
        let api = Bangumi()
        let policy = try PublicCatalogSources(mode: .preferMirror, address: "https://read.example.org/public")
        let ep = try api.request("/v0/episodes", parameters: ["subject_id": "42", "offset": "0"])
        let candidates = try PublicCatalogPolicy.candidates(for: ep, category: .publicEpisodes, sources: policy)
        #expect(
            candidates.map(\.url?.absoluteString) == [
                "https://read.example.org/public/v0/episodes?offset=0&subject_id=42", ep.url?.absoluteString,
            ])
        #expect(candidates[0].allHTTPHeaderFields == ["Accept": "application/json"])
        #expect(candidates[0].httpBody == nil)
        for request in [
            try api.request("/v0/search/subjects", body: .object(["keyword": .string("private")])),
            try api.request("/search/subject/private"),
        ] {
            #expect(
                try PublicCatalogPolicy.candidates(for: request, category: .search, sources: policy) == [request])
        }
        let legacy = try api.request("/subject/42/ep")
        #expect(
            try PublicCatalogPolicy.candidates(for: legacy, category: .publicEpisodes, sources: policy) == [legacy])
        for name in ["Cookie", "Authorization", "X-Signature", "X-AppId"] {
            var signed = ep
            signed.setValue("sample", forHTTPHeaderField: name)
            #expect(throws: NetworkFailure.self) {
                try PublicCatalogPolicy.candidates(for: signed, category: .publicEpisodes, sources: policy)
            }
        }
        for bad in [
            "http://plain.example.org", "https://127.0.0.1", "https://u:p@read.example.org/",
            "https://read.example.org/?key=value", "https://read.example.org/../unsafe",
            "https://read.example.org#fragment", "https://api.kazumi.fyi",
        ] {
            #expect(throws: MediaError.self) { try PublicCatalogSources(mode: .preferMirror, address: bad) }
        }
    }

    @Test func metadataSelectionRespectsValidationHealthAndPerOriginProxyEvidence() async throws {
        let right = CatalogServer.Reply.success(#"{"id":42,"name":"条目"}"#)
        let server = CatalogServer([.success(#"{"id":52,"name":"错误条目"}"#), right, right, right, right])
        let router = CatalogRouting()
        let original = router.snapshot.epoch
        router.setCatalogSources(try .init(mode: .automatic, address: "https://read.example.org/"))
        let snapshot = router.snapshot
        #expect(original != snapshot.epoch && original.configurationVersion == snapshot.epoch.configurationVersion)
        let api = Bangumi(http: HTTPClient(routing: router) { try await server.send($0, $1) })
        #expect(try await api.detail(42).id == 42)
        router.observedProxy(for: "next.bgm.tv", epoch: snapshot.epoch)
        #expect(try await api.detail(42).id == 42)
        let time = ContinuousClock.now
        router.observedProxy(for: "api.bgm.tv", epoch: snapshot.epoch, now: time)
        #expect(!router.prefersOrigin("api.bgm.tv", snapshot: snapshot, now: time + .seconds(300)))
        #expect(try await api.detail(42).id == 42)
        let inFlight = api.scoped()
        router.setCatalogSources(try .init(mode: .original, address: "https://read.example.org/"))
        await #expect(throws: CancellationError.self) { try await inFlight.detail(42) }
        #expect(try await api.detail(42).id == 42)
        #expect(
            await server.calls.map(\.url?.host) == [
                "api.bgm.tv", "read.example.org", "read.example.org", "api.bgm.tv", "api.bgm.tv",
            ])
    }

    @Test func metadataProbeReportsOnlyWinningSourceAndNeverEscapesAnExplicitProxy() async throws {
        let day = #"[{"weekday":{"id":1},"items":[{"id":42,"name":"条目"}]}]"#
        for strict in [false, true] {
            let proxy = try CatalogProxy(kind: .https, host: "proxy.example.org", port: 443)
            let router = CatalogRouting(strict ? .proxy(proxy) : .system)
            router.setCatalogSources(try .init(mode: .automatic, address: "https://read.example.org/api/"))
            let server = CatalogServer([.failure(.init(.tls)), .success(day)])
            let client = HTTPClient(routing: router) { try await server.send($0, $1) }
            let row = try await PublicNetworkProbes(http: client).calendar()
            #expect(row.result == (strict ? .failed(.tls) : .validated))
            #expect(row.target == (strict ? .catalog : .catalogMirror))
            #expect(!row.line.contains("example.org"))
            #expect(await server.calls.count == (strict ? 1 : 2))
        }
    }

    @Test func aSlowSingleOriginCanCompleteWithinTheFullResourceBudget() async throws {
        let clock = NetworkTestClock()
        let server = CatalogServer(
            [.success(#"{"id":42,"name":"独立条目"}"#)], clock: clock, advance: [.milliseconds(7700)])
        let api = server.api(clock: clock)
        #expect(try await api.detail(42).id == 42)
        #expect(await server.calls.map(\.timeoutInterval) == [8])
        #expect(api.operation?.budget.remaining == .milliseconds(300))
    }

    @Test func fastTransportFailureRetriesOnceWithinTheOriginalDeadline() async throws {
        let clock = NetworkTestClock()
        let server = CatalogServer(
            [.failure(.http(503)), .success(#"{"id":42,"name":"独立条目"}"#)],
            clock: clock, advance: [.milliseconds(700), .milliseconds(6100)])
        var timer = clock.clock
        timer.sleep = { deadline in
            if deadline == clock.now + .milliseconds(300) {
                clock.advance(.milliseconds(300))
            } else {
                try await clock.clock.sleep(deadline)
            }
        }
        let routing = CatalogRouting()
        routing.setCatalogSources(PublicCatalogSources().originalOnly)
        let client = HTTPClient(routing: routing, clock: timer, transport: { try await server.send($0, $1) })
        let op = CatalogOperation(routing: routing, budget: .init(.seconds(8), clock: timer))
        #expect(try await Bangumi(http: client, operation: op).detail(42).id == 42)
        #expect(await server.calls.map(\.timeoutInterval) == [8, 7])
        #expect(op.budget.remaining == .milliseconds(900))
    }

    @Test func serialDetailRequestsGetIndependentDeadlinesWithoutCrossingEpochs() async throws {
        let clock = NetworkTestClock()
        let server = CatalogServer(
            Array(repeating: .success("[]"), count: 5), clock: clock,
            advance: Array(repeating: .seconds(3), count: 5))
        let root = server.api(clock: clock)
        for _ in 0..<5 {
            let resource = try root.independentResource()
            #expect(resource.operation?.budget.remaining == .seconds(8))
            #expect(resource.operation?.epoch == root.operation?.epoch)
            _ = try await resource.credits(1, staff: false)
            #expect(resource.operation?.budget.remaining == .seconds(5))
            #expect(resource.operation?.cacheExpiry != nil)
        }
        #expect(await server.calls.count == 5)
        #expect(root.operation?.budget.remaining == .zero)
        #expect(root.operation?.cacheExpiry == nil)
        root.operation?.routing.resetHealth()
        #expect(throws: CancellationError.self) { try root.independentResource() }
    }

    @Test func simpleTitleFallbackSharesDeadlineAndDoesNotMixPagination() async throws {
        let timer = NetworkTestClock()
        let server = CatalogServer(
            [
                .failure(.init(.connect)), .success(#"{"list":[{"id":42,"name":"Test"}],"results":96}"#),
            ], clock: timer, advance: [.seconds(4), .seconds(1)])
        let api = server.api(clock: timer)
        let page = try await api.search(.init("测试 文字"))
        #expect(page.items.map(\.id) == [42])
        #expect(page.limited && page.next == nil)
        let requests = await server.calls
        #expect(requests.map(\.httpMethod) == ["POST", "GET"])
        #expect(requests.allSatisfy { $0.url?.host == "api.bgm.tv" })
        #expect(requests.map(\.timeoutInterval) == [5, 4])
        #expect(requests.last?.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        #expect(api.operation?.cacheExpiry != nil)
        #expect(api.operation?.budget.remaining == .seconds(3))
    }

    @Test func filtersAndLaterPagesNeverLoseSearchCriteria() async throws {
        for options in [
            SearchOptions("Term", tag: "A"), .init("Term", year: 2024),
            .init("Term", sort: .heat), .init("Term"),
        ] {
            let server = CatalogServer([.failure(.init(.connect))])
            await #expect(throws: NetworkFailure(.connect)) {
                try await server.api().search(options, offset: options.simpleTitle ? 24 : 0)
            }
            #expect(await server.calls.count == 1)
        }
    }

    @Test func authTLSAndRateLimitsAreTerminal() async throws {
        for error in [NetworkFailure(.tls), .http(401), .http(403), .http(429), .init(.verify)] {
            let server = CatalogServer([.failure(error)])
            let api = server.api()
            await #expect(throws: error) { try await api.trending() }
            if error.kind == .rateLimit {
                await #expect(throws: NetworkFailure.self) { try await api.calendar() }
            }
            #expect(await server.calls.count == 1)
        }
    }

    @Test func wrongSubjectOrInvalidCalendarDoesNotImproveHealth() async throws {
        for value in [#"{"id":43,"name":"wrong"}"#, "<html>error</html>"] {
            let server = CatalogServer([.success(value)])
            let api = server.api()
            await #expect(throws: NetworkFailure(.invalidData)) { try await api.detail(42) }
            let key = EndpointHealth.Key(api.http.routing.snapshot, .publicCatalog, "api.bgm.tv")
            #expect(await api.http.executor.health.success(key) == nil)
        }
        let server = CatalogServer([.success(#"[{"weekday":{"id":8},"items":[{"id":42,"name":"show"}]}]"#)])
        await #expect(throws: NetworkFailure(.invalidData)) { try await server.api().calendar() }
    }

    @Test func episodesRejectMismatchedOrRepeatedPages() async throws {
        let first = #"{"data":[{"id":9,"subject_id":42,"type":0}],"total":2}"#
        for second in [
            first, #"{"data":[{"id":10,"subject_id":19}],"total":2}"#,
            #"{"data":[{"id":10,"type":3}],"total":2}"#, #"{"data":[],"total":2}"#,
        ] {
            let server = CatalogServer([.success(first), .success(second)])
            await #expect(throws: NetworkFailure(.invalidData)) { try await server.api().episodes(42) }
            #expect(await server.calls.count == 2)
        }
    }

    @Test func invalidProxyOrNewEpochStopsBeforeTransport() async throws {
        let server = CatalogServer([])
        let invalid = server.api(route: .invalid)
        await #expect(throws: NetworkFailure(.policy, proxy: true)) { try await invalid.detail(1) }
        let api = server.api()
        api.http.routing.resetHealth()
        await #expect(throws: CancellationError.self) { try await api.detail(1) }
        #expect(await server.calls.isEmpty)
    }

    @Test func publicReadsNeverBorrowAccountOrSiteCookies() async throws {
        let server = CatalogServer([])
        for account in [true, false] {
            let client = HTTPClient(
                temporaryCookies: !account, privateSession: account, routing: CatalogRouting(),
                transport: { try await server.send($0, $1) })
            let api = Bangumi(http: client)
            await #expect(throws: NetworkFailure(.policy)) { try await api.calendar() }
        }
        #expect(await server.calls.isEmpty)
    }

    #if os(macOS)
    @Test func desktopPublicDirectoriesUseManagedCacheFreeReads() async throws {
        let server = CatalogServer([
            .success(#"{"data":[{"id":18,"name":"甲","date":"2026-01-04"}],"total":2}"#),
            .success(#"{"data":[{"subject":{"id":20,"name":"乙"}}],"total":2}"#),
            .success(#"{"data":[{"id":21,"name":"丙"}],"total":2}"#),
        ])
        let api = server.api()
        let today = try #require(
            Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 1, day: 10)))
        for (cursor, expected): (MacCatalogCursor, Int) in [
            (.latest(year: 2026, month: 1, offset: 0), 18), (.popular(0), 20), (.ranking(0), 21),
        ] {
            let page = try await api.catalogPage(from: cursor, at: today)
            #expect(page.shows.map(\.id) == [expected])
            #expect(page.next != cursor)
        }
        let calls = await server.calls
        #expect(calls.map { $0.url?.host } == ["api.bgm.tv", "next.bgm.tv", "api.bgm.tv"])
        #expect(calls.allSatisfy { $0.cachePolicy == .reloadIgnoringLocalCacheData })
    }
    #endif

    @Test func cacheDeadlinesAreBoundedByTheServer() throws {
        let now = Date(timeIntervalSince1970: 1_600_000_000)
        func state(_ age: TimeInterval) -> CatalogFreshness {
            CatalogFreshness.state(now.addingTimeInterval(-age), now: now)
        }
        #expect(state(-1) == .expired && state(899) == .fresh)
        #expect(state(900) == .stale && state(86400) == .expired)
        for header in ["no-store", "no-cache", "private", "max-age=0", "max-age=invalid"] {
            #expect(HTTPPayload(data: Data(), cacheControl: header).cacheExpiry(at: now) == now)
        }
        let response = HTTPPayload(data: Data(), cacheControl: "public, max-age=30", age: "17")
        #expect(response.cacheExpiry(at: now) == now.addingTimeInterval(13))
        let expiring = HTTPPayload(
            data: Data(), expires: "Sun, 13 Sep 2020 12:27:00 GMT",
            serverDate: "Sun, 13 Sep 2020 12:26:40 GMT")
        #expect(expiring.cacheExpiry(at: now) == now.addingTimeInterval(20))
    }

    @Test func onlyApprovedCatalogRoutesCanBeConsidered() throws {
        let api = Bangumi()
        for request in [
            try api.request("/v0/me"), try api.request("/calendar", parameters: ["token": "sample"]),
            try api.request("/search/subject/query"), try api.request("/calendar", token: "fixture"),
        ] {
            #expect(throws: NetworkFailure.self) {
                try PublicCatalogPolicy.candidates(for: request, category: .publicCatalog)
            }
        }
    }

    @Test func invalidPaginationOrAuxiliaryDataCannotSucceed() async throws {
        for json in [
            #"{"data":[{"id":1},{"id":1}],"total":2}"#,
            #"{"data":[{"id":1}],"total":0}"#,
            #"{"data":[{"id":1}],"offset":20}"#,
            #"{"data":[],"total":50}"#,
        ] {
            let server = CatalogServer([.success(json)])
            let api = server.api()
            await #expect(throws: NetworkFailure(.invalidData)) { try await api.episodes(42) }
            let host = EndpointHealth.Key(api.http.routing.snapshot, .publicEpisodes, "api.bgm.tv")
            #expect(await api.http.executor.health.success(host) == nil)
        }
        let server = CatalogServer([.success("[{}]"), .success("[{}]"), .success("[]")])
        let api = server.api()
        await #expect(throws: NetworkFailure(.invalidData)) { try await api.related(42) }
        await #expect(throws: NetworkFailure(.invalidData)) { try await api.credits(42, staff: true) }
        #expect(try await api.credits(42, staff: true).isEmpty)
    }

    @Test func totalCannotChangeBetweenEpisodePages() async throws {
        let server = CatalogServer([
            .success(#"{"data":[{"id":1}],"total":2}"#),
            .success(#"{"data":[{"id":2}],"total":3}"#),
        ])
        await #expect(throws: NetworkFailure(.invalidData)) { try await server.api().episodes(42) }
        #expect(await server.calls.count == 2)
    }
}
