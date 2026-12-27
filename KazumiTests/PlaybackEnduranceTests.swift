#if (targetEnvironment(simulator) || os(macOS))
import AVFoundation
import Darwin
import Foundation
import KazumiCore
import XCTest
@testable import Kazumi

/// Uses the production session and an actual decoded video output. The long
/// version is opt-in so a normal test run does not add a 24-minute test.
@MainActor final class PlaybackEnduranceTests: XCTestCase {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private func fixture(_ file: URL, repetitions: Int) async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        let asset = AVURLAsset(url: url)
        let segment = try await asset.load(.duration)
        let composition = AVMutableComposition()
        var position = CMTime.zero
        let range = CMTimeRange(start: .zero, duration: segment)
        for _ in 0..<repetitions {
            try await composition.insertTimeRange(range, of: asset, at: position)
            position = position + segment
        }
        let session = try XCTUnwrap(
            AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        try await session.export(to: file, as: .mp4)
    }

    private func peakRSS() -> Int {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return -1 }
        return Int(usage.ru_maxrss) / (1024 * 1024)
    }

    private func wait(timeout: Duration = .seconds(25), _ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !predicate() {
            if ContinuousClock.now > deadline { throw Failure("播放器或持久化状态超时") }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    func testDecodedFramesAndSavedEpisodeProgress() async throws {
        #if DEBUG
        XCTAssertTrue(LocalFiles.hostsUnitTests)
        XCTAssertTrue(LocalFiles.root.lastPathComponent.hasPrefix("KazumiUnit-"))
        #endif
        #if KAZUMI_EXTENDED_PLAYBACK
        let count = 36
        #else
        let count = 2
        #endif
        let duration = Double(count * 40)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("history.json")
        let media = folder.appendingPathComponent("湖畔长片.mp4")
        try await fixture(media, repetitions: count)
        let model = AppModel(store: path)
        let show = Show(id: -77120, title: "续播验证", episodeCount: 1)
        try await model.importFiles([media], to: show, from: 1)
        defer {
            if let file = model.library.entries[show.id]?.files[1], let url = LocalFiles.location(file) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        model.play(show)
        let session = PlaybackSession(queue: try XCTUnwrap(model.playback))
        session.start(model)
        defer { session.stop() }
        try await wait { session.engine.playing || session.engine.problem != nil }
        if let issue = session.engine.problem { throw Failure(issue) }
        session.engine.speed = 1
        let item = try XCTUnwrap(session.engine.player.currentItem)
        let format = CVPixelFormatType(rawValue: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: .init(pixelFormatTypes: [format]))
        item.add(output)
        defer { item.remove(output) }
        XCTAssertEqual(session.engine.duration, duration, accuracy: 0.1)
        let began = ContinuousClock.now
        var lastTime = -1.0
        var lastDisplay = -1.0
        var lastProgress = 0.0
        var lastAdvance = began
        var lastLog = -1
        var observations = 0
        var decoded = 0
        var distinctContent = Set<Int>()
        let initialRSS = peakRSS()
        let deadline = began.advanced(by: .seconds(duration + 180))
        while model.library.entries[show.id]?.progress[1]?.completed != true {
            #if KAZUMI_EXTENDED_PLAYBACK
            try await Task.sleep(for: .seconds(2))
            #else
            try await Task.sleep(for: .milliseconds(300))
            #endif
            if let issue = session.engine.problem { throw Failure(issue) }
            let now = ContinuousClock.now
            guard now < deadline else { throw Failure("实际播放时间异常") }
            let point = item.currentTime()
            guard point.isNumeric, point.seconds >= lastTime - 0.1 else { throw Failure("视频时钟回退") }
            if point.seconds > lastTime + 0.05 { lastAdvance = now }
            if lastAdvance.duration(to: now) > .seconds(25) { throw Failure("连续 25 秒没有播放进展") }
            lastTime = point.seconds
            observations += 1
            if output.hasNewPixelBuffer(forItemTime: point) {
                let frame = output.pixelBufferAndDisplayTime(forItemTime: point)
                if let buffer = frame.pixelBuffer {
                    let sum: Int = try buffer.withUnsafeBuffer { raw in
                        guard CVPixelBufferGetWidth(raw) == 1280, CVPixelBufferGetHeight(raw) == 720,
                            CVPixelBufferLockBaseAddress(raw, .readOnly) == kCVReturnSuccess
                        else {
                            throw Failure("视频像素格式不符")
                        }
                        defer { CVPixelBufferUnlockBaseAddress(raw, .readOnly) }
                        guard let row = CVPixelBufferGetBaseAddressOfPlane(raw, 0) else { throw Failure("无亮度数据") }
                        let strideBytes = CVPixelBufferGetBytesPerRowOfPlane(raw, 0)
                        var sum = 0
                        for y in stride(from: 10, to: 720, by: 27) {
                            for x in stride(from: 23, to: 1280, by: 49) {
                                sum += Int(row.load(fromByteOffset: y * strideBytes + x, as: UInt8.self))
                            }
                        }
                        return sum
                    }
                    let displayed = frame.itemTimeForDisplay
                    guard displayed.isNumeric, displayed.seconds > lastDisplay else {
                        throw Failure("视频输出的显示时间没有前进")
                    }
                    lastDisplay = displayed.seconds
                    decoded += 1
                    distinctContent.insert(sum)
                }
            }
            let minute = Int(lastTime) / 60
            if minute > lastLog {
                let saved = try LibraryDisk.load(path).entries[show.id]?.progress[1]?.elapsed ?? 0
                guard saved >= lastProgress, minute == 0 || saved >= lastTime - 20 else {
                    throw Failure("磁盘进度没有跟随播放时钟")
                }
                lastProgress = saved
                lastLog = minute
                print(
                    "Episode playback", Int(lastTime), "of", Int(duration), "saved", Int(saved),
                    "frames", decoded, "samples", observations, "peakMiB", peakRSS())
            }
            #if !KAZUMI_EXTENDED_PLAYBACK
            if lastTime >= 7 && lastTime < 35 { session.seek(to: duration - 4) }
            #endif
        }
        try await wait { (try? LibraryDisk.load(path).entries[show.id]?.progress[1]?.completed) == true }
        let mark = try XCTUnwrap(LibraryDisk.load(path).entries[show.id]?.progress[1])
        XCTAssertEqual(mark.duration, duration, accuracy: 0.15)
        XCTAssertGreaterThan(mark.elapsed, duration - 2)
        XCTAssertGreaterThan(decoded, observations * 3 / 4)
        XCTAssertGreaterThan(distinctContent.count, 3)
        #if KAZUMI_EXTENDED_PLAYBACK
        XCTAssertGreaterThanOrEqual(began.duration(to: .now), .seconds(1430))
        XCTAssertGreaterThan(decoded, 550)
        #endif
        print(
            "Episode completed", began.duration(to: .now), "decoded", decoded, "of", observations,
            "distinct", distinctContent.count, "firstPeakMiB", initialRSS, "lastPeakMiB", peakRSS())
    }
}
#endif
