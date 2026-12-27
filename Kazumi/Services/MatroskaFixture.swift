#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import Foundation
import AVFoundation

/// Constructs a Matroska file from the bundled silent short for system integration tests.
/// Each audio track is newly encoded silence. No external files or server are used.
struct MatroskaFixture {
    struct Packet {
        var pts: Int
        var dts: Int
        var key: Bool
        var track: Int
        var data: Data
    }

    static func packets(asset: AVAsset, track: AVAssetTrack, number: Int) async throws -> [Packet] {
        let reader = try AVAssetReader(asset: asset)
        let source = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        let samples = reader.outputProvider(for: source)
        try reader.start()
        var packets: [Packet] = []
        while let sample = try await samples.next() {
            try Task.checkCancellation()
            guard let content = CMReadySampleBuffer<CMReadOnlyDataBlockBuffer>(sample) else { continue }
            let data = try content.content.withUnsafeBlockBuffer { try $0.dataBytes() }
            var start = 0
            for prop in content.sampleProperties {
                let size = prop.size ?? data.count
                guard size > 0, size <= data.count - start else { throw CocoaError(.fileReadCorruptFile) }
                let pts = Int((prop.timing.presentationTimeStamp.seconds * 1e3).rounded())
                var dts = pts
                if prop.timing.decodeTimeStamp.isNumeric {
                    dts = Int((prop.timing.decodeTimeStamp.seconds * 1e3).rounded())
                }
                let bytes = data.subdata(in: start..<start + size)
                start += size
                packets.append(
                    Packet(pts: pts, dts: dts, key: !prop.attachments.isNotSync, track: number, data: bytes))
            }
        }
        return packets
    }

    static func audioFile(_ file: URL, seconds: Int, flacBits: Int? = nil, channels: Int = 2) throws {
        var settings: [String: Any] = [AVSampleRateKey: 48000, AVNumberOfChannelsKey: channels]
        if let flacBits {
            settings[AVFormatIDKey] = kAudioFormatFLAC
            settings[AVEncoderBitDepthHintKey] = flacBits
        } else {
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderBitRateKey] = 96000
        }
        // The encoder uses the source PCM format in addition to the depth hint.
        let pcm: AVAudioCommonFormat = flacBits == 16 ? .pcmFormatInt16 : .pcmFormatFloat32
        let output = try AVAudioFile(forWriting: file, settings: settings, commonFormat: pcm, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: 48000) else {
            throw CocoaError(.fileWriteUnknown)
        }
        buffer.frameLength = 48000
        for ch in 0..<channels {
            if let samples = buffer.floatChannelData {
                samples[ch].update(repeating: 0, count: 48000)
            } else if let samples = buffer.int16ChannelData {
                samples[ch].update(repeating: 0, count: 48000)
            } else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        for _ in 0..<seconds {
            try Task.checkCancellation()
            try output.write(from: buffer)
        }
        output.close()
    }

    private static func flacTrack(
        in folder: URL, seconds: Int, bits: Int, channels: Int
    ) async throws -> (Data, [Packet]) {
        let url = folder.appendingPathComponent(UUID().uuidString + ".flac")
        defer { try? FileManager.default.removeItem(at: url) }
        try audioFile(url, seconds: seconds, flacBits: bits, channels: channels)
        let data = try Data(contentsOf: url)
        var offset = 4
        while true {
            guard offset <= data.count - 4 else { throw CocoaError(.fileReadCorruptFile) }
            let last = data[offset] & 0x80 != 0
            let size = Int(data[offset + 1]) << 16 | Int(data[offset + 2]) << 8 | Int(data[offset + 3])
            offset += 4 + size
            if last { break }
        }
        guard offset < data.count else { throw CocoaError(.fileReadCorruptFile) }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let frames = try await packets(asset: asset, track: track, number: 3)
        var codec = int(0x83, 2) + str(0x86, "A_FLAC") + element(0x63A2, data.prefix(offset))
        codec += element(0xE1, double(0xB5, 48_000) + int(0x9F, channels) + int(0x6264, bits))
        return (codec, frames)
    }

    static func bytes(_ number: UInt64, _ length: Int = 0) -> Data {
        var n = number.bigEndian
        let count = length > 0 ? length : max(1, (64 - number.leadingZeroBitCount + 7) / 8)
        return withUnsafeBytes(of: &n) { Data($0.suffix(count)) }
    }
    static func size(_ n: Int) -> Data {
        var count = 1
        while n >= (1 << (7 * count)) - 1 { count += 1 }
        return bytes(UInt64(n) | (1 << (7 * count)), count)
    }
    static func element(_ id: UInt64, _ contents: Data) -> Data { bytes(id) + size(contents.count) + contents }
    static func int(_ id: UInt64, _ n: Int) -> Data { element(id, bytes(UInt64(n))) }
    static func str(_ id: UInt64, _ string: String) -> Data { element(id, Data(string.utf8)) }
    static func double(_ id: UInt64, _ value: Double) -> Data { element(id, bytes(value.bitPattern, 8)) }

