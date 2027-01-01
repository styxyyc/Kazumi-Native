import Foundation

/// Only the winning, decoded public image may be written. Its owner commits
/// this value after checking the in-flight task and the cache generation.
struct ArtworkResponse: Sendable {
    let url: URL
    let bytes: Data
    let start: Date
    let expiry: Date

    private static let started = "KazumiArtworkStart"
    private static let deadline = "KazumiArtworkExpiry"
    static let lifetime: TimeInterval = 7 * 86400
    static let byteLimit = 8 << 20

    /// Matching a subject number alone is insufficient: a replaced cover has
    /// the same number. Preserve the complete revisioned filename and shards.
    /// These keys are only for URLCache. Never turn them into HTTP candidates.
    static func otherCoverSizes(_ url: URL) -> [URL] {
        guard case .subject = PublicImageID(url), url.host == "lain.bgm.tv",
            url.lastPathComponent.contains("_")
        else { return [] }
        let path = url.path(percentEncoded: true)
        let tail = path.split(separator: "/").suffix(3).joined(separator: "/")
        let paths = ["/pic/cover/l/", "/r/400/pic/cover/l/", "/pic/cover/c/", "/pic/cover/m/"]
        guard paths.contains(where: { $0 + tail == path }) else { return [] }
        return paths.compactMap { prefix in
            let variant = prefix + tail
            guard variant != path else { return nil }
            return URL(string: "https://lain.bgm.tv" + variant)
        }
    }

    func store(in cache: URLCache, now: Date) {
        guard start <= now, now < expiry, expiry.timeIntervalSince(start) <= Self.lifetime,
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil,
                headerFields: ["Cache-Control": "max-age=\(Int(expiry.timeIntervalSince(now)))"])
        else { return }
        // Do not copy server headers, cookies or intermediate redirect responses.
        let value = CachedURLResponse(
            response: response, data: bytes, userInfo: [Self.started: start, Self.deadline: expiry],
            storagePolicy: .allowed)
        cache.storeCachedResponse(value, for: PublicResourcePolicy.imageRequest(url))
    }

    static func read(_ url: URL, in cache: URLCache, now: Date) -> Self? {
        guard let entry = cache.cachedResponse(for: PublicResourcePolicy.imageRequest(url)),
            let response = entry.response as? HTTPURLResponse, response.statusCode == 200,
            response.url == url, !entry.data.isEmpty, entry.data.count <= byteLimit
        else { return nil }
        let start: Date
        let expiry: Date
        if let stored = entry.userInfo?[started] as? Date, let end = entry.userInfo?[deadline] as? Date {
            start = stored
            expiry = end
        } else {
            // Older versions populated URLCache through URLSession. Without
            // a trusted age bound, do not revive an undated entry indefinitely.
            let date = response.value(forHTTPHeaderField: "Date")
            guard let date, let time = NetworkFailure.httpDate(date) else { return nil }
            let payload = HTTPPayload(
                data: entry.data, cacheControl: response.value(forHTTPHeaderField: "Cache-Control"),
                age: response.value(forHTTPHeaderField: "Age"),
                expires: response.value(forHTTPHeaderField: "Expires"), serverDate: date)
            start = time
            expiry = payload.cacheExpiry(at: time) ?? time.addingTimeInterval(lifetime)
        }
        let end = min(expiry, start.addingTimeInterval(lifetime))
        guard start <= now, now < end else { return nil }
        return Self(url: url, bytes: entry.data, start: start, expiry: end)
    }
}
