import Foundation
import AVFoundation
import KazumiCore
@main struct VerifyMatroska {
    static func main() async {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "Kazumi-Test-" + UUID().uuidString, directoryHint: .isDirectory)
        let file = folder.appendingPathComponent("Remux.mp4")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let demo = CommandLine.arguments.contains("--demo")
            let clip = URL(filePath: demo ? ".builds/MoonTrain.mp4" : "Kazumi/Resources/Dusk.mp4")
            let useHEVC = CommandLine.arguments.contains("--hevc")
            var source = clip
            if useHEVC {
                let asset = AVURLAsset(url: clip)
                guard
                    let session = AVAssetExportSession(
                        asset: asset, presetName: AVAssetExportPresetHEVCHighestQuality)
                else {
                    throw MatroskaIssue.video
                }
                source = folder.appendingPathComponent("HEVC.mov")
                try await session.export(to: source, as: .mov)
            }
            let bits =
                CommandLine.arguments.contains("--flac16")
                ? 16 : demo || CommandLine.arguments.contains("--flac") ? 24 : nil
            let channels = CommandLine.arguments.contains("--mono") ? 1 : 2
            let episode = CommandLine.arguments.contains("--episode")
            let length = episode ? 1440 : 40
            if demo && (episode || bits != 24 || channels != 2 || useHEVC) { throw MediaError.unexpectedData }
            let input = try await MatroskaFixture.make(
                video: source, folder: folder, flacBits: bits, flacChannels: channels,
                episode: episode, captions: demo ? nightCaptions : nil)
            let scan = try MatroskaMovie(file: input)
            guard scan.video.codec == (useHEVC ? .hevc : .avc) else { throw MatroskaIssue.video }
            guard scan.audio.last?.codec == (bits != nil ? .flac : .aac) else { throw MatroskaIssue.audio }
            if let bits, let track = scan.audio.last {
                let flac = try MatroskaFLAC(configuration: track.configuration)
                guard flac.bits == bits, flac.channels == channels else { throw MatroskaIssue.audio }
                print("FLAC", bits, "bits,", channels, "channel(s)")
            }
            print("codec", scan.video.codec, "samples", scan.video.packets.count)
            guard scan.video.packets.count == length * 24 else { throw MatroskaIssue.video }
            let start = ContinuousClock.now
            try await MatroskaRemux.convert(input, to: file)
            print("conversion", start.duration(to: .now))
            let asset = AVURLAsset(url: file)
            let time = try await asset.load(.duration).seconds
            let video = try await asset.loadTracks(withMediaType: .video)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            let subs = try await asset.loadTracks(withMediaType: .subtitle)
            print(file.lastPathComponent, time, "video", video.count, "audio", audio.count, "text", subs.count)
            guard abs(time - Double(length)) < 0.06, video.count == 1, audio.count == 2, subs.count == 1 else {
                throw MatroskaIssue.verification
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.06, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
            let targets =
                [1, 3, 6, 34, 38, 14, 27, 8] + (episode ? [1439, 40, 719, 1200, 480, 1410, 119, 600] : [])
            for second in targets {
                let frame = try await generator.image(at: CMTime(seconds: Double(second), preferredTimescale: 600))
                guard abs(frame.actualTime.seconds - Double(second)) <= 0.07 else {
                    throw MatroskaIssue.verification
                }
                print(second, frame.actualTime.seconds)
            }
            for (track, original) in zip(audio, scan.audio) {
                let output = AVAssetReaderTrackOutput(
                    track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
                let reader = try AVAssetReader(asset: asset)
                let provider = reader.outputProvider(for: output)
                try reader.start()
                var count = 0
                while let packet = try await provider.next() {
                    if let frame = CMReadySampleBuffer<CMReadOnlyDataBlockBuffer>(packet) {
                        count += frame.sampleCount
                    }
                }
                let duration = try await track.load(.timeRange).duration.seconds
                print("decoded", original.codec, count, duration)
                let expected = length * 48_000
                guard count == expected || (original.codec == .aac && count == expected - 2112),
                    abs(duration - Double(length)) <= (original.codec == .flac ? 0.001 : 0.05)
                else { throw MatroskaIssue.verification }
            }
            if demo {
                guard scan.subtitles.first?.packets.count == nightCaptions.count else {
                    throw MatroskaIssue.verification
                }
                try makeDemo(second: input, temporary: folder)
            }
        } catch { print("failure", error); exit(1) }
    }

