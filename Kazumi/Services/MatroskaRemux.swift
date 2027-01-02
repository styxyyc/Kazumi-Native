import AVFoundation
import Foundation
import KazumiCore

/// Reads a stable private file. Every output track is a native MP4 track.
/// Preserve coded samples where possible. Opus is decoded into Apple Lossless.
enum MatroskaRemux {
    private typealias Sample = CMReadySampleBuffer<CMSampleBuffer.DynamicContent>
    private typealias Packet = MatroskaMovie.Packet

    private enum Stream {
        case video(MatroskaVideoTimeline, (Data, Bool) throws -> Data)
        case dolby(MatroskaDolby)
        case opus(MatroskaOpusDecoder)
        case audio(MatroskaAAC)
        case lossless(MatroskaFLAC)
        case subtitles([MatroskaCaption])
    }

    private final class Input {
        let track: MatroskaMovie.Track
        let source: FileHandle
        let stream: Stream
        let origin: Int64
        let format: CMFormatDescription
        let writerInput: AVAssetWriterInput
        let output: AVAssetWriterInput.SampleBufferReceiver
        let count: Int
        private var nextAudio: Int64?
        private var ready: Sample?
        private var index = 0
        var done: Bool { index == count }
        var captionBytes: Int {
            guard case .subtitles(let samples) = stream else { return 0 }
            return samples.reduce(0) { $0 + $1.data.count }
        }

