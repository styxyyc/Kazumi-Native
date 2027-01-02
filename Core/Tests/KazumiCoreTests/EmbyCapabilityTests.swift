import Foundation
import Testing
@testable import KazumiCore

private func fixture(_ container: String, _ video: String, _ audio: String, channels: Int = 2) throws -> EmbyItem {
    let json = """
    {"Id":"v","Name":"Fixture","MediaSources":[{"Id":"s","Container":"\(container)","MediaStreams":[
    {"Index":0,"Type":"Video","Codec":"\(video)"},{"Index":3,"Type":"Audio","Codec":"\(audio)","Channels":\(channels)}]}]}
    """
    return try JSONDecoder().decode(EmbyItem.self, from: Data(json.utf8))
}

@Test func embyProfilesRespectRuntimeAndContainer() throws {
    let all = PlaybackCapabilities(fragmentedVerified: true) { _ in true }
    let baseline = EmbyProfile(.baseline, source: nil, audio: nil, subtitle: nil, compatible: false)
    #expect(baseline.direct.map(\.audio) == ["aac","aac"])
    for video in ["h264","hevc"] {
        for audio in ["aac","ac3","eac3"] {
            let item = try fixture("mp4", video, audio)
            let profile = EmbyProfile(all, source: item.MediaSources?.first, audio: nil, subtitle: nil, compatible: false)
            #expect(profile.direct == [.init(video: video, audio: audio)])
            #expect(profile.preferred == profile.direct.first)
        }
    }
    let partial = PlaybackCapabilities(fragmentedVerified: false) { $0.contains("avc1") && $0.contains("ac-3") }
    #expect(partial.allowsLocalRemux(video: .avc, audio: .ac3))
    #expect(!partial.allowsLocalRemux(video: .hevc, audio: .ac3))
    #expect(partial.fragmented.isEmpty)
    #expect(!PlaybackCapabilities.progressiveFile("mkv"))
    for video in ["hevc","h264"] {
        for codec in ["ac3","eac3"] {
            let item = try fixture("mkv", video, codec, channels: 6)
            let plan = EmbyProfile(all, source: item.MediaSources?.first, audio: nil, subtitle: nil, compatible: false)
            #expect(plan.direct.isEmpty && plan.preferred == .init(video: video, audio: codec))
        }
    }
    for channels in [0,3,4,5,7,8] {
        #expect(all.fragmentedPair(video: "hevc", audio: "eac3", channels: channels) == nil)
    }
    for item in try [fixture("mkv","h264","aac", channels: 6), fixture("mkv","av1","truehd")] {
        let plan = EmbyProfile(all, source: item.MediaSources?.first, audio: nil, subtitle: nil, compatible: false)
        #expect(plan.direct.isEmpty && !plan.requestsCopy)
    }
    let source = try fixture("mkv","hevc","eac3").MediaSources?.first
    #expect(!EmbyProfile(all, source: source, audio: 3, subtitle: 5, compatible: false).requestsCopy)
}

@MainActor @Test func embyMKVPrefersCopyThenRecoversOnce() async throws {
    let routing = CatalogRouting()
    let client = EmbyClient(routing: routing, capabilities: .init(fragmentedVerified: true) { _ in true }) { request, _ in
        let data = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String:Any])
        let profile = try #require(body["DeviceProfile"] as? [String:Any])
        #expect(body["EnableDirectPlay"] as? Bool == false)
        #expect(body["AudioStreamIndex"] as? Int == 3)
        #expect(body["SubtitleStreamIndex"] as? Int == -1)
        let streams = try #require(profile["TranscodingProfiles"] as? [[String:String]])
        let copy = try #require(body["AllowAudioStreamCopy"] as? Bool)
        #expect(body["AllowVideoStreamCopy"] as? Bool == copy)
        #expect(streams.first?["VideoCodec"] == (copy ? "hevc" : "h264"))
        #expect(streams.first?["AudioCodec"] == (copy ? "eac3" : "aac"))
        #expect(streams.first?["Container"] == (copy ? "mp4" : "ts"))
        let result = """
        {"PlaySessionId":"s","MediaSources":[{"Id":"s","Container":"mkv","SupportsDirectStream":true,
        "TranscodingUrl":"/Videos/v/master.m3u8"}]}
        """
        return HLSResponse(data: Data(result.utf8), status: 200)
    }
    let account = EmbyAccount(root: try #require(URL(string:"https://nas.local:8920/proxy/emby")),
                              device: UUID(), user: "u", secret: "fixture")
    let item = try fixture("mkv","hevc","eac3", channels: 6)
    let plan = try await client.negotiate(account, item: item, source: "s", audio: 3, subtitle: -1, compatible: false)
    #expect(!plan.direct && plan.canRecover && plan.preferredStream)
    let recovery = EmbyRecovery(routing: routing)
    recovery.remember(42)
    recovery.offer(for: plan)
    recovery.request()
    let next = try await recovery.switchPlan(client: client, previous: plan, item: item,
                                             audio: nil, subtitle: nil, after: nil)
    #expect(!next.canRecover && !next.direct && next.seconds == 42)
}

