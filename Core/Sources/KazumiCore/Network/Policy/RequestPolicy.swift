import Foundation

public enum RequestCategory: Sendable, Hashable {
    case publicCatalog, publicEpisodes, search, artwork, ruleIndex, ruleFile, customRepository, ruleSite
    case account, signedRequest, personalMedia, webDAV, playback, download, unknown

    /// This is a ceiling. Each adapter also has to validate the source resource
    /// and build a new request for an explicitly approved destination.
    func allowsAlternates(for request: URLRequest) -> Bool {
        guard request.httpMethod == "GET", request.httpBody == nil, request.httpBodyStream == nil,
            let url = request.url, WebAddress.allowed(url), url.port == nil, url.fragment == nil,
            request.allHTTPHeaderFields?.keys.allSatisfy({
                ["accept", "accept-language", "user-agent", "cache-control"].contains($0.lowercased())
            }) != false
        else { return false }
        return PublicResourcePolicy.permits(self, url: url)
    }
}