        init(
            track: MatroskaMovie.Track, origin: Int64, source: FileHandle, writer: AVAssetWriter,
            picture: CGSize? = nil
        ) throws {
            self.source = source
            self.origin = origin
            self.track = track
            let type: AVMediaType
            var settings: [String: Any]?
            switch track.codec {
            case .avc, .hevc:
                type = .video
                let description = try MatroskaVideo(codec: track.codec, configuration: track.configuration)
                let parameters = description.parameterSets
                let length = description.headerLength
                format =
                    try description.hevc
                    ? CMFormatDescription(hevcParameterSets: parameters, nalUnitHeaderLength: length)
                    : CMFormatDescription(h264ParameterSets: parameters, nalUnitHeaderLength: length)
                guard (1...16384).contains(format.dimensions.width),
                    (1...16384).contains(format.dimensions.height)
                else { throw MatroskaIssue.video }
                stream = try .video(MatroskaVideoTimeline(track: track)) { bytes, _ in
                    try description.validate(bytes)
                    return bytes
                }
                count = track.packets.count
            case .av1:
                type = .video
                let config = try MatroskaAV1(
                    configuration: track.configuration, width: track.width, height: track.height)
                format = try av1Format(config)
                stream = try .video(MatroskaVideoTimeline(track: track)) { try config.sample($0, first: $1) }
                count = track.packets.count
            case .ac3, .eac3:
                type = .audio
                guard let first = track.packets.first else { throw MatroskaIssue.audio }
                try source.seek(toOffset: UInt64(first.offset))
                let prefix = try source.read(upToCount: min(first.size, 8)) ?? Data()
                let config = try MatroskaDolby(codec: track.codec, prefix: prefix, packetSize: first.size)
                let audio = AudioStreamBasicDescription(
                    mSampleRate: Double(config.frequency),
                    mFormatID: config.enhanced ? kAudioFormatEnhancedAC3 : kAudioFormatAC3, mFormatFlags: 0,
                    mBytesPerPacket: 0, mFramesPerPacket: UInt32(config.samples), mBytesPerFrame: 0,
                    mChannelsPerFrame: UInt32(config.channels), mBitsPerChannel: 0, mReserved: 0)
                format = try CMFormatDescription(audioStreamBasicDescription: audio, magicCookie: config.cookie)
                stream = .dolby(config)
                count = track.packets.count
            case .opus:
                type = .audio
                let decoder = try MatroskaOpusDecoder(track)
                format = decoder.format
                settings = decoder.settings
                stream = .opus(decoder)
                count = track.packets.count
            case .aac:
                type = .audio
                let config = try MatroskaAAC(configuration: track.configuration)
                format = try CMFormatDescription(
                    audioStreamBasicDescription: AudioStreamBasicDescription(
                        mSampleRate: Double(config.frequency), mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 2,
                        mBytesPerPacket: 0, mFramesPerPacket: 1024, mBytesPerFrame: 0,
                        mChannelsPerFrame: UInt32(config.channels), mBitsPerChannel: 0, mReserved: 0),
                    magicCookie: config.cookie)
                stream = .audio(config)
                count = track.packets.count
            case .flac:
                type = .audio
                let config = try MatroskaFLAC(configuration: track.configuration)
                let depth =
                    config.bits == 16
                    ? kAppleLosslessFormatFlag_16BitSourceData : kAppleLosslessFormatFlag_24BitSourceData
                format = try CMFormatDescription(
                    audioStreamBasicDescription: AudioStreamBasicDescription(
                        mSampleRate: Double(config.frequency), mFormatID: kAudioFormatFLAC, mFormatFlags: depth,
                        mBytesPerPacket: 0, mFramesPerPacket: UInt32(config.blockSize), mBytesPerFrame: 0,
                        mChannelsPerFrame: UInt32(config.channels), mBitsPerChannel: 0, mReserved: 0),
                    magicCookie: config.cookie)
                stream = .lossless(config)
                count = track.packets.count
            case .utf8, .ass, .webvtt:
                type = .subtitle
                let captions = try MatroskaCaption.samples(track: track, origin: origin, source: source)
                stream = .subtitles(captions)
                count = captions.count
                format = try MatroskaCaption.format()
            }
            guard count > 0 else { throw MatroskaIssue.invalidFile }
            if let settings, !writer.canApply(outputSettings: settings, forMediaType: type) {
                throw MatroskaIssue.audio
            }
            let input = AVAssetWriterInput(mediaType: type, outputSettings: settings, sourceFormatHint: format)
            if let name = track.name, !name.isEmpty, name.utf8.count <= 256 {
                let title = AVMutableMetadataItem()
                title.identifier = .commonIdentifierTitle
                title.value = name as NSString
                input.metadata = [title]
            }
            if let language = track.language, language.utf8.count <= 35,
                language.utf8.allSatisfy({
                    (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || (48...57).contains($0)
                })
            {
                if language.count == 3 && language.utf8.allSatisfy({ (97...122).contains($0) }) {
                    input.languageCode = language
                } else if [2, 3].contains(
                    language.split(separator: "-", omittingEmptySubsequences: false).first?.count ?? 0)
                {
                    input.extendedLanguageTag = language
                }
            }
            if type == .video { input.mediaTimeScale = 90_000 }
            if type == .subtitle, let picture {
                input.naturalSize = picture
                input.mediaTimeScale = 1000
            }
            guard writer.canAdd(input) else { throw MatroskaIssue.unsupportedLayout }
            writerInput = input
            output = writer.inputReceiver(for: input)
        }

        private func ns(_ value: Int64) -> CMTime { CMTime(value: value, timescale: 1_000_000_000) }

        private func bytes(_ frame: Packet) throws -> Data {
            try source.seek(toOffset: UInt64(frame.offset))
            guard let bytes = try source.read(upToCount: frame.size), bytes.count == frame.size else {
                throw MatroskaIssue.invalidFile
            }
            return bytes
        }

        private func audioTiming(_ frame: Packet, frequency: Int, samples: Int) throws -> CMSampleTimingInfo {
            let rate = CMTimeScale(frequency)
            var tick = ns(frame.time - origin).convertScale(rate, method: .roundHalfAwayFromZero).value
            if let expected = nextAudio {
                // Source timestamps are often quantized to whole milliseconds.
                if abs(expected - tick) <= Int64(frequency / 200) { tick = expected }
                guard tick >= expected else { throw MatroskaIssue.timing }
            }
            nextAudio = tick + Int64(samples)
            let start = CMTime(value: tick, timescale: rate)
            return .init(
                duration: CMTime(value: Int64(samples), timescale: rate),
                presentationTimeStamp: start, decodeTimeStamp: .invalid)
        }

        private func prepare() throws -> Sample? {
            var sampleCount = 1
            let data: Data
            let timing: CMSampleTimingInfo
            var flags = CMSampleBuffer.SampleAttachments()
            switch stream {
            case .video(let timeline, let prepareVideo):
                let frame = track.packets[index]
                data = try prepareVideo(bytes(frame), index == 0)
                let clock = try timeline.clock(at: index)
                timing = .init(
                    duration: ns(clock.duration), presentationTimeStamp: ns(frame.time - origin),
                    decodeTimeStamp: ns(clock.decode - origin))
                flags.isNotSync = !frame.sync
                flags.dependsOnOthers = !frame.sync
            case .dolby(let config):
                let frame = track.packets[index]
                data = try bytes(frame)
                let packet = try MatroskaDolby(codec: track.codec, prefix: data, packetSize: data.count)
                guard config.frequency == packet.frequency, config.mode == packet.mode,
                      config.lfe == packet.lfe, config.samples == packet.samples else { throw MatroskaIssue.audio }
                timing = try audioTiming(frame, frequency: config.frequency, samples: packet.samples)
            case .opus(let decoder):
                let frame = track.packets[index]
                let packet = try bytes(frame)
                let length = try MatroskaOpus.validate(packet)
                let clock = try audioTiming(frame, frequency: 48_000, samples: length)
                guard let chunk = try decoder.decode(packet, samples: length, last: index + 1 == count) else {
                    return nil
                }
                data = chunk.data
                sampleCount = chunk.frames
                let start = clock.presentationTimeStamp + CMTime(value: Int64(chunk.offset), timescale: 48_000)
                timing = .init(duration: CMTime(value: 1, timescale: 48_000),
                               presentationTimeStamp: start, decodeTimeStamp: .invalid)
            case .audio(let config):
                let frame = track.packets[index]
                data = try bytes(frame)
                timing = try audioTiming(frame, frequency: config.frequency, samples: 1024)
            case .lossless(let config):
                let frame = track.packets[index]
                data = try bytes(frame)
                let samples = try config.samples(in: data, index: index, last: index + 1 == count)
                timing = try audioTiming(frame, frequency: config.frequency, samples: samples)
            case .subtitles(let entries):
                let item = entries[index]
                data = item.data
                timing = .init(
                    duration: ns(item.length), presentationTimeStamp: ns(item.start), decodeTimeStamp: .invalid)
            }
            let properties = CMSampleBuffer.SamplePropertiesCollection(
                sampleCount: sampleCount, sizes: .uniform(data.count / sampleCount),
                timings: .sequential(startingAt: timing))
            var sample = CMReadySampleBuffer(
                dataBuffer: CMReadOnlyDataBlockBuffer(data),
                formatDescription: format, sampleProperties: properties)
            // Explicitly write dependency flags onto the actual sample. Missing
            // sync metadata prevents accurate random access with reordered frames.
            if case .video = stream { sample.sampleProperties[0].attachments = flags }
            if track.codec != .opus && (track.trimStart > 0 || track.trimEnd > 0) {
                let start = index == 0 ? track.trimStart : 0
                let end = index + 1 == count ? track.trimEnd : 0
                guard ns(start + end) < timing.duration else { throw MatroskaIssue.timing }
                if #available(macOS 27, iOS 27, *) {
                    if start > 0 { sample.attachments.trimDurationAtStart = ns(start) }
                    if end > 0 { sample.attachments.trimDurationAtEnd = ns(end) }
                } else {
                    sample.withUnsafeSampleBuffer { buffer in
                        func trim(_ key: CFString, _ value: Int64) {
                            guard value > 0 else { return }
                            CMSetAttachment(buffer, key: key, value: CMTimeCopyAsDictionary(ns(value), allocator: nil),
                                            attachmentMode: kCMAttachmentMode_ShouldPropagate)
                        }
                        trim(kCMSampleBufferAttachmentKey_TrimDurationAtStart, start)
                        trim(kCMSampleBufferAttachmentKey_TrimDurationAtEnd, end)
                    }
                }
            }
            return CMReadySampleBuffer(sample)
        }

