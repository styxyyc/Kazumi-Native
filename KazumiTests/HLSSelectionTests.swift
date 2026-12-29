import AVFoundation
import XCTest
@testable import Kazumi

@MainActor
private final class CapturedText: NSObject, @preconcurrency AVPlayerItemLegibleOutputPushDelegate {
    var values: [String] = []
    func legibleOutput(
        _ output: AVPlayerItemLegibleOutput, didOutputAttributedStrings strings: [NSAttributedString],
        nativeSampleBuffers nativeSamples: [Any], forItemTime itemTime: CMTime
    ) {
        values.append(contentsOf: strings.map(\.string))
    }
}

@MainActor
final class HLSSelectionTests: XCTestCase {
    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    func testProxySkipsOnlyAutomaticMP4ForTheSameEpisode() async throws {
        try await PlaybackLab.withSample { try await $0.proxyMP4Selection() }
    }

    func testRelayDecodesTracksSeeksAndRetires() async throws {
        try await checkRelay(expiring: false)
    }

    func testExpiredRelayRefreshesSameEpisodeOnce() async throws {
        try await checkRelay(expiring: true)
    }

    private func checkRelay(expiring: Bool) async throws {
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:18374/"))
        let http = URLSession(configuration: .ephemeral)
        defer { http.invalidateAndCancel() }
        let ready = try? await http.data(for: URLRequest(url: base.appending(path: "ready"), timeoutInterval: 2))
        try XCTSkipUnless(ready?.0 == Data("kazumi-local-v1".utf8), "需要运行 OfflineFixture.py")
        try await PlaybackLab.withSample { lab in
            try await lab.relayPlayback(expiring: expiring) { path in
                let (data, response) = try await http.data(from: base.appendingPathComponent(path))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw PlaybackProbeFailure("缺少分轨样片")
                }
                return data
            }
        }
    }
    #endif

    func testStoredMediaPreferences() throws {
        let suite = "Kazumi-TrackTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(MediaPreferences(defaults: defaults).subtitles, .automatic)
        defaults.set("off", forKey: "preferredAudio")
        defaults.set("future", forKey: "preferredSubtitles")
        XCTAssertEqual(MediaPreferences(defaults: defaults).audio, .automatic)
        XCTAssertEqual(MediaPreferences(defaults: defaults).subtitles, .automatic)
        defaults.set("ja", forKey: "preferredAudio")
        defaults.set("zh-Hant", forKey: "preferredSubtitles")
        XCTAssertEqual(MediaPreferences(defaults: defaults).audio, .japanese)
        XCTAssertEqual(MediaPreferences(defaults: defaults).subtitles, .traditional)
    }

    func testPreferredLanguagesAndEpisodeChange() async throws {
        #if (targetEnvironment(simulator) || os(macOS))
        let url = URL(string: "http://127.0.0.1:18374/Tracks.m3u8")!
        let session = URLSession(configuration: .ephemeral)
        let manifest = try? await session.data(for: URLRequest(url: url, timeoutInterval: 2))
        try XCTSkipUnless(manifest?.0.starts(with: Data("#EXTM3U".utf8)) == true, "需要本机 HLS 测试服务")
        let cases: [(MediaPreferences, String, String?)] = [
            (.init(audio: .chinese, subtitles: .english), "zh", "en"),
            (.init(audio: .japanese, subtitles: .simplified), "ja", "zh-Hans"),
            (.init(audio: .chinese, subtitles: .off), "zh", nil),
        ]
        for (settings, sound, caption) in cases {
            let engine = AppleEngine(preferences: settings)
            defer { engine.stop() }
            for newEpisode in [false, true] {
                engine.load(url)
                let end = Date().addingTimeInterval(20)
                while Date() < end, engine.problem == nil, engine.subtitles.count < 2 {
                    try await Task.sleep(for: .milliseconds(100))
                }
                XCTAssertNil(engine.problem)
                let item = try XCTUnwrap(engine.player.currentItem)
                let audio = try await item.asset.loadMediaSelectionGroup(for: .audible)
                let words = try await item.asset.loadMediaSelectionGroup(for: .legible)
                let soundGroup = try XCTUnwrap(audio)
                let textGroup = try XCTUnwrap(words)
                let chosen = item.currentMediaSelection
                XCTAssertEqual(chosen.selectedMediaOption(in: soundGroup)?.extendedLanguageTag, sound)
                XCTAssertEqual(chosen.selectedMediaOption(in: textGroup)?.extendedLanguageTag, caption)
                XCTAssertNil(TrackPreference.korean.match(in: soundGroup, current: nil))
                XCTAssertNil(TrackPreference.original.match(in: soundGroup, current: nil))
                if newEpisode { continue }
                let alternate = engine.audioIndex == 0 ? 1 : 0
                let other = engine.subtitleIndex == 0 ? 1 : 0
                engine.select(alternate, subtitles: false)
                engine.select(other, subtitles: true)
                engine.select(-1, subtitles: false)
                engine.select(30, subtitles: true)
                XCTAssertEqual(engine.audioIndex, alternate)
                XCTAssertEqual(engine.subtitleIndex, other)
                engine.externalCaptions = true
                XCTAssertNil(item.currentMediaSelection.selectedMediaOption(in: textGroup))
                engine.externalCaptions = false
                XCTAssertEqual(
                    item.currentMediaSelection.selectedMediaOption(in: textGroup), textGroup.options[other])
            }
        }
        #else
        throw XCTSkip("本机受控的 HLS 服务限模拟器联测")
        #endif
    }

    func testAlternateTracksAndResolution() async throws {
        #if (targetEnvironment(simulator) || os(macOS))
        let url = URL(string: "http://127.0.0.1:18374/Tracks.m3u8")!
        let session = URLSession(configuration: .ephemeral)
        let manifest = try? await session.data(for: URLRequest(url: url, timeoutInterval: 2))
        try XCTSkipUnless(
            manifest?.0.starts(with: Data("#EXTM3U".utf8)) == true,
            "请运行 Scripts/AlternateTracks.swift 和 Scripts/OfflineFixture.py")
        let engine = AppleEngine()
        defer { engine.stop() }
        engine.heightLimit = 720
        engine.load(url, userAgent: "KazumiNative-Fixture/1.0", resumeAt: 2)
        let end = Date().addingTimeInterval(24)
        while Date() < end, engine.problem == nil,
            (!engine.ready || engine.position < 2.1 || engine.audio.count < 2 || engine.subtitles.count < 2)
        {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(engine.problem)
        XCTAssertTrue(engine.hasNetworkStream)
        XCTAssertTrue(engine.ready)
        XCTAssertEqual(engine.audio.count, 2)
        XCTAssertEqual(engine.subtitles.count, 2)
        let item = try XCTUnwrap(engine.player.currentItem)
        let captions = CapturedText()
        let output = AVPlayerItemLegibleOutput()
        output.setDelegate(captions, queue: .main)
        item.add(output)
        defer { item.remove(output) }
        XCTAssertEqual(item.preferredMaximumResolution.height, 720)
        engine.heightLimit = 0
        XCTAssertEqual(item.preferredMaximumResolution, .zero)
        let sounds = try await item.asset.loadMediaSelectionGroup(for: .audible)
        let subtitles = try await item.asset.loadMediaSelectionGroup(for: .legible)
        let audio = try XCTUnwrap(sounds)
        let words = try XCTUnwrap(subtitles)
        guard audio.options.count == 2, words.options.count == 2 else { return XCTFail("没有交替音轨或字幕") }
        for i in [1, 0] {
            captions.values.removeAll()
            engine.select(i, subtitles: false)
            engine.select(i, subtitles: true)
            let needle = words.options[i].extendedLanguageTag?.hasPrefix("zh") == true ? "远山" : "hills"
            let deadline = Date().addingTimeInterval(7)
            while !captions.values.contains(where: { $0.contains(needle) }), Date() < deadline {
                try await Task.sleep(for: .milliseconds(150))
            }
            XCTAssertTrue(captions.values.contains(where: { $0.contains(needle) }), "没有收到所选语言的字幕文本")
            XCTAssertEqual(item.currentMediaSelection.selectedMediaOption(in: audio), audio.options[i])
            XCTAssertEqual(item.currentMediaSelection.selectedMediaOption(in: words), words.options[i])
            XCTAssertEqual(engine.audioIndex, i)
            XCTAssertEqual(engine.subtitleIndex, i)
        }
        engine.externalCaptions = true
        XCTAssertNil(engine.subtitleIndex)
        XCTAssertNil(item.currentMediaSelection.selectedMediaOption(in: words))
        engine.seek(16.5)
        try await Task.sleep(for: .seconds(1.4))
        XCTAssertGreaterThan(engine.position, 16.3)
        XCTAssertNil(engine.problem)
        #else
        throw XCTSkip("本机受控的 HLS 服务限模拟器联测")
        #endif
    }
}
