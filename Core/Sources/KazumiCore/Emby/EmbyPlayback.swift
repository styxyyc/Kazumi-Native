import Foundation

public struct EmbyPlayback: Sendable {
    let item, source, session: String
    let audio, subtitle: Int?
    let account: EmbyAccount
    let media: URL
    let snapshot: NetworkSnapshot
    let method: String
    public let preferredStream: Bool
    public var canRecover: Bool { direct || preferredStream }
    public var direct: Bool { method != "Transcode" }
    public let seconds: Double
    public enum Event: String, Sendable { case start = "", progress = "/Progress", stop = "/Stopped" }
}

extension EmbyClient {
    public func negotiate(_ account: EmbyAccount, item: EmbyItem, source: String, audio: Int?,
                          subtitle: Int?, compatible: Bool, resumeAt: Double? = nil) async throws -> EmbyPlayback {
        struct Result: Decodable { let PlaySessionId: String; let MediaSources: [EmbySource] }
        guard Self.validID(item.id), Self.validID(source) else { throw EmbyFailure.incompatible }
        let profile = EmbyProfile(capabilities, source: item.MediaSources?.first { $0.id == source },
                                  audio: audio, subtitle: subtitle, compatible: compatible)
        let direct = !profile.direct.isEmpty
        let snapshot = routing.snapshot
        var body: [String:Any] = ["UserId":account.user, "MediaSourceId":source,
            "DeviceProfile":profile.device, "EnableDirectPlay":direct,
            "AllowAudioStreamCopy":profile.requestsCopy, "AllowVideoStreamCopy":profile.requestsCopy,
            "EnableDirectStream":!compatible, "EnableTranscoding":true, "StartTimeTicks":0,
            "MaxStreamingBitrate":80_000_000, "IsPlayback":true]
        body["AudioStreamIndex"] = profile.audioIndex
        body["SubtitleStreamIndex"] = subtitle
        let data = try await request(account, "Items/\(item.id)/PlaybackInfo",
            query: ["UserId":account.user,"MediaSourceId":source], body: body)
        let result = try JSONDecoder().decode(Result.self, from: data)
        guard let selected = result.MediaSources.first(where: { $0.id == source }),
            !result.PlaySessionId.isEmpty else { throw EmbyFailure.incompatible }
        let confirmed = EmbyProfile(capabilities, source: selected, audio: audio, subtitle: subtitle,
                                    compatible: compatible)
        let original = direct && selected.Container != nil && confirmed.direct.contains(where: profile.direct.contains)
            && (selected.SupportsDirectPlay == true || selected.SupportsDirectStream == true)
        let url: URL
        if original {
            url = try WebAddress.adding(["Static":"true","MediaSourceId":source,
                "PlaySessionId":result.PlaySessionId,"DeviceId":account.device.uuidString],
                to: account.root.appendingPathComponent("Videos/\(item.id)/stream.mp4"))
        } else {
            guard let raw = selected.TranscodingUrl else {
                guard profile.requestsCopy else { throw EmbyFailure.incompatible }
                try Task.checkCancellation()
                guard routing.snapshot.transportEpoch == snapshot.transportEpoch else { throw EmbyFailure.network }
                return try await negotiate(account, item: item, source: source, audio: audio, subtitle: subtitle,
                                           compatible: true, resumeAt: resumeAt)
            }
            url = try Self.playlist(raw, root: account.root)
        }
        return EmbyPlayback(item: item.id, source: source, session: result.PlaySessionId, audio: profile.audioIndex,
            subtitle: subtitle, account: account, media: url, snapshot: snapshot, method: original
                ? (selected.SupportsDirectPlay == true ? "DirectPlay" : "DirectStream") : "Transcode",
            preferredStream: !original && profile.requestsCopy,
            seconds: resumeAt ?? item.seconds)
    }

    static func playlist(_ raw: String, root: URL) throws -> URL {
        guard var parts = URLComponents(string: raw), parts.user == nil, parts.password == nil,
            parts.fragment == nil, !parts.path.split(separator: "/").contains(".."),
            !raw.hasPrefix("//") else { throw EmbyFailure.incompatible }
        if parts.scheme == nil && parts.host == nil {
            let path = parts.path
            if !path.hasPrefix(root.path + "/") {
                let suffix = path.lowercased().hasPrefix("/emby/") ? String(path.dropFirst(6)) : path
                parts.path = root.appendingPathComponent(suffix).path
            }
        }
        parts.queryItems = parts.queryItems?.filter { !["api_key","x-emby-token"].contains($0.name.lowercased()) }
        guard let url = parts.url(relativeTo: root)?.absoluteURL, EmbyEndpoint.matches(root, url),
            HLSGrant.hasPlaylistExtension(url) else { throw EmbyFailure.incompatible }
        return url
    }

    public func openMP4(_ play: EmbyPlayback, token: PlaybackToken) async throws -> MP4RangeReader {
        guard play.direct, EmbyEndpoint.matches(play.account.root, play.media) else { throw EmbyFailure.incompatible }
        return try await .authenticated(media: play.media, snapshot: play.snapshot,
            authorize: play.account.authorize, token: token, routing: routing)
    }

    public func openHLS(_ play: EmbyPlayback, token: PlaybackToken) async throws -> PlaybackRelay {
        guard !play.direct, EmbyEndpoint.matches(play.account.root, play.media) else { throw EmbyFailure.incompatible }
        let grant = HLSGrant(root: play.media, rule: nil, referer: nil, snapshot: play.snapshot, token: token,
            resumeAt: play.seconds > 0 ? play.seconds : nil, authorize: play.account.authorize,
            authorizedOrigin: { EmbyEndpoint.matches(play.account.root, $0) })
        let origin = HLSOrigin(grant: grant, routing: routing, client: try HLSHTTPClient(route: play.snapshot.route))
        return try await PlaybackRelay.open(origin: origin)
    }

    public func report(_ play: EmbyPlayback, event: EmbyPlayback.Event, seconds: Double, paused: Bool) async throws {
        guard seconds.isFinite, seconds >= 0, seconds < 9e11 else { throw EmbyFailure.incompatible }
        var body: [String:Any] = ["ItemId":play.item,"MediaSourceId":play.source,"PlaySessionId":play.session,
            "PositionTicks":Int64(seconds * 10_000_000),"IsPaused":paused,"CanSeek":true,
            "PlayMethod":play.method]
        body["AudioStreamIndex"] = play.audio
        body["SubtitleStreamIndex"] = play.subtitle
        try await request(play.account, "Sessions/Playing" + event.rawValue, body: body)
    }
}