        func advance() throws -> Bool {
            guard !done else { return false }
            if ready == nil { ready = try prepare() }
            if let ready, try !output.appendImmediately(ready) { return false }
            self.ready = nil
            index += 1
            if done { output.finish() }
            return true
        }
    }

    private static func group(_ inputs: [Input], writer: AVAssetWriter, required: Bool) throws {
        guard !inputs.isEmpty, inputs.count > 1 || !required else { return }
        let choices = inputs.map(\.writerInput)
        let selected = inputs.first(where: { $0.track.isDefault })?.writerInput ?? (required ? choices.first : nil)
        let group = AVAssetWriterInputGroup(inputs: choices, defaultInput: selected)
        guard writer.canAdd(group) else { throw MatroskaIssue.unsupportedLayout }
        writer.add(group)
    }

    private struct Stalled: Error {}
    typealias Progress = @Sendable (Double) async -> Void

    // Even an MP4 without container overhead must fit the compressed streams.
    // Use a lower bound so attachments or chapter data in large MKVs do not
    // cause files that could fit to be rejected. Leave unknown capacity to I/O.
    static func checkSpace(_ movie: MatroskaMovie, available: Int64?) throws {
        guard let available, available >= 0 else { return }
        let minimum = ([movie.video] + movie.audio).reduce(Int64(0)) { total, track in
            track.packets.reduce(total) { $0 + Int64($1.size) }
        }
        if available < minimum {
            let required = ByteCountFormatter.string(fromByteCount: minimum, countStyle: .file)
            throw MediaError.message("本机空间不足。创建 MKV 播放副本至少需要 \(required) 可用空间，请先在“本地媒体”中管理空间。")
        }
    }