    @concurrent static func make(
        video: URL, folder: URL, flacBits: Int? = nil, flacChannels: Int = 2, episode: Bool = false,
        captions: [(Int, String)]? = nil
    ) async throws -> URL {
        let repetitions = episode ? 36 : 1
        let duration = 40 * repetitions
        func repeatClip(_ packets: [Packet]) -> [Packet] {
            guard repetitions > 1 else { return packets }
            return (0..<repetitions).flatMap { i in
                let offset = i * 40_000
                return packets.map {
                    Packet(pts: $0.pts + offset, dts: $0.dts + offset, key: $0.key, track: $0.track, data: $0.data)
                }
            }
        }
        let src = AVURLAsset(url: video)
        guard let track = try await src.loadTracks(withMediaType: .video).first,
            let format = try await track.load(.formatDescriptions).first,
            let atoms = CMFormatDescriptionGetExtension(
                format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms)
                as? [String: Data],
            let cookie = atoms["avcC"] ?? atoms["hvcC"]
        else { throw CocoaError(.fileReadCorruptFile) }
        let rate = try await track.load(.nominalFrameRate)
        let videoCodec = atoms["avcC"] != nil ? "V_MPEG4/ISO/AVC" : "V_MPEGH/ISO/HEVC"
        guard rate > 0 else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let audio = folder.appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: audio) }
        try audioFile(audio, seconds: duration)
        let sound = AVURLAsset(url: audio)
        guard let audioTrack = try await sound.loadTracks(withMediaType: .audio).first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var pictures = try await packets(asset: src, track: track, number: 1)
        let start = pictures.map(\.pts).min() ?? 0
        for index in pictures.indices { pictures[index].pts -= start; pictures[index].dts -= start }
        let frames = try await packets(asset: sound, track: audioTrack, number: 2).filter {
            (0..<(duration * 1000)).contains($0.pts)
        }

        var header = int(0x4286, 1) + int(0x42F7, 1) + int(0x42F2, 4) + int(0x42F3, 8)
        header += str(0x4282, "matroska") + int(0x4287, 4) + int(0x4285, 2)
        var common = int(0x2AD7B1, 1_000_000) + double(0x4489, Double(duration) * 1000)
        common += str(0x4D80, "KazumiTests") + str(0x5741, "KazumiTests")
        var vid = int(0xD7, 1) + int(0x73C5, 1) + int(0x83, 1) + str(0x86, videoCodec)
        vid += int(0x23E383, Int((1e9 / Double(rate)).rounded())) + element(0x63A2, cookie)
        vid += element(0xE0, int(0xB0, Int(format.dimensions.width)) + int(0xBA, Int(format.dimensions.height)))
        var aac = int(0x83, 2) + str(0x86, "A_AAC")
        aac += element(0x63A2, Data([0x11, 0x90])) + element(0xE1, double(0xB5, 48_000) + int(0x9F, 2))
        let audio1 = int(0xD7, 2) + int(0x73C5, 2) + str(0x22B59C, "jpn") + aac
        let other: Data
        let more: [Packet]
        if let flacBits {
            (other, more) = try await flacTrack(
                in: folder, seconds: duration, bits: flacBits, channels: flacChannels)
        } else {
            other = aac
            more = frames.map { Packet(pts: $0.pts, dts: $0.dts, key: true, track: 3, data: $0.data) }
        }
        let audio2 = int(0xD7, 3) + int(0x73C5, 3) + str(0x22B59C, "eng") + int(0x88, 0) + other
        let text = int(0xD7, 4) + int(0x73C5, 4) + int(0x83, 17) + str(0x22B59C, "zho") + str(0x86, "S_TEXT/UTF8")
        let allTracks = element(0xAE, vid) + element(0xAE, audio1) + element(0xAE, audio2) + element(0xAE, text)
        var segment = element(0x1549A966, common) + element(0x1654AE6B, allTracks)
        var clusterTime = 0
        var cluster = int(0xE7, clusterTime)
        let lines = captions ?? [(100, "暮色映在湖面上"), (1500, "群山渐远"), (18000, "山风吹过")]
        let words = lines.map {
            Packet(pts: $0.0, dts: $0.0, key: true, track: 4, data: Data($0.1.utf8))
        }
        let all = repeatClip(pictures) + frames + more + repeatClip(words)
        for frame in all.sorted(by: { $0.dts < $1.dts }) {
            if frame.pts - clusterTime >= 4000 {
                segment += element(0x1F43B675, cluster)
                clusterTime = frame.pts
                cluster = int(0xE7, clusterTime)
            }
            let tick = UInt16(bitPattern: Int16(frame.pts - clusterTime))
            var block = Data([
                UInt8(0x80 + frame.track), UInt8(tick >> 8), UInt8(tick & 0xff), frame.key ? 0x80 : 0,
            ])
            block += frame.data
            if frame.track == 4 {
                block[3] = 0
                cluster += element(0xA0, element(0xA1, block) + int(0x9B, captions == nil ? 10000 : 3900))
            } else {
                cluster += element(0xA3, block)
            }
        }
        segment += element(0x1F43B675, cluster)
        let url = folder.appendingPathComponent("暮色湖畔.mkv")
        try (element(0x1A45DFA3, header) + element(0x18538067, segment)).write(to: url)
        return url
    }
}
#endif
