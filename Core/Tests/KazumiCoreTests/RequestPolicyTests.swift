import Foundation
import Testing
@testable import KazumiCore

@Suite struct RequestPolicyTests {
    @Test func isolatedSourcePoliciesAndVersions() throws {
        let policy = NetworkPolicy(
            proxyOrigins: [], candidateLimit: { _ in 1 }, permits: { _, _ in false },
            redirects: { _ in .none }, diagnosticTarget: { _, _ in nil })
        let isolated = CatalogRouting(policy: policy)
        let original = isolated.snapshot
        let calendar = try Bangumi().request("/calendar")
        #expect(!isolated.policy.allowsAlternates(.publicCatalog, for: calendar))
        isolated.observedProxy(for: "api.bgm.tv", epoch: original.epoch)
        #expect(!isolated.prefersOrigin("api.bgm.tv", snapshot: original))
        isolated.setRuleMode(.raw)
        let changed = isolated.snapshot
        #expect(changed.epoch != original.epoch)
        #expect(changed.transportEpoch == original.transportEpoch)
        isolated.setRuleMode(.raw)
        #expect(changed == isolated.snapshot)
        isolated.setCatalogSources(try PublicCatalogSources(mode: .original, address: ""))
        #expect(isolated.snapshot.ruleMode == .raw)
        #expect(original.ruleMode == .automatic)
        #expect(original.catalogSources.mode == .automatic)
    }