    @concurrent static func convert(
        _ file: URL, to destination: URL, skippingTracks: Set<Int> = [],
        expected: MatroskaInspection? = nil, progress: Progress? = nil
    ) async throws {
        guard file.isFileURL, destination.isFileURL, !FileManager.default.fileExists(atPath: destination.path)
        else {
            throw MatroskaIssue.write
        }
        try Task.checkCancellation()
        let movie = try MatroskaMovie(file: file, skippingTracks: skippingTracks, expected: expected)
        let volume = try? destination.deletingLastPathComponent().resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey
        ])
        try checkSpace(movie, available: volume?.volumeAvailableCapacityForImportantUsage)
        await progress?(0.08)
        do {
            try await write(movie, file: file, to: destination, progress: progress)
        } catch is Stalled {
            // A stalled system writer cannot be restarted. Reopen once using the
            // same immutable index, only after the partial output has gone away.
            try Task.checkCancellation()
            guard !FileManager.default.fileExists(atPath: destination.path) else { throw MatroskaIssue.write }
            do { try await write(movie, file: file, to: destination, progress: progress) } catch is Stalled {
                throw MatroskaIssue.write
            }
        }
    }

    private static func write(
        _ movie: MatroskaMovie, file: URL, to destination: URL, progress: Progress?
    ) async throws {
        try Task.checkCancellation()
        let source = try FileHandle(forReadingFrom: file)
        defer { try? source.close() }
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        var complete = false
        defer {
            if !complete {
                if writer.status == .writing { writer.cancelWriting() }
                try? FileManager.default.removeItem(at: destination)
            }
        }
        func input(_ track: MatroskaMovie.Track) throws -> Input {
            try Input(track: track, origin: movie.origin, source: source, writer: writer)
        }
        let video = try input(movie.video)
        let audio = try movie.audio.map(input)
        let dimensions = video.format.dimensions
        let size = CGSize(width: Int(dimensions.width), height: Int(dimensions.height))
        var captionBytes = 0
        var captionCount = 0
        let subtitles = try movie.subtitles.map {
            let stream = try Input(track: $0, origin: movie.origin, source: source, writer: writer, picture: size)
            captionBytes += stream.captionBytes
            captionCount += stream.count
            guard captionBytes <= 16 << 20, captionCount <= 180_000 else { throw MatroskaIssue.resourceLimit }
            return stream
        }
        try group(audio, writer: writer, required: true)
        try group(subtitles, writer: writer, required: false)
        let inputs = [video] + audio + subtitles
        let total = inputs.reduce(0) { $0 + $1.count }
        var finished = 0
        var lastPercent = 8
        try Task.checkCancellation()
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        var lastWrite = ContinuousClock.now
        while inputs.contains(where: { !$0.done }) {
            try Task.checkCancellation()
            guard writer.status == .writing else { throw writer.error ?? MatroskaIssue.write }
            let advanced = try autoreleasepool {
                var written = 0
                for input in inputs where !input.done {
                    if try input.advance() { written += 1 }
                }
                return written
            }
            if advanced > 0 {
                finished += advanced
                let percent = 8 + 88 * finished / total
                if percent > lastPercent {
                    lastPercent = percent
                    await progress?(Double(percent) / 100)
                }
                lastWrite = .now
            } else {
                guard lastWrite.duration(to: .now) < .seconds(25) else { throw Stalled() }
                try await Task.sleep(for: .milliseconds(2))
            }
        }
        try Task.checkCancellation()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? MatroskaIssue.write }
        await progress?(0.98)
        try Task.checkCancellation()
        try await verify(destination, expected: movie)
        try Task.checkCancellation()
        complete = true
    }

    private static func verify(_ file: URL, expected: MatroskaMovie) async throws {
        let asset = AVURLAsset(url: file)
        let sounds = try await asset.loadTracks(withMediaType: .audio)
        guard try await asset.load(.isPlayable),
            try await asset.loadTracks(withMediaType: .video).count == 1,
            sounds.count == expected.audio.count,
            try await asset.loadTracks(withMediaType: .subtitle).count == expected.subtitles.count
        else {
            throw MatroskaIssue.verification
        }
        guard let first = expected.video.packets.first else { throw MatroskaIssue.video }
        let start = CMTime(value: first.time - expected.origin, timescale: 1_000_000_000)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 128, height: 128)
        do { _ = try await generator.image(at: start) } catch { throw MatroskaIssue.verification }
        // A generic MIME prediction cannot disqualify an actual local file.
        // Keep the Dolby probes and also inspect AAC when the prediction is negative.
        for (source, track) in zip(expected.audio, sounds) {
            if source.codec == .aac, PlaybackCapabilities.apple.allowsLocalRemux(
                video: expected.video.codec, audio: source.codec) { continue }
            try Task.checkCancellation()
            let reader = try AVAssetReader(asset: asset)
            let audio = reader.outputProvider(
                for: AVAssetReaderTrackOutput(
                    track: track,
                    outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM]))
            defer { reader.cancelReading() }
            try reader.start()
            guard let sample = try await audio.next(), sample.sampleCount > 0 else { throw MatroskaIssue.audio }
        }
    }
}
