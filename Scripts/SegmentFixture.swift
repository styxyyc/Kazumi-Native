// xcrun swift Scripts/SegmentFixture.swift Kazumi/Resources/Dusk.mp4 .builds/hls
import Foundation
import AVFoundation
import UniformTypeIdentifiers

final class Segments: NSObject, AVAssetWriterDelegate {
    let folder: URL
    var count = 0
    init(_ folder: URL) { self.folder = folder }
    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData data: Data, segmentType: AVAssetSegmentType) {
        if segmentType == .initialization {
            try! data.write(to: folder.appendingPathComponent("init.mp4"))
        } else {
            try! data.write(to: folder.appendingPathComponent("\(count).m4s"))
            count += 1
        }
    }
}
let file = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
let segments = Segments(URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
try FileManager.default.createDirectory(at: segments.folder, withIntermediateDirectories: true)
let reader = try AVAssetReader(asset: file)
let track = try await file.loadTracks(withMediaType: .video)[0]
let desc = try await track.load(.formatDescriptions)[0]
let source = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
reader.add(source)
let writer = AVAssetWriter(contentType: .mpeg4Movie)
writer.outputFileTypeProfile = .mpeg4AppleHLS
writer.delegate = segments
writer.preferredOutputSegmentInterval = CMTime(seconds: 4, preferredTimescale: 600)
writer.initialSegmentStartTime = .zero
let sink = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: desc)
writer.add(sink)
guard writer.startWriting() && reader.startReading() else {
    throw writer.error ?? reader.error ?? CocoaError(.fileWriteUnknown)
}
writer.startSession(atSourceTime: .zero)
while let sample = source.copyNextSampleBuffer() {
    while !sink.isReadyForMoreMediaData {
        if let error = writer.error { throw error }
        try await Task.sleep(for: .milliseconds(2))
    }
    guard sink.append(sample) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
}
sink.markAsFinished()
await writer.finishWriting()
guard writer.status == .completed, segments.count == 10 else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
var list = """
    #EXTM3U
    #EXT-X-VERSION:7
    #EXT-X-TARGETDURATION:4
    #EXT-X-MEDIA-SEQUENCE:0
    #EXT-X-PLAYLIST-TYPE:VOD
    #EXT-X-MAP:URI="init.mp4"

    """
for i in 0..<segments.count { list += "#EXTINF:4.000,\n\(i).m4s\n" }
list += "#EXT-X-ENDLIST\n"
try list.write(to: segments.folder.appendingPathComponent("Dusk.m3u8"), atomically: true, encoding: .utf8)
print("\(segments.count) HLS segments")
