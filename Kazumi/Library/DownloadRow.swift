import KazumiCore
import SwiftUI

struct DownloadRow: View {
    @Environment(AppModel.self) private var app
    let job: DownloadJob
    var grouped = false

    private var status: String {
        switch job.state {
        case .queued: "等待解析"
        case .connecting: "正在连接视频源"
        case .transferring:
            job.fraction > 0 ? "正在下载  " + job.fraction.formatted(.percent.precision(.fractionLength(0))) : "正在下载"
        case .paused: "已暂停"
        case .failed: job.failure ?? "未能下载"
        case .verifying: "正在检查离线视频"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(grouped ? "第 \(job.number) 集" : job.title).font(.subheadline.bold()).lineLimit(2)
                    .accessibilityLabel(job.title)
                Text(status).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("transfer-" + job.state.rawValue)
                if job.state == .transferring || job.state == .paused {
                    ProgressView(value: job.fraction)
                }
            }
            Spacer(minLength: 0)
            if job.canPause || job.canResume {
                Button {
                    app.downloads.toggle(job.id)
                } label: {
                    Image(systemName: job.canResume ? "play.fill" : "pause.fill").frame(
                        width: 44, height: 44)
                }.accessibilityLabel(job.canResume ? "继续下载" : "暂停下载")
                    .accessibilityHint(job.title)
            }
            if job.state == .failed {
                Button("重试") { app.play(job.show, episode: job.number, action: .download) }
                    .accessibilityHint(job.title)
            }
            if job.state != .verifying {
                Button {
                    app.downloads.cancel(job.id)
                } label: {
                    Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                }.accessibilityLabel(job.state == .failed ? "移除下载任务" : "取消下载")
                    .accessibilityHint(job.title)
            }
        }.buttonStyle(.borderless)
    }
}

#if DEBUG && targetEnvironment(simulator)
struct DownloadFixtureButtons: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Section("本地测试片 · 仅模拟器") {
            ForEach(["Dusk.mp4", "Master.m3u8", "Slow.mp4", "Error.mp4"], id: \.self) { path in
                Button(path) {
                    let id =
                        ["Dusk.mp4": -801, "Master.m3u8": -802, "Slow.mp4": -803, "Error.mp4": -804][path] ?? -800
                    guard let url = URL(string: "http://127.0.0.1:18374/" + path) else { return }
                    let show = Show(id: id, title: "暮色湖畔 · " + path, episodeCount: 1)
                    let track = PlayTrack(number: 1, name: path, url: url, rule: nil, provider: "本机")
                    do { try app.downloads.enqueue(track, show: show, resolved: url) } catch {
                        app.notice = readableError(error)
                    }
                }.accessibilityIdentifier("fixture-" + path)
            }
            Button("两部作品交错下载") {
                guard let url = URL(string: "http://127.0.0.1:18374/Slow.mp4") else { return }
                let series = Show(id: -805, title: "暮色湖畔", episodeCount: 2)
                let other = Show(id: -806, title: "风过松林", episodeCount: 1)
                do {
                    for (show, number) in [(series, 2), (other, 1), (series, 1)] {
                        let track = PlayTrack(number: number, name: "", url: url, rule: nil, provider: "本机")
                        try app.downloads.enqueue(track, show: show, resolved: url)
                    }
                } catch { app.notice = readableError(error) }
            }.accessibilityIdentifier("fixture-downloadGroup")
        }
    }
}
#endif
