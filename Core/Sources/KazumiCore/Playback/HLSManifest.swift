import Foundation

/// Every local path represents one specific object, optionally one exact
/// byte range. The player cannot choose a new upstream URL or expand a range.
struct HLSResource: Hashable, Sendable {
    enum Kind: Sendable { case playlist, initialization, fragment, segment, captions }
    enum Track: Sendable { case video, audio, text }
    let url: URL
    let kind: Kind
    let track: Track
    let bytes: Range<Int>?
    let depth: Int
    // A CDN cannot regain a site's cookies by linking back to its host.
    let siteContext: Bool
    var coversResume = false

    init(
        _ url: URL, kind: Kind = .playlist, track: Track = .video, bytes: Range<Int>? = nil, depth: Int = 0,
        siteContext: Bool = true
    ) {
        self.url = url
        self.kind = kind
        self.track = track
        self.bytes = bytes
        self.depth = depth
        self.siteContext = siteContext
    }

    var limit: Int {
        switch kind {
        case .playlist, .captions: 1 << 20
        case .initialization: 3 << 20
        case .fragment, .segment: 12 << 20
        }
    }
    var suffix: String {
        switch kind {
        case .playlist: "m3u8"
        case .initialization: "mp4"
        case .fragment: "m4s"
        case .segment: track == .audio ? "aac" : "ts"
        case .captions: "vtt"
        }
    }
    var stage: PlaybackStage { kind == .playlist ? .manifest : .segment }
}

/// Accept a closed set of VOD tags. Serialize known attributes ourselves so
/// neither a future URI-bearing tag nor a comment can escape to AVFoundation.
struct HLSManifest {
    private static let invalid = PlaybackFailure(.manifest, .init(.manifest))
    private static let denied = PlaybackFailure(.manifest, .init(.policy))
    private static let media: Set<String> = [
        "TYPE", "URI", "GROUP-ID", "LANGUAGE", "ASSOC-LANGUAGE", "NAME", "DEFAULT", "AUTOSELECT",
        "FORCED", "INSTREAM-ID", "CHARACTERISTICS", "CHANNELS",
    ]
    private static let stream: Set<String> = [
        "BANDWIDTH", "AVERAGE-BANDWIDTH", "CODECS", "RESOLUTION", "FRAME-RATE", "HDCP-LEVEL", "AUDIO", "VIDEO",
        "SUBTITLES", "CLOSED-CAPTIONS", "VIDEO-RANGE", "SCORE",
    ]
    private let parent: HLSResource
    private let base: URL
    private let grant: HLSGrant?
    private var master = false
    private var media = false
    private var mapped = false
    private var nextStream = false
    private var nextDuration: Double?
    private var elapsed = 0.0
    private var byteRange: String?
    private var previous: HLSResource?
    private var ended = false
    private var target = false
    private var streamCount = 0
    private var segmentCount = 0

    private init(parent: HLSResource, base: URL, grant: HLSGrant?) {
        self.grant = grant
        self.parent = parent
        self.base = base
    }

    /// base is the final verified response URL, including same-origin redirects.
    static func rewrite(
        _ data: Data, parent: HLSResource, base: URL, grant: HLSGrant? = nil,
        register: (HLSResource) throws -> String
    ) throws -> Data {
        guard parent.kind == .playlist, data.count <= parent.limit, parent.depth <= 3,
            grant?.sameOrigin(parent.url, base) ?? WebAddress.sameOrigin(parent.url, base),
            let text = String(data: data, encoding: .utf8)
        else { throw invalid }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(
            separator: "\n", omittingEmptySubsequences: false)
        guard lines.first == "#EXTM3U", lines.count <= 16384 else { throw invalid }
        var parser = Self(parent: parent, base: base, grant: grant)
        var result = "#EXTM3U\n"
        for input in lines.dropFirst() where !input.isEmpty {
            try Task.checkCancellation()
            guard input.utf8.count <= 16384,
                !input.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            else { throw invalid }
            if input.hasPrefix("#") && !input.hasPrefix("#EXT") { continue }
            guard !parser.ended else { throw invalid }
            if let output = try parser.line(String(input), register: register) {
                result += output + "\n"
            }
            guard !(parser.media && parser.master) else { throw invalid }
        }
        guard !parser.nextStream, parser.nextDuration == nil, parser.byteRange == nil,
            parser.master ? parser.streamCount > 0 : (parser.target && parser.ended && parser.segmentCount > 0),
            result.utf8.count <= parent.limit
        else { throw invalid }
        return Data(result.utf8)
    }

