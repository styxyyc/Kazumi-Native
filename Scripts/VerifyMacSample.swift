// Decode local frames without a playback session, audio output or windows.
import AVFoundation
import Foundation

enum SampleError: Error {
    case unexpectedTracks, duration(Double), frame(Double), stillImage
}

func check(_ url: URL) async throws {
    let asset = AVURLAsset(url: url)
    let seconds = try await asset.load(.duration).seconds
    guard abs(seconds - 40) < 0.1 else { throw SampleError.duration(seconds) }
    guard try await asset.loadTracks(withMediaType: .video).count == 1,
          try await asset.loadTracks(withMediaType: .audio).isEmpty
    else { throw SampleError.unexpectedTracks }

    let reader = AVAssetImageGenerator(asset: asset)
    reader.requestedTimeToleranceBefore = .zero
    reader.requestedTimeToleranceAfter = .zero
    var frames = Set<Data>()
    for seconds in [0.0, 9, 21, 39.5] {
        let (frame, timestamp) = try await reader.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
        guard abs(timestamp.seconds - seconds) < 0.05, frame.width == 1280, frame.height == 720,
              let data = frame.dataProvider?.data else { throw SampleError.frame(seconds) }
        frames.insert(data as Data)
    }
    guard frames.count == 4 else { throw SampleError.stillImage }
    print("随包样片 40 秒，1280 × 720，静音。开头、中段和结尾共 4 个位置解码通过。")
}

do {
    guard CommandLine.arguments.count == 2 else { throw CocoaError(.fileReadInvalidFileName) }
    try await check(URL(filePath: CommandLine.arguments[1]))
} catch {
    print("样片检查失败", error)
    exit(1)
}
