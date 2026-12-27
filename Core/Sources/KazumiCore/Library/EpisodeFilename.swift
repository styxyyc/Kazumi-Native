import Foundation

/// An optional hint for the folder preview. File names are never sent to a
/// catalog or rewritten. Ambiguous multi-episode files need a manual choice.
public struct EpisodeFilename: Equatable, Sendable {
    public let number: Int
    public let season: Int?
    public let title: String?

    private static let marks = try? NSRegularExpression(
        pattern:
            #"(?<![A-Za-z0-9])(?:S([0-9]{1,3})[ ._-]*)?(?:Episode|EP|E)[ ._-]?([0-9]{1,4})(?![A-Za-z0-9])|第\s*([0-9]{1,4})\s*[集话話回]|[\[【]([0-9]{1,3})[\]】]"#,
        options: [.caseInsensitive])
    private static let loose = try? NSRegularExpression(
        pattern: #"(?:^|[\s_-])([0-9]{1,3})(?=$|[\s_]*[·|－–—-][\s_]*[^\s0-9])"#)

    public init?(_ filename: String) {
        guard filename.utf8.count <= 1024, !filename.contains("/"),
            let dot = filename.lastIndex(of: "."), dot != filename.startIndex,
            let marks = Self.marks, let loose = Self.loose
        else { return nil }
        let stem = String(filename[..<dot])
            .folding(options: .widthInsensitive, locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(stem.startIndex..., in: stem)
        let explicit = marks.matches(in: stem, range: range)
        let matches = explicit.isEmpty ? loose.matches(in: stem, range: range) : explicit
        guard matches.count == 1, let match = matches.first, let part = Range(match.range, in: stem) else {
            return nil
        }
        func integer(_ group: Int) -> Int? {
            guard let r = Range(match.range(at: group), in: stem) else { return nil }
            return Int(stem[r])
        }
        var season: Int?
        let ordinal: Int?
        if explicit.isEmpty {
            ordinal = integer(1)
        } else {
            season = integer(1)
            ordinal = integer(2) ?? integer(3) ?? integer(4)
        }
        guard let ordinal, ordinal > 0 else { return nil }
        let prefix = stem[..<part.lowerBound]
        let tail = String(stem[part.upperBound...])
        guard prefix.firstMatch(of: /[0-9]\s*[-~–—至]\s*$/) == nil,
            tail.firstMatch(of: /^\s*[-~–—至]\s*[0-9]/) == nil
        else { return nil }
        if tail.firstMatch(of: /^\.[0-9]/) != nil
            && tail.lowercased().firstMatch(of: /^\.(?:360|480|540|576|720|1080|1440|2160|4320)[pi](?:[._ -]|$)/)
                == nil
        {
            return nil
        }
        if explicit.isEmpty || integer(4) != nil {
            // Reject common resolution suffixes and dates like 2026-11-02.
            guard ![240, 360, 480, 540, 576, 720, 960].contains(ordinal),
                prefix.firstMatch(of: /[0-9][ ._-]*$/) == nil
            else { return nil }
        }
        self.number = ordinal
        self.season = season
        self.title = Self.descriptiveTitle(tail)
    }

    private static let tags: Set<Substring> = [
        "hevc", "avc", "av1", "h264", "h265", "x264", "x265", "hdr", "hdr10", "sdr", "dv", "flac", "aac",
        "ac3", "eac3", "dts", "opus", "bd", "bdrip", "brrip", "webrip", "webdl", "bluray", "rip",
        "chs", "cht", "eng", "jpn", "简体", "简中", "繁体", "繁中", "双语", "双语字幕",
    ]

    /// A codec, release tag or language is not a descriptive episode name.
    /// Prefer keeping a filename to shortening it to a misleading title.
    private static func descriptiveTitle(_ tail: String) -> String? {
        guard tail.firstMatch(of: /^(?:[\s_]*[·|－–—-][\s_]*|\s+)/) != nil else { return nil }
        let name = tail.trimmingCharacters(in: CharacterSet(charactersIn: " \t_·|－-–—"))
        let lower = name.lowercased()
        guard let first = name.first, first.isLetter, name.firstMatch(of: /[._\[\]()【】]/) == nil,
            lower.firstMatch(of: /(?:^|[\s-])(?:web-dl|blu-ray|zh-hans|zh-hant|[0-9]{3,4}p|[0-9]+bit)(?:$|[\s-])/)
                == nil,
            !lower.split(whereSeparator: { $0.isWhitespace || $0 == "-" }).contains(where: tags.contains)
        else {
            return nil
        }
        return name
    }
}

public extension SavedFile {
    /// Keep the exact source name in storage, even for an abbreviated playback title.
    func episodeTitle(for number: Int) -> String {
        guard !downloaded, let hint = EpisodeFilename(displayName), hint.number == number,
            let title = hint.title
        else { return displayName }
        return title
    }
}
