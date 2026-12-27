#if (targetEnvironment(simulator) || os(macOS)) && DEBUG
import AVFoundation
import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

@MainActor final class MatroskaTests: XCTestCase {
    private let fm = FileManager.default

    private func checkAudio(
        _ asset: AVAsset, _ track: AVAssetTrack, source: MatroskaMovie.Track, file: URL
    ) async throws {
        let packetReader = try AVAssetReader(asset: asset)
        let stream = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        let compressed = packetReader.outputProvider(for: stream)
        try packetReader.start()
        var payload = Data()
        var packets = 0
        while let sample = try await compressed.next() {
            if let chunk = CMReadySampleBuffer<CMReadOnlyDataBlockBuffer>(sample) {
                packets += chunk.sampleCount
                payload.append(try chunk.content.withUnsafeBlockBuffer { try $0.dataBytes() })
            }
        }
        let original = try Data(contentsOf: file)
        let expected = source.packets.reduce(into: Data()) { bytes, packet in
            bytes.append(original.subdata(in: packet.offset..<(packet.offset + packet.size)))
        }
        #if os(macOS)
        // On macOS 26 the MP4 reader can expose one extra copy of the
        // first AAC packet before the original stream. Check it separately,
        // then compare every original byte and the exact decoded duration.
        let leadingPacket = source.codec == .aac && packets == source.packets.count + 1
        if leadingPacket, let first = source.packets.first {
            XCTAssertEqual(payload.prefix(first.size), expected.prefix(first.size))
            payload = Data(payload.dropFirst(first.size))
            packets -= 1
        }
        #endif
        XCTAssertEqual(packets, source.packets.count)
        XCTAssertTrue(expected == payload, "原始压缩音频发生变化")
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        let samples = reader.outputProvider(for: output)
        try reader.start()
        var frames = 0
        while let sample = try await samples.next() {
            if let chunk = CMReadySampleBuffer<CMReadOnlyDataBlockBuffer>(sample) { frames += chunk.sampleCount }
        }
        let duration = try await track.load(.timeRange).duration.seconds
        if source.codec == .flac {
            let description = try await track.load(.formatDescriptions).first
            XCTAssertEqual(description?.audioStreamBasicDescription?.mFormatID, kAudioFormatFLAC)
            XCTAssertEqual(frames, 1_920_000)
            XCTAssertEqual(duration, 40, accuracy: 0.001)
        } else {
            // AVFoundation may trim the implicit AAC encoder priming on decode.
            XCTAssertEqual(packets, 1875)
            #if os(macOS)
            if leadingPacket { XCTAssertEqual(frames, 1_920_000) }
            #endif
            let removed = packets * 1024 - frames
            XCTAssertTrue(removed == 0 || removed == 2112, "解码去除的采样数不符 \(removed)")
            XCTAssertEqual(duration, 40, accuracy: 0.05)
        }
    }

