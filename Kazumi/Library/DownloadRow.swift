import KazumiCore
import SwiftUI

struct DownloadRow: View {
    @Environment(AppModel.self) private var app
    let job: DownloadJob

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
                Text(job.title).font(.subheadline.bold()).lineLimit(2)
                Text(status).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("transfer-" + job.state.rawValue)
                if job.state == .transferring || job.state == .paused {
                    ProgressView(value: job.fraction)
                }
            }
            Spacer(minLength: 0)
            if job.state == .transferring || job.state == .paused {
                Button {
                    app.downloads.toggle(job.id)
                } label: {
                    Image(systemName: job.state == .paused ? "play.fill" : "pause.fill").frame(
                        width: 44, height: 44)
                }.accessibilityLabel(job.state == .paused ? "继续下载" : "暂停下载")
            }
            if job.state == .failed {
                Button("重试") { app.play(job.show, episode: job.number, action: .download) }
            }
            if job.state != .verifying {
                Button {
                    app.downloads.cancel(job.id)
                } label: {
                    Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                }.accessibilityLabel(job.state == .failed ? "移除下载任务" : "取消下载")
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
        }
    }
}
#endif
