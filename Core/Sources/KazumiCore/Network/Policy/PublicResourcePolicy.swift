import Foundation

enum PublicResourcePolicy {
    static let ruleRoot = "https://raw.githubusercontent.com/Predidit/KazumiRules/main/"
    static let proxyOrigins: Set<String> = ["api.bgm.tv", "next.bgm.tv", "lain.bgm.tv", "raw.githubusercontent.com"]
    static let ruleCandidateLimit = RuleEndpoint.allCases.count

    static func permits(_ category: RequestCategory, url: URL) -> Bool {
        switch category {
        case .publicCatalog, .publicEpisodes:
            return allowsPublicMetadata(url, category)
        case .artwork:
            return PublicImageID(url) != nil
        case .ruleIndex, .ruleFile:
            guard url.query == nil, url.deletingLastPathComponent().absoluteString == ruleRoot,
                url.pathExtension == "json", let name = url.lastPathComponent.nonEmpty,
                !name.contains(where: { "/\\%?#".contains($0) || $0.isNewline }), !name.contains(".."),
                (try? RuleEndpoint.raw.request(name).url) == url
            else { return false }
            return (url.lastPathComponent == "index.json") == (category == .ruleIndex)
        default: return false
        }
    }

    static func imageRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        return request
    }

    /// The Bangumi image API can return a CDN address. Accept only a matching,
    /// unsigned public file. Build a new request rather than copying headers.
    static func redirect(_ original: URLRequest, to url: URL) -> URLRequest? {
        guard let from = original.url, from.host == "api.bgm.tv", url.host == "lain.bgm.tv",
            original.value(forHTTPHeaderField: "Accept") == "image/*",
            RequestCategory.artwork.allowsAlternates(for: original)
        else { return nil }
        var next = imageRequest(url)
        guard RequestCategory.artwork.allowsAlternates(for: next),
            let expected = PublicImageID(from), PublicImageID(url) == expected
        else { return nil }
        next.cachePolicy = original.cachePolicy
        next.timeoutInterval = original.timeoutInterval
        return next
    }


    private static func allowsPublicMetadata(_ url: URL, _ category: RequestCategory) -> Bool {
        let path = url.path(percentEncoded: true)
        guard !path.contains("%"), !path.contains("//"),
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return false }
        let items = components.queryItems ?? []
        let names = Set(items.map(\.name))
        guard names.count == items.count,
            items.allSatisfy({ item in
                guard let raw = item.value else { return false }
                if item.name == "sort" { return ["date", "rank"].contains(raw) }
                return raw.count <= 9 && raw.isASCIIDigits
            })
        else { return false }
        if category == .publicEpisodes {
            return url.host == "api.bgm.tv" && path == "/v0/episodes" && names.contains("subject_id")
                && names.isSubset(of: ["subject_id", "type", "limit", "offset"])
        }
        if url.host == "next.bgm.tv" {
            return path == "/p1/trending/subjects" && names.isSubset(of: ["type", "limit", "offset"])
        }
        guard url.host == "api.bgm.tv" else { return false }
        if path == "/v0/subjects" {
            return names.isSubset(of: ["type", "sort", "year", "month", "limit", "offset"])
        }
        guard items.isEmpty else { return false }
        if path == "/calendar" { return true }
        let parts = path.split(separator: "/")
        return (parts.count == 3 || parts.count == 4) && parts[0] == "v0" && parts[1] == "subjects"
            && parts[2].isASCIIDigits
            && (parts.count == 3 || ["subjects", "persons", "characters"].contains(parts[3]))
    }
}

/// The API route and the public CDN filename must identify the same resource.
/// Characters and people can share the crt directory, but not the type marker.
public enum PublicImageID: Equatable, Sendable {
    case subject(Int), character(Int), person(Int)

    public init?(_ url: URL) {
        let path = url.path(percentEncoded: true)
        guard WebAddress.allowed(url), url.port == nil, url.fragment == nil,
            !path.contains("%"), !path.contains("//"), !path.contains(".."), !path.hasSuffix("/")
        else {
            return nil
        }
        var parts = path.split(separator: "/")
        if url.host == "api.bgm.tv" {
            guard parts.count == 4, parts[0] == "v0", parts[3] == "image",
                let id = Self.number(parts[2]),
                ["type=small", "type=medium", "type=large", "type=common", "type=grid"].contains(url.query ?? "")
            else { return nil }
            switch parts[1] {
            case "subjects": self = .subject(id)
            case "characters": self = .character(id)
            case "persons": self = .person(id)
            default: return nil
            }
            return
        }
        guard url.host == "lain.bgm.tv", url.query == nil else { return nil }
        if parts.first == "r" {
            guard parts.count == 8 else { return nil }
            let dimensions = parts[1].split(separator: "x", omittingEmptySubsequences: false)
            guard (1...2).contains(dimensions.count),
                dimensions.allSatisfy({ $0.count <= 4 && Self.number($0) != nil })
            else { return nil }
            parts.removeFirst(2)
        }
        guard parts.count == 6, parts[0] == "pic", ["s", "m", "l", "c", "g"].contains(parts[2]),
            parts[3].count == 2, parts[4].count == 2, (parts[3] + parts[4]).allSatisfy(\.isHexDigit)
        else { return nil }
        let name = parts[5].split(separator: ".", omittingEmptySubsequences: false)
        guard name.count == 2, ["jpg", "jpeg", "png", "webp"].contains(name[1].lowercased()) else { return nil }
        let fields = name[0].split(separator: "_", omittingEmptySubsequences: false)
        guard (1...3).contains(fields.count), let id = Self.number(fields[0]) else { return nil }
        if fields.count > 1 {
            let suffix = fields[fields.count - 1]
            guard (1...12).contains(suffix.count),
                suffix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
            else { return nil }
        }
        let marker = fields.count == 3 ? fields[1] : nil
        switch (parts[1], marker) {
        case ("cover", nil): self = .subject(id)
        case ("crt", nil), ("crt", "crt"): self = .character(id)
        case ("mono", nil), ("mono", "prsn"), ("crt", "prsn"): self = .person(id)
        default: return nil
        }
    }

    private static func number(_ value: Substring) -> Int? {
        guard value.count <= 10, value.first != "0", value.isASCIIDigits else { return nil }
        return Int(value)
    }
}

private extension StringProtocol {
    var isASCIIDigits: Bool { !isEmpty && utf8.allSatisfy { (48...57).contains($0) } }
}