    private static let nightCaptions = [
        (1200, "你看，流星。"),
        (7800, "那是你等的车吗？"),
        (14200, "嗯。过了桥，下一站就是家。"),
        (22300, "这么多扇窗，哪一扇是你的？"),
        (32200, "最亮的那一扇。"),
    ]

    private static func makeDemo(second: URL, temporary: URL) throws {
        let fm = FileManager.default
        let root = URL(filePath: ".builds/Examples", directoryHint: .isDirectory)
        let destination = root.appending(path: "暮色湖畔", directoryHint: .isDirectory)
        guard !fm.fileExists(atPath: destination.path) else { throw CocoaError(.fileWriteFileExists) }
        let staging = temporary.appending(path: "Demo", directoryHint: .isDirectory)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        let first = "暮色湖畔 01 · 归鸟"
        try fm.copyItem(
            at: URL(filePath: "Kazumi/Resources/Dusk.mp4"), to: staging.appendingPathComponent(first + ".mp4"))
        try fm.copyItem(at: second, to: staging.appendingPathComponent("暮色湖畔 02 · 末班车.mkv"))
        let words = """
            1
            00:00:01,200 --> 00:00:05,100
            一整天了，风终于停了。

            2
            00:00:08,300 --> 00:00:12,200
            你看，鸟群回来了。

            3
            00:00:17,300 --> 00:00:21,200
            它们怎么知道哪一条路通往家呢？

            4
            00:00:24,800 --> 00:00:28,700
            也许和我们一样，认得对岸的灯。

            5
            00:00:34,100 --> 00:00:38,000
            再等一会儿，末班车就到了。
            """
        let comments = """
            [
              {"p":"0.8,5,16777215","m":"傍晚六点，湖边小站"},
              {"p":"3.2,1,16768410","m":"水面像铺了一层金箔"},
              {"p":"9.5,1,13434879","m":"从左边飞过去的是六只吗？"},
              {"p":"13.8,1,16777215","m":"最后一只也追上来了"},
              {"p":"20.2,5,16777215","m":"远处有一排小灯"},
              {"p":"27.4,1,16777138","m":"想在这里待到天黑"},
              {"p":"33.0,1,14745599","m":"下一站见"}
            ]
            """
        guard try SubtitleTrack(data: Data(words.utf8)).cues.count == 5,
            try BulletTrack(data: Data(comments.utf8)).comments.count == 7
        else { throw MediaError.unexpectedData }
        try words.write(
            to: staging.appendingPathComponent(first + ".zh-Hans.srt"), atomically: true, encoding: .utf8)
        try comments.write(to: staging.appendingPathComponent("第 1 集弹幕.json"), atomically: true, encoding: .utf8)
        let guide = """
            暮色湖畔
            归鸟 / 末班车

            这是两集各 40 秒的原创静音动画。第 2 集的两条测试音轨均为数字静音。

            1. 在 Kazumi 首页点“＋ → 导入文件夹”，选中这个文件夹。核对两集顺序，保留“导入同名字幕”，点导入。
            2. 第一集附简体中文字幕。要看弹幕，点播放器字幕按钮，选“导入弹幕 → 从‘文件’选取”，打开“第 1 集弹幕.json”。
            3. 第一集播放十几秒后退出，再从首页或媒体库点续看。也可以在播放选项里选集，或打开自动连播等到片尾。
            4. 第二集是本地 MKV。导入时应用会生成 MP4 播放副本。在字幕面板选中文内嵌字幕，可切换日语和英语标签的 AAC-LC 与 FLAC 轨道。
            5. 体验结束后可在“媒体库 → 本地媒体 → 管理空间”移除应用副本。这里的原文件会保留。

            素材生成脚本位于 Kazumi Native 工程的 Scripts 目录。动画、字幕和弹幕均为本项目制作，无需注册或接入外部视频站点。
            """
        try guide.write(to: staging.appendingPathComponent("体验说明.txt"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.moveItem(at: staging, to: destination)
        print("Demo folder", destination.lastPathComponent)
    }
}