    private func checkText(_ asset: AVAsset, _ track: AVAssetTrack) async throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        let samples = reader.outputProvider(for: output)
        try reader.start()
        var words: [String] = []
        while let sample = try await samples.next() {
            guard let chunk = CMReadySampleBuffer<CMReadOnlyDataBlockBuffer>(sample) else { continue }
            let data = try chunk.content.withUnsafeBlockBuffer { try $0.dataBytes() }
            guard data.count >= 2 else { continue }
            let length = Int(data[0]) << 8 | Int(data[1])
            if length + 2 <= data.count { words.append(String(decoding: data[2..<(length + 2)], as: UTF8.self)) }
        }
        XCTAssertEqual(words, ["", "暮色映在湖面上", "暮色映在湖面上\n群山渐远", "群山渐远", "", "山风吹过"])
    }

    func testRoundTripWithAudioLanguagesTextAndBFrames() async throws {
        let directory = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: directory) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        let file = try await MatroskaFixture.make(video: source, folder: directory)
        let input = try MatroskaMovie(file: file)
        XCTAssertEqual(input.video.packets.count, 960)
        XCTAssertEqual(input.audio.count, 2)
        XCTAssertEqual(input.subtitles.count, 1)
        try MatroskaRemux.checkSpace(input, available: nil)
        try MatroskaRemux.checkSpace(input, available: Int64.max)
        XCTAssertThrowsError(try MatroskaRemux.checkSpace(input, available: 1)) { error in
            XCTAssertTrue(error.localizedDescription.contains("空间不足"))
        }
        XCTAssertEqual(input.video.packets.filter(\.sync).count, 22)
        XCTAssertTrue(IncomingMovie.accepts(file))
        XCTAssertEqual(MovieFolder.match(files: [file]).first?.movie, file)
        let partial = directory.appendingPathComponent("Interrupted.mp4")
        let cancelled = Task {
            try await MatroskaRemux.convert(file, to: partial) { percent in
                if percent > 0.2 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do { try await cancelled.value; XCTFail("写入时取消没有生效") } catch is CancellationError {}
        XCTAssertFalse(fm.fileExists(atPath: partial.path))
        XCTAssertTrue(fm.fileExists(atPath: file.path))
        let saved = try await LocalFiles.importMovie(file)
        let converted = try XCTUnwrap(LocalFiles.location(saved))
        defer { try? fm.removeItem(at: converted) }
        XCTAssertTrue(fm.fileExists(atPath: file.path))
        XCTAssertEqual(saved.displayName, file.lastPathComponent)
        XCTAssertEqual(converted.pathExtension, "mp4")
        let asset = AVURLAsset(url: converted)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 40, accuracy: 0.08)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.065, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = gen.requestedTimeToleranceBefore
        for seconds in [0.2, 36.0, 3.0, 19.0, 38.2] {
            let result = try await gen.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
            XCTAssertEqual(result.actualTime.seconds, seconds, accuracy: 0.07)
            XCTAssertEqual(result.image.width, 1280)
        }
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let words = try await asset.loadTracks(withMediaType: .subtitle)
        XCTAssertEqual(audio.count, 2)
        XCTAssertEqual(words.count, 1)
        for (track, original) in zip(audio, input.audio) {
            try await checkAudio(asset, track, source: original, file: file)
        }
        try await checkText(asset, XCTUnwrap(words.first))

        let engine = AppleEngine(preferences: .init(audio: .japanese, subtitles: .off))
        defer { engine.stop() }
        engine.load(converted)
        let end = Date().addingTimeInterval(12)
        while Date() < end && engine.problem == nil && (engine.audio.count < 2 || engine.subtitles.isEmpty) {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(engine.problem)
        XCTAssertEqual(engine.audio.count, 2)
        // AVFoundation can additionally synthesize a forced-only selection
        // for a single tx3g track. Count the actual full-language options.
        let legible = try await engine.player.currentItem?.asset.loadMediaSelectionGroup(for: .legible)
        let options = try XCTUnwrap(legible?.options)
        XCTAssertEqual(engine.subtitles.count, options.count)
        XCTAssertEqual(options.filter { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }.count, 1)
        let chinese = try XCTUnwrap(options.firstIndex { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) })
        XCTAssertNil(engine.subtitleIndex)
        XCTAssertEqual(engine.audioIndex, 0)
        engine.select(1, subtitles: false)
        engine.select(chinese, subtitles: true)
        XCTAssertEqual(engine.audioIndex, 1)
        XCTAssertEqual(engine.subtitleIndex, chinese)
        engine.select(nil, subtitles: true)
        XCTAssertNil(engine.subtitleIndex)
    }

    func testMixedFLACAndAACCanSwitchAndPlayThroughLastPacket() async throws {
        let directory = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: directory) }
        let clip = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        let file = try await MatroskaFixture.make(video: clip, folder: directory, flacBits: 24)
        let input = try MatroskaMovie(file: file)
        XCTAssertEqual(input.audio.map(\.codec), [.aac, .flac])
        let saved = try await LocalFiles.importMovie(file)
        let converted = try XCTUnwrap(LocalFiles.location(saved))
        defer { try? fm.removeItem(at: converted) }
        let asset = AVURLAsset(url: converted)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audio.count, 2)
        for (track, original) in zip(audio, input.audio) {
            try await checkAudio(asset, track, source: original, file: file)
        }
        let engine = AppleEngine(preferences: .init(audio: .japanese, subtitles: .off))
        defer { engine.stop() }
        engine.load(converted)
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while ContinuousClock.now < deadline && engine.problem == nil && engine.audio.count < 2 {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(engine.problem)
        XCTAssertEqual(engine.audioIndex, 0)
        engine.select(1, subtitles: false)
        XCTAssertEqual(engine.audioIndex, 1)
        engine.seek(38)
        engine.setPlaying(true)
        let end = ContinuousClock.now.advanced(by: .seconds(15))
        while ContinuousClock.now < end && !engine.ended && engine.problem == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(engine.problem)
        XCTAssertTrue(engine.ended)
        XCTAssertEqual(engine.audioIndex, 1)
        XCTAssertEqual(engine.position, 40, accuracy: 0.3)
    }

    func testNoMediaLeftAfterCorruptFileOrCancelledPreparation() async throws {
        let directory = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: directory) }
        let file = directory.appendingPathComponent("未完成.mkv")
        try Data([0x1a, 0x45, 0xdf, 0xa3, 0x98, 0x42, 0x82, 0x86, 0x66, 0]).write(to: file)
        let media = try LocalFiles.mediaDirectory()
        let before = Set(try fm.contentsOfDirectory(atPath: media.path))
        do { _ = try await LocalFiles.importMovie(file); XCTFail() } catch is MatroskaIssue {}
        let cancelled = Task { @MainActor in _ = try await LocalFiles.importMovie(file) }
        cancelled.cancel()
        do { try await cancelled.value; XCTFail() } catch is CancellationError {}
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: media.path)), before)
        XCTAssertTrue(fm.fileExists(atPath: file.path))
    }
}
#endif