    private func resolve(_ raw: String) throws -> URL {
        guard !raw.isEmpty, !raw.contains("{$"), !raw.contains("\\"), !raw.contains("\""),
            !raw.contains(where: \.isWhitespace), let url = URL(string: raw, relativeTo: base)?.absoluteURL,
            url.fragment == nil, url.absoluteString.utf8.count <= 16384,
            WebAddress.sameOrigin(base, url) || grant?.permits(url) == true
        else { throw Self.denied }
        return url
    }

    private func resource(
        _ raw: String, kind: HLSResource.Kind, track: HLSResource.Track,
        range: String? = nil
    ) throws -> HLSResource {
        let url = try resolve(raw)
        let depth = parent.depth + (kind == .playlist ? 1 : 0)
        guard depth <= 3, url != base || kind != .playlist else { throw Self.invalid }
        var slice: Range<Int>?
        if let range {
            let pair = range.split(separator: "@", omittingEmptySubsequences: false)
            guard (1...2).contains(pair.count), let size = Int(pair[0]), size > 0, size <= 12 << 20 else {
                throw Self.invalid
            }
            let start: Int?
            if pair.count == 2 {
                start = Int(pair[1])
            } else if let previous, previous.url == url, previous.kind == kind {
                start = previous.bytes?.upperBound
            } else {
                start = nil
            }
            guard let start, start >= 0, start <= Int.max - size else { throw Self.invalid }
            slice = start..<(start + size)
        }
        let item = HLSResource(
            url, kind: kind, track: track, bytes: slice, depth: depth,
            siteContext: parent.siteContext && WebAddress.sameOrigin(base, url))
        guard (slice?.count ?? 0) <= item.limit else { throw Self.invalid }
        return item
    }

