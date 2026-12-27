import Foundation

/// One-time, in-memory x-callback-url ticket. Never accept progress for an arbitrary title.
public struct InfuseTicket: Sendable {
    public let id: UUID
    public let media: URL
    public let link: URL
    public enum Outcome: Equatable, Sendable { case closed(seconds: Int), failed }

    public init(url: URL, title: String, seconds: Double, subtitle: URL? = nil) throws {
        guard WebAddress.allowed(url), !url.isFileURL, seconds.isFinite, (0..<1_000_000_000).contains(seconds)
        else { throw MediaError.badAddress }
        let token = UUID()
        id = token
        media = url
        let name = String(title.prefix(180)).replacingOccurrences(of: "/", with: "-")
        var query = [
            "url": url.absoluteString, "position": String(Int(seconds)),
            "filename": name + (url.pathExtension.isEmpty ? "" : "." + url.pathExtension),
            "x-success": "kazumi-native://infuse/success/\(token.uuidString)",
            "x-error": "kazumi-native://infuse/error/\(token.uuidString)",
        ]
        if let subtitle {
            guard WebAddress.allowed(subtitle) else { throw MediaError.badAddress }
            query["sub"] = subtitle.absoluteString
        }
        guard var target = URLComponents(string: "infuse://x-callback-url/play") else {
            throw MediaError.badAddress
        }
        target.percentEncodedQueryItems = ["url", "position", "filename", "sub", "x-success", "x-error"].compactMap
        { key in
            query[key].map { URLQueryItem(name: key, value: $0.queryEncoded) }
        }
        guard let link = target.url else { throw MediaError.badAddress }
        self.link = link
    }

    public func callback(_ url: URL) -> Outcome? {
        guard url.scheme == "kazumi-native", url.host == "infuse",
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            url.lastPathComponent == id.uuidString
        else { return nil }
        if parts.path == "/error/\(id.uuidString)" { return .failed }
        guard parts.path == "/success/\(id.uuidString)",
            let played = parts.queryItems?.first(where: { $0.name == "lastPlayedUrl" })?.value,
            played == media.absoluteString,
            let time = parts.queryItems?.first(where: { $0.name == "position" })?.value, let seconds = Int(time),
            (0...604800).contains(seconds)
        else { return nil }
        return .closed(seconds: seconds)
    }
}
