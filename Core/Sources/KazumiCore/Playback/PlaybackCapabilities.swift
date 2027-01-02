/// Each candidate has its own runtime check. A playable MP4 does not by
/// itself qualify the same codecs for a segmented stream.
public struct PlaybackCapabilities: Sendable {
    public struct Pair: Sendable, Equatable {
        public let video: String
        public let audio: String

        var mime: String {
            let picture = video == "hevc" ? "hvc1.1.6.L93.B0" : "avc1.42E01E"
            let sound = audio == "ac3" ? "ac-3" : audio == "eac3" ? "ec-3" : "mp4a.40.2"
            return "video/mp4; codecs=\"\(picture),\(sound)\""
        }
    }

    private static let candidates: [Pair] = [
        .init(video: "h264", audio: "aac"), .init(video: "hevc", audio: "aac"),
        .init(video: "h264", audio: "ac3"), .init(video: "h264", audio: "eac3"),
        .init(video: "hevc", audio: "ac3"), .init(video: "hevc", audio: "eac3"),
    ]
    let progressive: [Pair]
    let fragmented: [Pair]

    public init(fragmentedVerified: Bool, playable: (String) -> Bool) {
        progressive = Self.candidates.filter { playable($0.mime) }
        fragmented = fragmentedVerified ? progressive : []
    }

    func fragmentedPair(video: String, audio: String, channels: Int) -> Pair? {
        let surround = channels == 6 && (audio == "ac3" || audio == "eac3")
        guard (1...2).contains(channels) || surround else { return nil }
        return fragmented.first { $0.video == video && $0.audio == audio }
    }

    public static let baseline = Self(fragmentedVerified: false) { $0.contains("mp4a.40.2") }

    public static func progressiveFile(_ ext: String, includeQuickTime: Bool = true) -> Bool {
        switch ext.lowercased() {
        case "mp4", "m4v": true
        case "mov": includeQuickTime
        default: false
        }
    }

    /// Other local codecs keep their existing dedicated validation.
    public func allowsLocalRemux(video: MatroskaMovie.Codec, audio: MatroskaMovie.Codec) -> Bool {
        guard video == .avc || video == .hevc, [.aac, .ac3, .eac3].contains(audio) else { return true }
        return progressive.contains(Pair(video: video == .avc ? "h264" : "hevc",
                                         audio: audio == .aac ? "aac" : audio == .ac3 ? "ac3" : "eac3"))
    }
}
