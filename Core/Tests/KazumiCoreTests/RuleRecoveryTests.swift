import Foundation
import Testing
@testable import KazumiCore

private let index = Data(#"[{"name":"Test","version":"1.0"}]"#.utf8)
private let file = Data(
    #"""
    {"api":"5","name":"Test","version":"1.0","baseURL":"https://example.org/","searchURL":"https://example.org/s?q=@keyword","searchList":"//li","searchName":"//a","searchResult":"//a","chapterRoads":"//ul","chapterResult":"//li/a"}
    """#.utf8)
private let pin = RulePublication(index: RulePublication.digest(index), files: [RulePublication.digest(file)])
private let html = Data("<html>error</html>".utf8)

private actor RuleFixture {
    typealias Response = Result<Data, NetworkFailure>
    var responses: [String: Response] = [:]
    var cacheControl: String?
    private(set) var calls: [String] = []

    func set(_ source: RuleEndpoint, index: Response, file: Response? = nil) {
        responses[source.root + "index.json"] = index
        responses[source.root + "Test.json"] = file
    }

    func setExpiry(_ control: String) { cacheControl = control }
    func send(_ request: URLRequest, _ snapshot: NetworkSnapshot) throws -> HTTPPayload {
        let url = try #require(request.url?.absoluteString)
        calls.append(url)
        guard let response = responses[url] else { throw NetworkFailure(.connect) }
        return try HTTPPayload(data: response.get(), cacheControl: cacheControl)
    }

    nonisolated func repo(
        _ address: String = "", mirrors: Bool = true, mode: RuleSourceMode? = nil, store: RuleSnapshotStore? = nil,
        refresh: Bool = false, publication: RulePublication = pin, date: Date = Date()
    ) throws -> RuleRepository {
        try RuleRepository(
            address, mode: mode ?? (mirrors ? .automatic : .raw), store: store, refresh: refresh,
            http: HTTPClient(routing: CatalogRouting(), transport: { try await self.send($0, $1) }),
            publication: publication, now: { date })
    }
}

@Suite struct RuleRecoveryTests {
    @Test func indexContinuesOnNewOnlinePathWithoutPublishingOldResponse() async throws {
        let routing = CatalogRouting()
        routing.observe(.init(status: .satisfied, interfaces: [.wifi]))
        let server = RuleFixture()
        await server.set(.raw, index: .success(index))
        let client = HTTPClient(routing: routing) { request, snapshot in
            let data = try await server.send(request, snapshot)
            if snapshot.path?.interfaces == [.wifi] {
                routing.observe(.init(status: .satisfied, interfaces: [.cellular], expensive: true))
                return HTTPPayload(data: Data(#"[{"name":"Test","version":"0.9"}]"#.utf8))
            }
            return data
        }
        let repo = try RuleRepository(http: client, publication: pin)
        let result = try await repo.catalog()
        #expect(result.rules.first?.version == "1.0")
        #expect(await server.calls == Array(repeating: RuleEndpoint.raw.root + "index.json", count: 2))
    }

    @Test func handoverSharesAttemptLimitAndDoesNotRestartProbes() async throws {
        for diagnostic in [false, true] {
            let routing = CatalogRouting()
            routing.observe(.init(status: .satisfied, interfaces: [.wifi], constrained: true))
            let server = RuleFixture()
            await server.set(.gitCode, index: .success(index))
            let client = HTTPClient(routing: routing) { request, snapshot in
                let data = try await server.send(request, snapshot)
                routing.observe(.init(status: .satisfied, interfaces: [.cellular], expensive: true))
                return data
            }
            let first = RuleEndpoint.raw.root + "index.json"
            let second = RuleEndpoint.gitCode.root + "index.json"
            if diagnostic {
                await #expect(throws: CancellationError.self) {
                    try await PublicNetworkProbes(http: client).rules("", mode: .automatic)
                }
                #expect(await server.calls == [first, second])
            } else {
                let repo = try RuleRepository(http: client, publication: pin)
                await #expect(throws: NetworkFailure(.connect)) { try await repo.catalog() }
                #expect(await server.calls == [first, second, first])
            }
        }
    }

    @Test func pinnedSourceFollowsNewPublicationsWithoutSharingCustomPaths() async throws {
        for (mode, endpoint) in [
            (RuleSourceMode.ghProxy, RuleEndpoint.ghProxy), (.ghFast, .ghFast),
            (.gitCode, .gitCode), (.jsDelivr, .jsDelivr),
        ] {
            let server = RuleFixture()
            await server.set(endpoint, index: .success(index), file: .success(file))
            let repo = try server.repo(mode: mode, publication: .reviewed)
            let catalog = try await repo.catalog()
            let item = try #require(catalog.rules.first)
            let (installed, origin) = try await repo.verifiedDownload(item)
            #expect(catalog.source == endpoint.label && origin == endpoint && installed.version == item.version)
            #expect(await server.calls == ["index.json", "Test.json", "index.json"].map { endpoint.root + $0 })
            await server.set(
                endpoint, index: .success(Data(#"[{"name":"Test","version":"1.1"}]"#.utf8)),
                file: .success(file))
            await #expect(throws: NetworkFailure(.ruleMismatch)) { try await repo.download(item) }
            #expect(await server.calls.allSatisfy { $0.hasPrefix(endpoint.root) })
        }
        #expect(RuleSourceMode.automatic.endpoints == [.raw, .gitCode, .jsDelivr, .ghProxy, .ghFast])
        #expect(RuleEndpoint.ghFast.root == "https://ghfast.top/" + RuleRepository.official)
        #expect(RuleEndpoint.ghProxy.root == "https://gh-proxy.org/" + RuleRepository.official)
    }

    @Test func changingTheSourceBeforeConfirmationRejectsAnOldProvider() async throws {
        let server = RuleFixture()
        let routing = CatalogRouting()
        let client = HTTPClient(routing: routing) { try await server.send($0, $1) }
        await server.set(.raw, index: .success(index), file: .success(file))
        let repo = try RuleRepository(mode: .automatic, http: client, publication: pin)
        let item = try #require(try await repo.index().first)
        routing.setRuleMode(.ghFast)
        await #expect(throws: CancellationError.self) { try await repo.download(item) }
        #expect(await server.calls == [RuleEndpoint.raw.root + "index.json"])
        await server.set(.ghFast, index: .success(index), file: .success(file))
        let current = try RuleRepository(http: client, publication: pin)
        #expect(try await current.catalog().source == "ghfast")
        #expect(await server.calls.last == RuleEndpoint.ghFast.root + "index.json")
    }

    @Test func automaticRotationIncludesBothPrefixServicesWithoutExceedingThreeAttempts() async throws {
        let server = RuleFixture()
        for source in [RuleEndpoint.raw, .gitCode, .jsDelivr] {
            await server.set(source, index: .failure(.init(.connect)))
        }
        await server.set(.ghProxy, index: .success(html))
        await server.set(.ghFast, index: .success(index), file: .success(file))
        let repo = try server.repo(publication: .reviewed)
        await #expect(throws: NetworkFailure(.connect)) { try await repo.catalog() }
        #expect(await server.calls.count == 3)
        let catalog = try await repo.catalog()
        #expect(catalog.source == "ghfast")
        #expect(
            await server.calls.suffix(2) == [
                RuleEndpoint.ghProxy.root + "index.json", RuleEndpoint.ghFast.root + "index.json",
            ])
        let item = try #require(catalog.rules.first)
        #expect(try await repo.verifiedDownload(item).1 == .ghFast)
        await server.set(.ghProxy, index: .success(index), file: .success(file))
        let before = await server.calls.count
        #expect(try await repo.catalog().source == "ghfast")
        #expect(await server.calls.count == before + 1)
    }

    @Test func mutableMirrorRejectsHtmlAndLocalTargetsBeforeReturningVerifiedContent() async throws {
        let server = RuleFixture()
        let invalid = String(decoding: file, as: UTF8.self).replacingOccurrences(
            of: "example.org", with: "127.0.0.1")
        await server.set(.raw, index: .failure(.init(.tls)))
        await server.set(.gitCode, index: .success(index), file: .success(Data(invalid.utf8)))
        await server.set(.jsDelivr, index: .success(index), file: .success(file))
        let repo = try server.repo(publication: .reviewed)
        let item = try #require(try await repo.index().first)
        #expect(item.indexSource == .gitCode)
        let (_, source) = try await repo.verifiedDownload(item)
        #expect(source == .jsDelivr)
        await server.set(.gitCode, index: .success(index), file: .success(html))
        let only = try server.repo(mode: .gitCode, publication: .reviewed)
        await #expect(throws: NetworkFailure(.invalidData)) { try await only.download(item) }
    }

    @Test func incompatibleSearchPostKeepsIntegrityChecksAndDoesNotTryMoreMirrors() async throws {
        let server = RuleFixture()
        var fields = try JSONValue(data: file).object
        fields["searchURL"] = .string("https://other.example.org/s?q=@keyword")
        fields["usePost"] = .bool(true)
        let blocked = try JSONValue.object(fields).encoded()
        await server.set(.raw, index: .success(index), file: .success(blocked))
        let repo = try server.repo(publication: .reviewed)
        let item = try #require(try await repo.index().first)
        await #expect(throws: MediaError.unsupportedSearchPost) { try await repo.verifiedDownload(item) }
        #expect(await server.calls == ["index.json", "Test.json", "index.json"].map { RuleEndpoint.raw.root + $0 })

        // The same bytes must still fail a pinned digest before their eligibility matters.
        let pinned = try server.repo(mode: .raw)
        let original = try #require(try await pinned.index().first)
        await #expect(throws: NetworkFailure(.ruleMismatch)) { try await pinned.download(original) }
    }

    @Test func diagnosticChecksTheFileWithoutInstallingOrWritingASnapshot() async throws {
        let server = RuleFixture()
        await server.set(.raw, index: .success(index), file: .success(file))
        let client = HTTPClient(routing: CatalogRouting()) { try await server.send($0, $1) }
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let store = RuleSnapshotStore(file: url)
        let results = try await PublicNetworkProbes(http: client).rules("", mode: .raw, store: store)
        #expect(results.map(\.result) == [.absent, .validated, .validated])
        #expect(results.last?.target == .github)
        #expect(await server.calls.count == 3)
        #expect(await store.bytes() == 0)
    }

    @Test func fileProbeIncludesRejectedPublicationWithoutCountingVerificationTwice() async throws {
        let server = RuleFixture()
        await server.set(.raw, index: .success(index), file: .failure(.init(.connect)))
        await server.set(.gitCode, index: .success(Data(#"[{"name":"Test","version":"1.1"}]"#.utf8)))
        await server.set(.jsDelivr, index: .success(index), file: .success(file))
        let client = HTTPClient(routing: CatalogRouting()) { try await server.send($0, $1) }
        let results = try await PublicNetworkProbes(http: client).rules("", mode: .automatic)
        #expect(results.first?.attemptedTargets == [.github])
        let row = try #require(results.last)
        #expect(row.result == .validated && row.target == .jsDelivr)
        #expect(row.attemptedTargets == [.github, .gitCode, .jsDelivr])
        #expect(await !server.calls.contains(RuleEndpoint.gitCode.root + "Test.json"))
    }

    @Test func thirdEndpointRecoversAndProvidesTheSelectedFile() async throws {
        let server = RuleFixture()
        await server.set(.raw, index: .failure(.init(.connect)))
        await server.set(.gitCode, index: .success(html))
        await server.set(.jsDelivr, index: .success(index), file: .success(file))
        let repository = try server.repo()
        let response = try await repository.catalog()
        #expect(response.source == "jsDelivr")
        let rule = try await repository.download(try #require(response.rules.first))
        #expect(rule.version == "1.0")
        #expect(
            await server.calls == [
                RuleEndpoint.raw.root + "index.json", RuleEndpoint.gitCode.root + "index.json",
                RuleEndpoint.jsDelivr.root + "index.json", RuleEndpoint.jsDelivr.root + "Test.json",
            ])
    }

    @Test func alternateMustMatchBothIndexAndFileDigest() async throws {
        let server = RuleFixture()
        let sameVersion = file + Data(" ".utf8)
        let wrongIndex = Data(#"[{"name":"Test","version":"1.1"}]"#.utf8)
        await server.set(.raw, index: .success(index), file: .success(sameVersion))
        await server.set(.gitCode, index: .success(wrongIndex), file: .success(file))
        await server.set(.jsDelivr, index: .success(index), file: .success(file))
        let repo = try server.repo()
        let item = try #require(try await repo.index().first)
        #expect(try await repo.download(item).name == "Test")
        let calls = await server.calls
        #expect(!calls.contains(RuleEndpoint.gitCode.root + "Test.json"))
        #expect(
            calls.suffix(2) == [
                RuleEndpoint.jsDelivr.root + "index.json", RuleEndpoint.jsDelivr.root + "Test.json",
            ])
        await server.set(.jsDelivr, index: .success(index), file: .success(sameVersion))
        await #expect(throws: NetworkFailure(.ruleMismatch)) { try await repo.download(item) }
    }

    @Test func noImplicitDistributionAndNoCustomRewrite() async throws {
        for address in ["", "https://custom.example.org/rules/", RuleRepository.official + "other/"] {
            let server = RuleFixture()
            await server.set(.gitCode, index: .success(index))
            let repository = try server.repo(address, mirrors: !address.isEmpty)
            await #expect(throws: NetworkFailure.self) { try await repository.catalog() }
            #expect(await server.calls == [(address.isEmpty ? RuleRepository.official : address) + "index.json"])
        }
    }

    @Test func movingOriginMustStillMatchAtInstallTime() async throws {
        let server = RuleFixture()
        await server.set(.raw, index: .success(index), file: .success(file))
        let repo = try server.repo(mirrors: false, publication: .reviewed)
        let item = try #require(try await repo.index().first)
        #expect(try await repo.download(item).version == "1.0")
        await server.set(.raw, index: .success(html), file: .success(file))
        await #expect(throws: NetworkFailure(.ruleMismatch)) { try await repo.download(item) }
        #expect(await server.calls.allSatisfy { $0.hasPrefix(RuleRepository.official) })
    }

    @Test func failedRefreshNeverReplacesValidatedSnapshot() async throws {
        let location = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: location) }
        let store = RuleSnapshotStore(file: location)
        let server = RuleFixture()
        let now = Date()
        await server.set(.raw, index: .success(index))
        let original = try await server.repo(store: store, date: now).catalog()
        #expect(!original.cached)
        let before = try Data(contentsOf: location)
        #expect(try await server.repo(store: store, date: now.addingTimeInterval(21599)).catalog().cached)
        #expect(await server.calls.count == 1)
        for invalid in [html, Data("[]".utf8), Data(#"[{"name":"Test","version":"0.9"}]"#.utf8)] {
            await server.set(.raw, index: .success(invalid))
            let stale = try await server.repo(store: store, date: now.addingTimeInterval(21600)).catalog()
            #expect(stale.cached && stale.refreshFailure != nil)
            #expect(stale.fetchedAt == now)
            #expect(try Data(contentsOf: location) == before)
        }
        await #expect(throws: NetworkFailure.self) {
            try await server.repo(store: store, date: now.addingTimeInterval(7 * 86400)).catalog()
        }
        let router = CatalogRouting()
        let ticket = await store.begin(at: now)
        try await store.clear()
        try await store.store(
            try #require(ticket.previous), ticket: ticket, routing: router, epoch: router.snapshot.epoch)
        #expect(!FileManager.default.fileExists(atPath: location.path))
        #expect(await store.bytes() == 0)
    }

    @Test func serverLimitsCacheLifetime() async throws {
        let location = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: location) }
        let store = RuleSnapshotStore(file: location)
        let server = RuleFixture()
        let now = Date()
        await server.set(.raw, index: .success(index))
        await server.setExpiry("public, max-age=15")
        _ = try await server.repo(store: store, date: now).catalog()
        #expect(await store.begin(at: now.addingTimeInterval(14)).previous != nil)
        #expect(await store.begin(at: now.addingTimeInterval(15)).previous == nil)
        await server.setExpiry("no-store")
        _ = try await server.repo(store: store, refresh: true, date: now).catalog()
        #expect(!FileManager.default.fileExists(atPath: location.path))
        #expect(await store.bytes() == 0)
    }

    @Test func serializedCatalogRowsCannotGrantMirrorPermission() async throws {
        let server = RuleFixture()
        await server.set(.raw, index: .success(index), file: .success(file))
        let repo = try server.repo()
        let item = try #require(try await repo.index().first)
        let decoded = try JSONDecoder().decode(CatalogRule.self, from: JSONEncoder().encode(item))
        #expect(decoded.receipt == nil)
        await #expect(throws: NetworkFailure(.ruleMismatch)) { try await repo.download(decoded) }
        let custom = try server.repo("https://example.org/custom/")
        await #expect(throws: NetworkFailure(.ruleMismatch)) { try await custom.download(item) }
        #expect(await server.calls.count == 1)
    }

    @Test func serverLimitsAuthenticationAndProxyTLSFailuresNeverStartMirrors() async throws {
        for problem in [NetworkFailure.http(429), .http(401), .http(403), .init(.tls, proxy: true)] {
            let server = RuleFixture()
            await server.set(.raw, index: .failure(problem))
            await server.set(.jsDelivr, index: .success(index), file: .success(file))
            let repo = try server.repo()
            await #expect(throws: problem) { try await repo.index() }
            #expect(await server.calls == [RuleEndpoint.raw.root + "index.json"])
        }
    }

    @Test func staleWriteAndOldEpochCannotDisplaceANewerPublication() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let store = RuleSnapshotStore(file: path)
        let now = Date()
        let old = await store.begin(at: now)
        let new = await store.begin(at: now)
        let router = CatalogRouting()
        let epoch = router.snapshot.epoch
        let current = RuleSnapshot(data: index, source: .raw, digest: pin.index, date: now, validUntil: nil)
        let deprecated = RuleSnapshot(
            data: index, source: .gitCode, digest: pin.index,
            date: now.addingTimeInterval(-200), validUntil: nil)
        try await store.store(current, ticket: new, routing: router, epoch: epoch)
        try await store.store(deprecated, ticket: old, routing: router, epoch: epoch)
        let pending = await store.begin(at: now)
        router.resetHealth()
        try await store.store(deprecated, ticket: pending, routing: router, epoch: epoch)
        #expect(await store.begin(at: now).previous?.source == .raw)
        try html.write(to: path)
        #expect(await store.begin(at: now).previous == nil)
    }

    @Test func reviewedUpgradeCanReplaceOlderRawButOptOutNeverServesMirrorCache() async throws {
        let location = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: location) }
        let store = RuleSnapshotStore(file: location)
        let server = RuleFixture()
        let older = Data(#"[{"name":"Test","version":"0.9"}]"#.utf8)
        await server.set(.raw, index: .success(older))
        _ = try await server.repo(store: store).catalog()
        await server.set(.raw, index: .failure(.init(.connect)))
        await server.set(.gitCode, index: .success(index))
        let upgraded = try await server.repo(store: store, refresh: true).catalog()
        #expect(upgraded.source == "GitCode" && !upgraded.cached)
        let count = await server.calls.count
        await #expect(throws: NetworkFailure(.connect)) {
            try await server.repo(mirrors: false, store: store).catalog()
        }
        #expect(await server.calls.dropFirst(count).elementsEqual([RuleEndpoint.raw.root + "index.json"]))
        await server.set(.raw, index: .success(index))
        let raw = try await server.repo(mirrors: false, store: store).catalog()
        #expect(raw.source == "GitHub Raw" && !raw.cached)
    }

    @Test func overlappingWindowsCannotReplaceANewerRuleWithAnOlderOne() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = RuleSnapshotStore(file: url)
        let router = CatalogRouting()
        let epoch = router.snapshot.epoch
        let now = Date()
        let first = await store.begin(at: now)
        let second = await store.begin(at: now)
        let data = Data(#"[{"name":"Test","version":"2.0"}]"#.utf8)
        let updated = RuleSnapshot(
            data: data, source: .raw, digest: RulePublication.digest(data), date: now, validUntil: nil)
        let stale = RuleSnapshot(data: index, source: .gitCode, digest: pin.index, date: now, validUntil: nil)
        try await store.store(updated, ticket: first, routing: router, epoch: epoch)
        await #expect(throws: NetworkFailure(.ruleMismatch)) {
            try await store.store(stale, ticket: second, routing: router, epoch: epoch)
        }
        #expect(await store.fallback(for: second, at: now)?.digest == updated.digest)
        #expect(await store.fallback(for: second, at: now.addingTimeInterval(7 * 86400)) == nil)
        try await store.clear()
        #expect(await store.fallback(for: second, at: now) == nil)
        try await store.store(stale, ticket: second, routing: router, epoch: epoch)
        #expect(await store.begin(at: now).previous == nil)
    }

    @Test func indexOriginWinsOverAnotherFilesHealthyMirrorAndMismatchSurvivesTimeout() async throws {
        let server = RuleFixture()
        await server.set(.raw, index: .success(index), file: .failure(.init(.connect)))
        await server.set(.gitCode, index: .success(index), file: .success(file))
        let repo = try server.repo()
        let item = try #require(try await repo.index().first)
        #expect(try await repo.download(item).name == "Test")
        let count = await server.calls.count
        await server.set(.raw, index: .success(index), file: .success(file))
        #expect(try await repo.download(item).name == "Test")
        #expect(await server.calls.dropFirst(count).elementsEqual([RuleEndpoint.raw.root + "Test.json"]))
        await server.set(.raw, index: .success(index), file: .success(html))
        await server.set(.gitCode, index: .failure(.init(.connect)))
        await #expect(throws: NetworkFailure(.ruleMismatch)) { try await repo.download(item) }
    }

    @Test func customRedirectsStayOnTheRequestedHTTPSOrigin() throws {
        let original = URLRequest(url: try WebAddress.checked("https://custom.example.org:8443/rules/index.json"))
        let same = URLRequest(url: try WebAddress.checked("https://custom.example.org:8443/current/index.json"))
        let scope = SafeRedirects.Scope(managed: .customRepository)
        #expect(SafeRedirects.redirect(original, to: same, scope: scope)?.url == same.url)
        for value in [
            "https://custom.example.org/current/index.json",
            "https://custom.example.org:443/current/index.json",
            "https://user@custom.example.org:8443/current/index.json",
            "http://custom.example.org:8443/current/index.json",
            "https://other.example.org:8443/current/index.json",
            RuleRepository.official + "index.json",
        ] {
            let target = URLRequest(url: try #require(URL(string: value)))
            #expect(SafeRedirects.redirect(original, to: target, scope: scope) == nil)
        }
        for category: RequestCategory in [.ruleIndex, .ruleFile, .publicCatalog, .search, .artwork, .unknown] {
            #expect(SafeRedirects.redirect(original, to: same, scope: .init(managed: category)) == nil)
        }
    }

    @Test func customRepositoryStillReportsInvalidExplicitProxyWithoutTransport() async throws {
        let server = RuleFixture()
        let http = HTTPClient(routing: CatalogRouting(.invalid), transport: { try await server.send($0, $1) })
        let repo = try RuleRepository(
            "https://example.org/rules/", mode: .automatic, http: http, publication: pin)
        await #expect(throws: NetworkFailure(.policy, proxy: true)) { try await repo.catalog() }
        #expect(await server.calls.isEmpty)
    }
}