private func multipleAudio(_ index: Int, marked: Bool) throws -> EmbyItem {
    let json = """
    {"Id":"v","Name":"Fixture","MediaSources":[{"Id":"s","Container":"mp4","DefaultAudioStreamIndex":\(index),
    "MediaStreams":[{"Index":0,"Type":"Video","Codec":"hevc"},
    {"Index":1,"Type":"Audio","Codec":"aac","IsExternal":true,"IsDefault":true},
    {"Index":2,"Type":"Audio","Codec":"aac","Channels":2},
    {"Index":5,"Type":"Audio","Codec":"ac3","Channels":6,"IsDefault":\(marked)},
    {"Index":7,"Type":"Audio","Codec":"eac3","Channels":6},
    {"Index":9,"Type":"Audio","Codec":"aac"}]}]}
    """
    return try JSONDecoder().decode(EmbyItem.self, from: Data(json.utf8))
}

@Test func embyEmbeddedAudioOrder() throws {
    let all = PlaybackCapabilities(fragmentedVerified: true) { _ in true }
    for (index, marked, expected, codec) in [(7,false,7,"eac3"), (7,true,7,"eac3"),
                                            (1,true,5,"ac3"), (99,false,2,"aac")] {
        let source = try multipleAudio(index, marked: marked).MediaSources?.first
        let plan = EmbyProfile(all, source: source, audio: nil, subtitle: -1, compatible: false)
        #expect(plan.audioIndex == expected)
        #expect(plan.preferred?.audio == codec)
        #expect(plan.direct.map(\.audio) == [codec])
    }
    let source = try multipleAudio(9, marked: true).MediaSources?.first
    #expect(!EmbyProfile(all, source: source, audio: nil, subtitle: nil, compatible: false).requestsCopy)
    let explicit = EmbyProfile(all, source: source, audio: 7, subtitle: -1, compatible: false)
    #expect(explicit.audioIndex == 7 && explicit.preferred?.audio == "eac3" && explicit.direct.isEmpty)
    #expect(EmbyProfile(all, source: source, audio: nil, subtitle: 0, compatible: false).direct.isEmpty)
}

@MainActor @Test func embyAutomaticAudioAndDisabledSubtitle() async throws {
    let client = EmbyClient(routing: CatalogRouting(), capabilities: .init(fragmentedVerified: true) { _ in true }) {
        request, _ in
        let data = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String:Any])
        #expect(body["AudioStreamIndex"] as? Int == 7)
        #expect(body["SubtitleStreamIndex"] as? Int == -1)
        #expect(body["EnableDirectPlay"] as? Bool == true)
        let profile = try #require(body["DeviceProfile"] as? [String:Any])
        let streams = try #require(profile["TranscodingProfiles"] as? [[String:String]])
        #expect(streams.first?["AudioCodec"] == "eac3")
        let json = """
        {"PlaySessionId":"p","MediaSources":[{"Id":"s","Container":"mp4","SupportsDirectPlay":true}]}
        """
        return HLSResponse(data: Data(json.utf8), status: 200)
    }
    let account = EmbyAccount(root: try #require(URL(string:"https://nas.example.org/emby")),
                              device: UUID(), user: "u", secret: "fixture")
    let plan = try await client.negotiate(account, item: multipleAudio(7, marked: false), source: "s",
                                          audio: nil, subtitle: -1, compatible: false)
    #expect(plan.direct && plan.audio == 7 && plan.subtitle == -1)
}
