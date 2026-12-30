import Testing
import Foundation
@testable import KazumiCore

@Test func infuseTicket() throws {
    let video = try WebAddress.checked("https://media.example.org/file.mp4?x=aa%2Bbb&y=xx")
    let ticket = try InfuseTicket(
        url: video, title: "夏日 & 月", seconds: 15.4, subtitle: WebAddress.checked("https://sub.example.org/file.srt")
    )
    let query = try #require(URLComponents(url: ticket.link, resolvingAgainstBaseURL: false)?.queryItems)
    #expect(query.first?.name == "url")
    #expect(query.first?.value == video.absoluteString)
    #expect(query.first { $0.name == "position" }?.value == "15")
    let success = try #require(query.first { $0.name == "x-success" }?.value)
    let response = try #require(
        URL(string: success + "?lastPlayedUrl=" + video.absoluteString.queryEncoded + "&position=28"))
    #expect(ticket.callback(response) == .closed(seconds: 28))
    let invalid = try #require(URL(string: success + "?lastPlayedUrl=https://example.net&position=999"))
    #expect(ticket.callback(invalid) == nil)
    let unrelated = try InfuseTicket(url: video, title: "other", seconds: 0)
    #expect(unrelated.callback(response) == nil)
}

@Test func subtitlesAfterSeeking() throws {
    let data = Data(
        "WEBVTT\r\n\r\n00:01.000 --> 00:05.000 align:middle\r\n你好\r\n\r\n2\r\n00:00:03,500 --> 00:00:08,000\r\n<i>世界</i>\r\n"
            .utf8)
    let track = try SubtitleTrack(data: data)
    #expect(track.text(at: 0.5) == nil)
    #expect(track.text(at: 4) == "你好\n世界")
    #expect(track.text(at: 5) == "世界")
    #expect(track.text(at: 8) == nil)
    #expect(track.text(at: 2) == "你好")
}

@Test func subtitleLookupUsesCleanTextAndAdjustedTimes() async throws {
    let track = try SubtitleTrack(data: Data("""
        00:00:01,000 --> 00:00:04,000
        湖面

        00:00:11,000 --> 00:00:15,000
        <i>远山</i>渐暗

        00:00:11,000 --> 00:00:15,000
        Distant hills
        """.utf8))
    #expect(track.cueIndex(near: -2) == 0)
    #expect(track.cueIndex(near: 5) == 0)
    #expect(track.cueIndex(near: 9) == 1)
    #expect(track.cueIndex(near: 11) == 1)
    #expect(track.cueIndex(near: 12) == 1)
    #expect(try await track.matchingCueIndices(" 远山渐 ") == [1])
    #expect(try await track.matchingCueIndices("HILLS") == [2])
    #expect(track.cues[1].playbackTime(offset: 1.5, duration: 40) == 12.5)
    #expect(track.cues[2].playbackTime(offset: -2, duration: 40) == 9)
    #expect(track.cues[0].playbackTime(offset: -2, duration: 40) == 0)
    #expect(track.cues[0].playbackTime(offset: -4, duration: 40) == nil)
    #expect(track.cues[1].playbackTime(offset: 29, duration: 40) == nil)
}

@Test func subtitleLookupPrefersVisibleDialogueAfterAShortSign() async throws {
    let track = try SubtitleTrack(data: Data("""
        00:00:01,000 --> 00:00:12,000
        我们走过
        山间的小路
        看见湖面
        映着晚霞

        00:00:03,000 --> 00:00:04,000
        路牌

        00:00:09,000 --> 00:00:10,000
        远山

        00:00:09,000 --> 00:00:12,000
        Distant hills
        """.utf8))
    #expect(track.text(at: 8) == track.cues[0].text)
    #expect(track.cueIndex(near: 8) == 0)
    #expect(try await track.matchingCueIndices("晚霞") == [0])
    #expect(track.cueIndex(near: 9) == 2)
    #expect(track.cueIndex(near: 10) == 3)
}

