// Run after SegmentFixture.swift. The two named audio renditions both contain digital silence.
// xcrun swift Scripts/AlternateTracks.swift .builds/hls
import AVFoundation
import Foundation
import UniformTypeIdentifiers

final class AudioSegments: NSObject, AVAssetWriterDelegate {
    let folder: URL
    var lengths: [Double] = []
    init(_ folder: URL) { self.folder = folder }
    func assetWriter(
        _ writer: AVAssetWriter, didOutputSegmentData data: Data,
        segmentType: AVAssetSegmentType, segmentReport: AVAssetSegmentReport?
    ) {
        if segmentType == .initialization {
            try! data.write(to: folder.appendingPathComponent("silence.mp4"))
        } else {
            try! data.write(to: folder.appendingPathComponent("audio\(lengths.count).m4s"))
            lengths.append(segmentReport?.trackReports.first?.duration.seconds ?? 4)
        }
    }
}

func silentAAC(_ url: URL) throws {
    let file = try AVAudioFile(
        forWriting: url,
        settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 96_000,
        ])
    let block = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000)!
    block.frameLength = 48_000
    for channel in 0..<2 { block.floatChannelData![channel].update(repeating: 0, count: 48_000) }
    for _ in 0..<40 { try file.write(from: block) }
    file.close()
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let scratch = folder.deletingLastPathComponent().appendingPathComponent("Silence.m4a")
try silentAAC(scratch)
let input = AVURLAsset(url: scratch)
let track = try await input.loadTracks(withMediaType: .audio)[0]
let format = try await track.load(.formatDescriptions)[0]
let reader = try AVAssetReader(asset: input)
let source = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
reader.add(source)
let segments = AudioSegments(folder)
let writer = AVAssetWriter(contentType: .mpeg4Movie)
writer.outputFileTypeProfile = .mpeg4AppleHLS
writer.delegate = segments
writer.preferredOutputSegmentInterval = CMTime(seconds: 4, preferredTimescale: 48_000)
writer.initialSegmentStartTime = .zero
let sink = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
writer.add(sink)
guard writer.startWriting() && reader.startReading() else {
    throw writer.error ?? reader.error ?? CocoaError(.fileWriteUnknown)
}
writer.startSession(atSourceTime: .zero)
while let sample = source.copyNextSampleBuffer() {
    while !sink.isReadyForMoreMediaData {
        if let error = writer.error { throw error }
        try await Task.sleep(for: .milliseconds(4))
    }
    guard sink.append(sample) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
}
sink.markAsFinished()
await writer.finishWriting()
guard writer.status == .completed, !segments.lengths.isEmpty else {
    throw writer.error ?? CocoaError(.fileWriteUnknown)
}

let prefix = """
    #EXTM3U
    #EXT-X-VERSION:7
    #EXT-X-TARGETDURATION:4
    #EXT-X-MEDIA-SEQUENCE:0
    #EXT-X-PLAYLIST-TYPE:VOD

    """
var audio = prefix + "#EXT-X-MAP:URI=\"silence.mp4\"\n"
for (index, time) in segments.lengths.enumerated() {
    audio += "#EXTINF:\(time),\naudio\(index).m4s\n"
}
audio += "#EXT-X-ENDLIST\n"
for language in ["zh", "ja"] {
    try audio.write(to: folder.appendingPathComponent("Voice-\(language).m3u8"), atomically: true, encoding: .utf8)
}
for (lang, phrase) in [("zh", "远山上最后一抹霞光。"), ("en", "The last light over the hills.")] {
    var text = prefix
    for n in 0..<10 {
        let name = "Caption-\(lang)-\(n).vtt"
        let start = String(format: "%02d", n * 4)
        let end = String(format: "%02d", n * 4 + 4)
        let caption = """
            WEBVTT
            X-TIMESTAMP-MAP=LOCAL:00:00:00.000,MPEGTS:0

            00:00:\(start).000 --> 00:00:\(end).000
            \(phrase)


            """
        try caption.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        text += "#EXTINF:4.000,\n\(name)\n"
    }
    text += "#EXT-X-ENDLIST\n"
    try text.write(to: folder.appendingPathComponent("Captions-\(lang).m3u8"), atomically: true, encoding: .utf8)
}
let master = """
    #EXTM3U
    #EXT-X-VERSION:7
    #EXT-X-INDEPENDENT-SEGMENTS
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",LANGUAGE="ja",NAME="Japanese",AUTOSELECT=YES,DEFAULT=YES,CHANNELS="2",URI="Voice-ja.m3u8"
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",LANGUAGE="zh",NAME="Chinese",AUTOSELECT=YES,DEFAULT=NO,CHANNELS="2",URI="Voice-zh.m3u8"
    #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="text",LANGUAGE="zh-Hans",NAME="Chinese",AUTOSELECT=YES,DEFAULT=NO,FORCED=NO,URI="Captions-zh.m3u8"
    #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="text",LANGUAGE="en",NAME="English",AUTOSELECT=YES,DEFAULT=NO,FORCED=NO,URI="Captions-en.m3u8"
    #EXT-X-STREAM-INF:BANDWIDTH=1350000,RESOLUTION=1280x720,CODECS="avc1.64001f,mp4a.40.2",AUDIO="audio",SUBTITLES="text"
    Dusk.m3u8

    """
try master.write(to: folder.appendingPathComponent("Tracks.m3u8"), atomically: true, encoding: .utf8)
print("AAC silence duration", segments.lengths.reduce(0, +), "segments", segments.lengths.count)
