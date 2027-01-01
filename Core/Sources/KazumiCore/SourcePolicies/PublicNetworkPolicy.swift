import Foundation

extension CatalogRouting {
    public static let shared = CatalogRouting()

    public convenience init(_ selection: CatalogRoute = .system) {
        self.init(selection, policy: .publicSources)
    }
}

extension HTTPClient {
    public static let shared = HTTPClient()

    public convenience init(
        temporaryCookies: Bool = false, privateSession: Bool = false, routing: CatalogRouting = .shared
    ) {
        self.init(
            temporaryCookies: temporaryCookies, privateSession: privateSession, routing: routing, transport: nil)
    }
}

extension NetworkPolicy {
    static let publicSources = NetworkPolicy(
        proxyOrigins: PublicResourcePolicy.proxyOrigins,
        candidateLimit: { [.ruleIndex, .ruleFile].contains($0) ? PublicResourcePolicy.ruleCandidateLimit : 3 },
        permits: PublicResourcePolicy.permits,
        redirects: { SafeRedirects.Scope(managed: $0) },
        diagnosticTarget: diagnosticTargetForRequest)

    private static func diagnosticTargetForRequest(
        _ category: RequestCategory?, _ request: URLRequest
    ) -> (NetworkDiagnostic.Target, NetworkDiagnostic.Step)? {
        let target: NetworkDiagnostic.Target
        switch category {
        case .publicCatalog: target = request.url?.host == "api.bgm.tv" ? .catalog : .catalogMirror
        case .artwork: target = request.url?.host == "wsrv.nl" ? .accelerated : .original
        case .ruleIndex, .ruleFile:
            guard let source = RuleEndpoint.allCases.first(where: { $0.host == request.url?.host })
            else { return nil }
            target = .init(source)
        case .customRepository: target = .custom
        default: return nil
        }
        let step: NetworkDiagnostic.Step
        switch category {
        case .publicCatalog: step = .calendar
        case .artwork: step = target == .accelerated ? .accelerated : .original
        case .ruleIndex: step = .index
        case .ruleFile: step = .rule
        case .customRepository: step = request.url?.lastPathComponent == "index.json" ? .index : .rule
        default: return nil
        }
        return (target, step)
    }
}

extension NetworkDiagnostic.Target {
    init(_ source: RuleEndpoint?) {
        switch source {
        case .raw: self = .github
        case .gitCode: self = .gitCode
        case .jsDelivr: self = .jsDelivr
        case .ghProxy: self = .ghProxy
        case .ghFast: self = .ghFast
        case nil: self = .custom
        }
    }
}

extension SafeRedirects.Scope {
    init(managed category: RequestCategory) {
        switch category {
        case .artwork: self = .validated(PublicResourcePolicy.redirect)
        case .customRepository: self = .sameOrigin
        default: self = .none
        }
    }
}

extension RequestCategory {
    func allowsAlternates(for request: URLRequest) -> Bool {
        NetworkPolicy.publicSources.allowsAlternates(self, for: request)
    }
}