@Test func commentsInTime() throws {
    let xml = Data(#"<i><d p="1.5,1,25,16777215">跳跃</d><d p="1,5,25,123">顶部</d><d p="3,4,25,133">剧透</d></i>"#.utf8)
    let track = try BulletTrack(data: xml)
    #expect(track.comments.count == 3)
    let rows = track.layout(rows: 4, lifetime: 7, filtering: "剧透，广告", hideFixed: false)
    #expect(rows.visible(at: 2, lifetime: 7).count == 2)
    #expect(rows.visible(at: 9, lifetime: 7).isEmpty)
    #expect(track.layout(rows: 4, lifetime: 7, filtering: "", hideFixed: true).count == 1)
    let json = Data(#"{"comments":[{"p":"0,1,255,1","m":"弹幕"}]}"#.utf8)
    #expect(try BulletTrack(data: json).comments.first?.rgb == 255)
    #expect(throws: MediaError.self) { try BulletTrack(data: Data("<!DOCTYPE i><i/>".utf8)) }
}

@Test func bulletDistributionCountsFilteredStartsBeforeLayout() async throws {
    let track = try BulletTrack(data: Data("""
        <i>
            <d p="0,1,25,1">开场</d>
            <d p="2,1,25,1">同刻甲</d><d p="2,1,25,1">同刻乙</d>
            <d p="2,1,25,1">AdS</d><d p="2,5,25,1">顶部</d><d p="2,4,25,1">底部</d>
            <d p="127.5,1,25,1">片尾</d><d p="128,1,25,1">片外</d>
        </i>
        """.utf8))
    let blocked = "剧透， ads\n广告"
    @Sendable func counts(_ offset: Double, duration: Double = 128, hideFixed: Bool = true) async throws -> [Int] {
        try await track.distribution(duration: duration, offset: offset, filtering: blocked, hideFixed: hideFixed)
    }
    let all = try await counts(0, hideFixed: false)
    try #require(all.count == 64)
    #expect(all.first == 1 && all[1] == 4 && all.last == 1)
    #expect(all.reduce(0, +) == 6)
    let rows = track.layout(rows: 1, lifetime: 7, filtering: blocked, hideFixed: false)
    #expect(rows.filter { $0.bullet.time == 2 }.count == 1)

    let later = try await counts(2)
    #expect(Array(later.prefix(3)) == [0, 1, 2] && later.reduce(0, +) == 3)
    let earlier = try await counts(-2)
    #expect(earlier.first == 2 && Array(earlier.suffix(2)) == [1, 1] && earlier.reduce(0, +) == 4)
    #expect(try await counts(128).isEmpty)
    #expect(try await counts(0, duration: .infinity).isEmpty)

    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await counts(0)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
}

@Test func scriptDialogueAndMixedEncodings() throws {
    let text = #"""
        [Script Info]
        Title: A
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Comment: 0,0:00:00.00,0:00:39.00,A,,1,2,3,,忽略
        Dialogue: 0,0:00:01.50,0:00:09.20,A,,1,2,3,,{\an8\pos(1,2)}冬日,旅途\NWinter
        Dialogue: 1,0:00:02.00,0:00:06.00,A,,1,2,3,,{\p1}m 5 3 l 5 7{\p0}河岸
        Dialogue: 0,0:00:09.20,0:00:11.00,A,,1,2,3,,{\p1}m 5 3 l 5 7
        [Fonts]
        Dialogue: 1,0:00:01.90,0:00:06.00,A,,1,2,3,,不可见
        """#
    let input = try #require(text.data(using: .utf16))
    let track = try SubtitleTrack(data: input)
    #expect(track.format == .script)
    #expect(track.cues.count == 2)
    #expect(track.text(at: 1.4) == nil)
    #expect(track.text(at: 3) == "冬日,旅途\nWinter\n河岸")
    #expect(track.text(at: 9.2) == nil)
    let simplified = Data("00:01,500 --> 00:04,500\n".utf8) + Data([0xd6, 0xd0, 0xce, 0xc4])
    #expect(try SubtitleTrack(data: simplified).text(at: 1.5) == "中文")
    let traditional = Data("00:01,500 --> 00:04,500\n".utf8) + Data([0xa4, 0xa4, 0xa4, 0xe5])
    #expect(try SubtitleTrack(data: traditional, encoding: .traditional).text(at: 1.5) == "中文")
    let ssa = "[Events]\nFormat: End, Start, Text\nDialogue: 0:00:30.30,0:00:02.20,清晨,起风了"
    #expect(try SubtitleTrack(data: Data(ssa.utf8)).text(at: 3) == "清晨,起风了")
}

@Test func longSubtitlesAndBulletCollisions() throws {
    let short = (1...36).map { n in "00:\(n).00 --> 00:\(n).50\n瞬间\n\n" }.joined()
    let text = "00:00:00,000 --> 00:00:50,000\n始终可见\n\n" + short
    let track = try SubtitleTrack(data: Data(text.utf8))
    #expect(track.text(at: 36.1) == "始终可见\n瞬间")
    #expect(track.text(at: 48) == "始终可见")
    #expect(track.text(at: 3.9) == "始终可见")
    #expect(track.text(at: 50) == nil)
    #expect(track.text(at: .nan) == nil)
    #expect(throws: MediaError.self) { try SubtitleTrack(data: Data("00:70.02 --> 00:71.90\n无效".utf8)) }
    let raw = Data(
        #"[{"p":"0,1,255","m":"短"},{"p":"1,1,255","m":"很长的弹幕请不要撞到前面的文字"},{"p":"4,5,255","m":"短"},{"p":"9,4,123","m":"下方"}]"#
            .utf8)
    let track1 = try BulletTrack(data: raw)
    let track2 = try BulletTrack(data: raw)
    #expect(track1.id != track2.id)
    let rows = track1.layout(rows: 1, lifetime: 7, filtering: "", hideFixed: false, width: 300, fontSize: 22)
    #expect(rows.count == 2)
    #expect(rows.last?.bullet.mode == .bottom)
    #expect(rows.visible(at: .nan, lifetime: 7).isEmpty)
    #expect(rows.visible(at: 3, lifetime: -5).isEmpty)
    #expect(track1.layout(rows: 3, lifetime: 7, filtering: "", hideFixed: false).last?.row == 2)
}
