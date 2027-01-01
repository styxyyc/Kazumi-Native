import Foundation

public enum RequestCategory: Sendable, Hashable {
    case publicCatalog, publicEpisodes, search, artwork, ruleIndex, ruleFile, customRepository, ruleSite
    case account, signedRequest, personalMedia, webDAV, playback, download, unknown

    /// This is a ceiling. Each adapter also has to validate the source resource
    /// and build a new request for an explicitly approved destination.
    func isEligible(_ request: URLRequest) -> Bool {
        guard request.httpMethod == "GET", request.httpBody == nil, request.httpBodyStream == nil,
            let url = request.url, WebAddress.allowed(url), url.port == nil, url.fragment == nil,
            request.allHTTPHeaderFields?.keys.allSatisfy({
                ["accept", "accept-language", "user-agent", "cache-control"].contains($0.lowercased())
            }) != false
        else { return false }
        return true
    }
}

struct NetworkPolicy: Sendable {
    let proxyOrigins: Set<String>
    let candidateLimit: @Sendable (RequestCategory) -> Int
    let permits: @Sendable (RequestCategory, URL) -> Bool
    let redirects: @Sendable (RequestCategory) -> SafeRedirects.Scope
    let diagnosticTarget: @Sendable (RequestCategory?, URLRequest) -> (NetworkDiagnostic.Target, NetworkDiagnostic.Step)?

    func allowsAlternates(_ category: RequestCategory, for request: URLRequest) -> Bool {
        guard category.isEligible(request), let url = request.url else { return false }
        return permits(category, url)
    }
}
