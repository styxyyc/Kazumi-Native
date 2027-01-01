#if (targetEnvironment(simulator) || os(macOS)) && DEBUG
import AVFoundation
import XCTest
@testable import Kazumi

@MainActor final class DolbyPulseTests: XCTestCase {
    func testPlaybackAndRemux() async throws {
        let bundle = Bundle(for: Self.self)
        guard bundle.url(forResource: "pulseaac2", withExtension: "mp4") != nil else {
            throw XCTSkip("需要本地生成的逐声道测试片")
        }
        for (codec, id) in [("aac", kAudioFormatMPEG4AAC), ("ac3", kAudioFormatAC3), ("eac3", kAudioFormatEnhancedAC3)] {
            for count in [2, 6] {
                for ext in codec == "aac" ? ["mp4"] : ["mp4", "mkv"] {
                    let name = "pulse\(codec)\(count)"
                    let file = try XCTUnwrap(bundle.url(forResource: name, withExtension: ext))
                    let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mp4")
                    defer { if ext == "mkv" { try? FileManager.default.removeItem(at: temp) } }
                    do {
                        if ext == "mkv" { try await MatroskaRemux.convert(file, to: temp) { _ in } }
                        try await check(ext == "mkv" ? temp : file, id, count, name + "." + ext)
                    } catch {
                        XCTFail("\(name).\(ext) \(error)")
                    }
                }
            }
        }
    }

    private func check(_ url: URL, _ id: AudioFormatID, _ count: Int, _ label: String) async throws {
        let engine = AppleEngine()
        defer { engine.stop() }
        engine.player.isMuted = true
        engine.load(url)
        let item = try XCTUnwrap(engine.player.currentItem)
        for _ in 0..<150 where engine.player.currentTime().seconds < 0.12 {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(item.status, .readyToPlay, label)
        XCTAssertGreaterThan(engine.player.currentTime().seconds, 0.1, label)
        engine.setPlaying(false)
        for target in [4.25, 1.25] {
            engine.seek(target)
            for _ in 0..<100 where engine.isSeeking { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertFalse(engine.isSeeking)
            XCTAssertEqual(engine.player.currentTime().seconds, target, accuracy: 0.101, label)
        }
        try await checkFlashes(url, label)
        let tracks = try await item.asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let formats = try await track.load(.formatDescriptions)
        XCTAssertEqual(formats.first?.audioStreamBasicDescription?.mFormatID, id)
        let reader = try AVAssetReader(asset: item.asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false
        ])
        let samples = reader.outputProvider(for: output)
        try reader.start()
        var starts = Array(repeating: Double.infinity, count: count)
        while let sample = try await samples.next() {
            guard let chunk = CMReadySampleBuffer<CMReadOnlyDataBlockBuffer>(sample) else { continue }
            let data = try chunk.content.withUnsafeBlockBuffer { try $0.dataBytes() }
            guard data.count == chunk.sampleCount * count * 2 else { return XCTFail("PCM 布局 \(label)") }
            data.withUnsafeBytes { bytes in
                let values = bytes.bindMemory(to: Int16.self)
                for c in 0..<count where starts[c].isInfinite {
                    if let i = stride(from: c, to: values.count, by: count).first(where: { abs(Int(values[$0])) > 500 }) {
                        starts[c] = chunk.presentationTimeStamp.seconds + Double(i / count) / 48000
                    }
                }
            }
        }
        print("PULSE \(label) \(starts)")
        for (i, start) in starts.sorted().enumerated() {
            XCTAssertEqual(start, 0.25 + 0.5 * Double(i), accuracy: 0.08, label)
        }
    }
    private func checkFlashes(_ url: URL, _ label: String) async throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        for frame in [4, 7, 76, 79] {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let time = CMTime(value: Int64(frame), timescale: 24)
            let (image, actual) = try await generator.image(at: time)
            XCTAssertEqual(actual.seconds, time.seconds, accuracy: 0.045, label)
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let pixel = try XCTUnwrap(context.data).load(as: UInt8.self)
            XCTAssertEqual(pixel > 128, frame % 72 == 7, label)
        }
    }
}
#endif