    private mutating func line(_ raw: String, register: (HLSResource) throws -> String) throws -> String? {
        if !raw.hasPrefix("#") {
            if nextStream {
                nextStream = false
                streamCount += 1
                return try register(resource(raw, kind: .playlist, track: parent.track))
            }
            guard let duration = nextDuration else { throw Self.invalid }
            let kind: HLSResource.Kind = mapped ? .fragment : (parent.track == .text ? .captions : .segment)
            var item = try resource(raw, kind: kind, track: parent.track, range: byteRange)
            if parent.track == .video, let point = grant?.resumeAt {
                item.coversResume = elapsed <= point && point < elapsed + duration
            }
            elapsed += duration
            nextDuration = nil
            byteRange = nil
            previous = item
            segmentCount += 1
            return try register(item)
        }
        guard !nextStream else { throw Self.invalid }
        let parts = raw.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let name = String(parts[0])
        let value = parts.count == 2 ? String(parts[1]) : ""
        switch name {
        case "#EXT-X-MEDIA":
            master = true
            var attrs = try Attributes(value, allowed: Self.media)
            let track: HLSResource.Track
            switch attrs.values["TYPE"] {
            case "SUBTITLES": track = .text
            case "AUDIO": track = .audio
            case "VIDEO": track = .video
            case "CLOSED-CAPTIONS":
                guard attrs.values["URI"] == nil else { throw Self.invalid }
                return name + ":" + attrs.text
            default: throw Self.invalid
            }
            if let uri = try attrs.unquote("URI") {
                let local = try register(resource(uri, kind: .playlist, track: track))
                attrs.values["URI"] = "\"\(local)\""
            } else if track == .text {
                throw Self.invalid
            }
            return name + ":" + attrs.text
        case "#EXT-X-STREAM-INF":
            master = true
            let attrs = try Attributes(value, allowed: Self.stream)
            guard let speed = attrs.values["BANDWIDTH"], let number = Int(speed), number > 0 else {
                throw Self.invalid
            }
            nextStream = true
            return name + ":" + attrs.text
        case "#EXT-X-I-FRAME-STREAM-INF":
            master = true
            var attrs = try Attributes(value, allowed: Self.stream.union(["URI"]))
            guard let uri = try attrs.unquote("URI") else { throw Self.invalid }
            let local = try register(resource(uri, kind: .playlist, track: .video))
            attrs.values["URI"] = "\"\(local)\""
            return name + ":" + attrs.text
        case "#EXT-X-MAP":
            media = true
            let attrs = try Attributes(value, allowed: ["URI", "BYTERANGE"])
            guard let uri = try attrs.unquote("URI") else { throw Self.invalid }
            let item = try resource(
                uri, kind: .initialization, track: parent.track, range: attrs.unquote("BYTERANGE"))
            mapped = true
            return name + ":URI=\"\(try register(item))\""
        case "#EXT-X-BYTERANGE":
            media = true
            guard byteRange == nil else { throw Self.invalid }
            byteRange = value
            return nil
        case "#EXTINF":
            media = true
            guard nextDuration == nil,
                let label = value.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).first,
                let duration = Double(label), duration.isFinite, duration > 0, duration < 86400
            else { throw Self.invalid }
            nextDuration = duration
            return "#EXTINF:\(label),"
        case "#EXT-X-TARGETDURATION", "#EXT-X-VERSION", "#EXT-X-MEDIA-SEQUENCE", "#EXT-X-DISCONTINUITY-SEQUENCE":
            guard let number = Int(value), number >= 0 else { throw Self.invalid }
            if name != "#EXT-X-VERSION" { media = true }
            if name == "#EXT-X-TARGETDURATION" {
                guard !target, number > 0 else { throw Self.invalid }
                target = true
            }
        case "#EXT-X-INDEPENDENT-SEGMENTS", "#EXT-X-DISCONTINUITY", "#EXT-X-I-FRAMES-ONLY", "#EXT-X-ENDLIST":
            guard raw == name else { throw Self.invalid }
            if name != "#EXT-X-INDEPENDENT-SEGMENTS" { media = true }
            if name == "#EXT-X-ENDLIST" { ended = true }
        case "#EXT-X-ALLOW-CACHE":
            guard value == "YES" || value == "NO" else { throw Self.invalid }
            return nil
        case "#EXT-X-KEY":
            guard value == "METHOD=NONE" else { throw Self.denied }
        case "#EXT-X-PLAYLIST-TYPE":
            media = true
            guard value == "VOD" else { throw Self.denied }
        case "#EXT-X-PROGRAM-DATE-TIME":
            guard value.count <= 64, value.allSatisfy({ $0.isNumber || "T:-+.Z".contains($0) }) else {
                throw Self.invalid
            }
        case "#EXT-X-START":
            let attrs = try Attributes(value, allowed: ["TIME-OFFSET", "PRECISE"])
            return name + ":" + attrs.text
        default:
            // Includes interstitials, keys, content steering, variables and LL-HLS.
            throw Self.denied
        }
        return raw
    }

    /// Parse quoted commas in CODECS and NAME without accepting duplicate
    /// attributes or a second URI interpreted differently by the player.
    private struct Attributes {
        var values: [String: String] = [:]
        var text: String {
            values.keys.sorted().map { $0 + "=" + (values[$0] ?? "") }.joined(separator: ",")
        }

        init(_ input: String, allowed: Set<String>) throws {
            var rest = input[...]
            while !rest.isEmpty {
                guard let split = rest.firstIndex(of: "=") else { throw invalid }
                let name = String(rest[..<split])
                guard allowed.contains(name), values[name] == nil else { throw denied }
                rest = rest[rest.index(after: split)...]
                let value: String
                if rest.first == "\"" {
                    guard let end = rest.dropFirst().firstIndex(of: "\"") else { throw invalid }
                    value = String(rest[...end])
                    rest = rest[rest.index(after: end)...]
                } else {
                    let part = rest.prefix { $0 != "," }
                    guard !part.isEmpty, !part.contains("\""), !part.contains("="),
                        !part.contains(where: \.isWhitespace)
                    else { throw invalid }
                    value = String(part)
                    rest = rest.dropFirst(part.count)
                }
                guard !value.contains("\\"), !value.contains("{$"),
                    name == "URI" || !value.contains("://")
                else { throw denied }
                values[name] = value
                if !rest.isEmpty {
                    guard rest.removeFirst() == ",", !rest.isEmpty else { throw invalid }
                }
            }
        }

        func unquote(_ name: String) throws -> String? {
            guard let raw = values[name] else { return nil }
            guard raw.count > 2, raw.hasPrefix("\""), raw.hasSuffix("\"") else { throw invalid }
            return String(raw.dropFirst().dropLast())
        }
    }
}
