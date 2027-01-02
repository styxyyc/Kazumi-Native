import Foundation

struct EmbyProfile {
    typealias Pair = PlaybackCapabilities.Pair
    let direct: [Pair]
    let preferred: Pair?
    let preferTS: Bool

    init(_ capabilities: PlaybackCapabilities, source: EmbySource?, audio: Int?, subtitle: Int?, compatible: Bool) {
        let container = source?.Container
        let streams = source?.MediaStreams ?? []
        let video = streams.first { $0.Type == "Video" }?.Codec?.lowercased()
        let sounds = streams.filter { $0.Type == "Audio" && $0.IsExternal != true }
        let track: EmbyTrack?
        if let audio { track = sounds.first { $0.Index == audio } }
        else { track = sounds.first { $0.IsDefault == true } ?? (sounds.count == 1 ? sounds.first : nil) }
        let codec = track?.Codec?.lowercased()
        let matches = capabilities.progressive.filter {
            (video == nil || video == $0.video) && (codec == nil || codec == $0.audio)
        }
        let mayOpen = container.map { PlaybackCapabilities.progressiveFile($0, includeQuickTime: false) } ?? true
        direct = !compatible && audio == nil && subtitle == nil && mayOpen && (track?.Channels ?? 2) <= 6
            ? matches : []
        // Copy is only a preference. The server may return a different rendition.
        if !compatible, subtitle == nil || subtitle == -1, let video, let codec,
           let channels = track?.Channels {
            preferred = capabilities.fragmentedPair(video: video, audio: codec, channels: channels)
            preferTS = preferred == nil && (1...2).contains(channels)
                && video == "h264" && codec == "aac" && !matches.isEmpty
        } else { preferred = nil; preferTS = false }
    }

    var requestsCopy: Bool { preferred != nil || preferTS }

    var device: [String: Any] {
        let files = direct.map {
            ["Type":"Video", "Container":"mp4,m4v", "VideoCodec":$0.video, "AudioCodec":$0.audio]
        }
        func stream(_ container: String, _ video: String, _ audio: String) -> [String:String] {
            ["Type":"Video", "Container":container, "Protocol":"hls", "VideoCodec":video,
             "AudioCodec":audio, "Context":"Streaming", "ManifestSubtitles":"none"]
        }
        var streams = [stream("ts", "h264", "aac")]
        if let preferred { streams.insert(stream("mp4", preferred.video, preferred.audio), at: 0) }
        return ["Name":"Kazumi Apple", "DirectPlayProfiles":files, "TranscodingProfiles":streams,
                "SubtitleProfiles":["srt","ass","ssa","pgssub","dvdsub","subrip","webvtt"]
                    .map { ["Format":$0, "Method":"Encode"] }]
    }
}