    @Test func publicResourceAllowlist() throws {
        let api = Bangumi()
        let calendar = try api.request("/calendar")
        #expect(RequestCategory.publicCatalog.allowsAlternates(for: calendar))
        for feed in CatalogFeed.allCases {
            let request = try api.catalogRequest(.init(feed))
            #expect(RequestCategory.publicCatalog.allowsAlternates(for: request))
        }
        #expect(
            try RequestCategory.publicEpisodes.allowsAlternates(
                for:
                    api.request("/v0/episodes", parameters: ["subject_id": "42", "type": "0"])))
        for category: RequestCategory in [
            .search, .account, .signedRequest, .personalMedia, .ruleSite,
            .customRepository, .webDAV, .playback, .download, .unknown,
        ] {
            #expect(!category.allowsAlternates(for: calendar))
        }
        let index = URLRequest(url: try WebAddress.checked(RuleRepository.official + "index.json"))
        #expect(RequestCategory.ruleIndex.allowsAlternates(for: index))
        #expect(!RequestCategory.ruleFile.allowsAlternates(for: index))
        #expect(
            try RequestCategory.ruleFile.allowsAlternates(
                for: URLRequest(url: WebAddress.checked(RuleRepository.official + "fixture.json"))))
    }

    @Test func neverForwardSearchSecretsOrWrites() throws {
        let api = Bangumi()
        for name in ["Authorization", "X-Signature", "Cookie", "x-api-key", "Referer", "Proxy-Authorization"] {
            var request = try api.request("/calendar")
            request.setValue("fixture", forHTTPHeaderField: name)
            #expect(!RequestCategory.publicCatalog.allowsAlternates(for: request))
        }
        for request in [
            try api.request("/search/subject/private"),
            try api.request("/v0/search/subjects", body: .object(["keyword": .string("fixture")])),
            try api.request("/v0/subjects", parameters: ["token": "42"]),
            try api.request("/v0/subjects", parameters: ["offset": "private"]),
            try api.request("/calendar", body: .object([:])),
            try api.request("/v0/subjects/42/unknown"),
        ] {
            #expect(!RequestCategory.publicCatalog.allowsAlternates(for: request))
        }
        var request = try api.request("/calendar")
        request.httpBody = Data([1])
        #expect(!RequestCategory.publicCatalog.allowsAlternates(for: request))
        request.httpBody = nil
        request.httpMethod = "DELETE"
        #expect(!RequestCategory.publicCatalog.allowsAlternates(for: request))
    }

    @Test func onlyStandardImageResources() throws {
        let cover = "https://lain.bgm.tv/pic/cover/l/aa/23/1234_AsDFw.jpg"
        let image = "https://api.bgm.tv/v0/subjects/42/image?type=large"
        for url in [cover, image] {
            #expect(try RequestCategory.artwork.allowsAlternates(for: URLRequest(url: WebAddress.checked(url))))
        }
        for url in [
            cover + "?token=fixture", image + "&other=1", cover + "#fragment",
            "https://lain.bgm.tv/private/avatar.png", "https://example.org/pic/cover/l/aa/23/1234.jpg",
            cover.replacingOccurrences(of: "1234", with: "%2e%2e"),
            cover.replacingOccurrences(of: "jpg", with: "mp4"),
        ] {
            let request = URLRequest(url: try WebAddress.checked(url))
            #expect(!RequestCategory.artwork.allowsAlternates(for: request))
        }
    }

    @Test func publicCoverAndPortraitSizesKeepTheirTypedIdentity() throws {
        let root = "https://lain.bgm.tv/"
        let valid: [(String, PublicImageID)] = [
            ("pic/cover/l/ab/cd/42_AbC12.jpg", .subject(42)),
            ("r/400/pic/cover/l/ab/cd/42_AbC12.jpg", .subject(42)),
            ("r/100x100/pic/cover/l/ab/cd/42_AbC12.jpg", .subject(42)),
            ("r/100/pic/crt/l/ab/cd/42_crt_Fx123.jpg", .character(42)),
            ("pic/crt/g/ab/cd/42_prsn_Abc12.jpg", .person(42)),
            ("r/400/pic/crt/l/ab/cd/42_prsn_Abc12.jpg", .person(42)),
            ("pic/mono/g/ab/cd/42_Abc12.jpg", .person(42)),
        ]
        for (path, expected) in valid {
            let url = try WebAddress.checked(root + path)
            #expect(PublicImageID(url) == expected)
            #expect(RequestCategory.artwork.allowsAlternates(for: URLRequest(url: url)))
        }
        let file = "pic/crt/l/ab/cd/42_crt_Fx123.jpg"
        for bad in [
            "r/x100/" + file, "r/100x/" + file, "r/0/" + file, "r/100x100x10/" + file,
            "r/12%2F34/" + file, "r/200/r/100/" + file, "r/10000/" + file,
            "r/100/" + file + "?token=fixture", "r/400/" + file + "#fragment",
            "pic/crt/l/ab/cd/42_secret_Fx123.jpg", "pic/crt/l/ab/cd/42_crt_Abc12_more.jpg",
            "pic/cover/l/ab/cd/42_prsn_Abc12.jpg", "pic/mono/l/ab/cd/42_crt_Fx123.jpg",
            "pic/crt/l/ab/cd/42_prsn_.jpg", "pic/crt/l/ab/cd/42_prsn_a!b.jpg",
            "pic/crt/l/ab/cd/42_prsn_1234567890123.jpg",
        ] {
            let request = URLRequest(url: try WebAddress.checked(root + bad))
            #expect(!RequestCategory.artwork.allowsAlternates(for: request))
        }
        for origin in ["http://lain.bgm.tv/", "https://user@lain.bgm.tv/", "https://lain.bgm.tv:443/"] {
            let url = try #require(URL(string: origin + file))
            #expect(PublicImageID(url) == nil)
            #expect(!RequestCategory.artwork.allowsAlternates(for: URLRequest(url: url)))
        }
    }

    @Test func redirectsRejectTypeConfusionEvenWhenPublicIDsMatch() throws {
        let root = "https://lain.bgm.tv/r/400/pic/crt/l/ab/cd/42_"
        let person = URLRequest(url: try WebAddress.checked(root + "prsn_AbC12.jpg"))
        let character = URLRequest(url: try WebAddress.checked(root + "crt_AbC12.jpg"))
        for kind in ["persons", "characters", "subjects"] {
            let url = try WebAddress.checked("https://api.bgm.tv/v0/\(kind)/42/image?type=medium")
            let origin = ArtworkRequestScheduler.imageRequest(url)
            let p = SafeRedirects.redirect(origin, to: person, scope: .init(managed: .artwork))
            let c = SafeRedirects.redirect(origin, to: character, scope: .init(managed: .artwork))
            #expect((p != nil) == (kind == "persons"))
            #expect((c != nil) == (kind == "characters"))
        }
    }

    @Test func redirectExceptionsAreLimitedToTheRequestCategory() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagedRedirect.self]
        config.urlCache = nil
        config.timeoutIntervalForResource = 5
        let session = URLSession(configuration: config, delegate: SafeRedirects(.none), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let original = URLRequest(url: try WebAddress.checked("https://custom.example.invalid/rules/index.json"))
        for category: RequestCategory in [.ruleIndex, .customRepository, .ruleFile, .search, .customRepository] {
            let (bytes, response) = try await SafeRedirects.bytes(for: original, in: session, scope: .init(managed: category))
            defer { bytes.task.cancel() }
            let allowed = category == .customRepository
            #expect((response as? HTTPURLResponse)?.statusCode == (allowed ? 200 : 302))
            #expect(response.url?.lastPathComponent == (allowed ? "current.json" : "index.json"))
        }
        for kind in ["persons", "characters"] {
            let url = try WebAddress.checked("https://api.bgm.tv/v0/\(kind)/42/image?type=medium")
            let image = ArtworkRequestScheduler.imageRequest(url)
            for category: RequestCategory in [.artwork, .customRepository, .unknown, .publicCatalog] {
                let (bytes, response) = try await SafeRedirects.bytes(for: image, in: session, scope: .init(managed: category))
                defer { bytes.task.cancel() }
                let allowed = kind == "persons" && category == .artwork
                #expect((response as? HTTPURLResponse)?.statusCode == (allowed ? 200 : 302))
                #expect(response.url?.host == (allowed ? "lain.bgm.tv" : "api.bgm.tv"))
            }
        }
    }

    @Test func failuresDoNotLeakUnderlyingFields() {
        let sensitive = "https://secret.example.org/search?q=fixture"
        let error = URLError(.serverCertificateUntrusted, userInfo: [NSLocalizedDescriptionKey: sensitive])
        #expect(NetworkFailure.classify(error).kind == .tls)
        #expect(!readableError(error).contains("secret"))
        #expect(!NetworkFailure.classify(error).permitsAlternate)
        #expect(NetworkFailure.classify(CancellationError()).kind == .cancelled)
        #expect(NetworkFailure.classify(URLError(.cannotFindHost)).kind == .dns)
        #expect(NetworkFailure.classify(URLError(.timedOut), proxy: true).localizedDescription.contains("指定代理"))
        for value in [401, 403, 407, 429] { #expect(!NetworkFailure.http(value).permitsAlternate) }
        for value in [502, 503, 504] {
            #expect(NetworkFailure.http(value).transient)
            #expect(!NetworkFailure.http(value).connectionFailure)
        }
        #expect(NetworkFailure.http(429, retryAfter: "120").retryAfter == .seconds(120))
        #expect(NetworkFailure.http(429, retryAfter: "invalid").retryAfter == .seconds(60))
        #expect(
            NetworkFailure.http(
                429, retryAfter: "Thu, 01 Jan 1970 00:01:30 GMT",
                now: Date(timeIntervalSince1970: 10)
            ).retryAfter == .seconds(80))
    }
}

/// Intercept every request in one ephemeral test session. No global registration or sockets.
private final class ManagedRedirect: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let redirect = ["index.json", "image"].contains(url.lastPathComponent)
        let next: URL
        if url.host == "api.bgm.tv",
            let image = URL(string: "https://lain.bgm.tv/r/400/pic/crt/l/ab/cd/42_prsn_AbC12.jpg")
        {
            next = image
        } else {
            next = url.deletingLastPathComponent().appendingPathComponent("current.json")
        }
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: redirect ? 302 : 200, httpVersion: "HTTP/1.1",
                headerFields: redirect ? ["Location": next.absoluteString] : [:])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        if redirect {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: next), redirectResponse: response)
        }
        // A client refusing the redirect must still receive the original 302.
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
