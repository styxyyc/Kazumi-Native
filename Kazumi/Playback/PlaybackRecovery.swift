import KazumiCore
import SwiftUI

/// The header and its close control stay outside the scrolling recovery content.
struct PlaybackRecovery: View {
    let session: PlaybackSession
    let chooseSource: () -> Void

    private var message: String {
        if session.recoveringSource { return "正在当前进度试播备用源，原视频恢复后会停止切换。" }
        if let issue = session.issue { return issue }
        if session.resolving { return "正在等待视频源响应。" }
        if session.track.url.isFileURL { return "正在读取视频文件。" }
        return "视频仍在缓冲，加载完成后会自动继续播放。"
    }

    var body: some View {
        GeometryReader { space in
            let wide = space.size.width >= 600 && space.size.height < 365
            ScrollView {
                Group {
                    if wide {
                        HStack(spacing: 24) {
                            status(compact: true)
                                .frame(maxWidth: .infinity)
                            VStack(spacing: 10) { actions }
                                .frame(maxWidth: space.size.width * 0.4)
                        }
                        .frame(maxWidth: 800)
                    } else {
                        VStack(spacing: 18) {
                            status(compact: false)
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 12) { actions }.fixedSize(horizontal: true, vertical: false)
                                VStack(spacing: 12) { actions }
                            }
                        }
                        .frame(maxWidth: 480)
                    }
                }
                .padding(.vertical, wide ? 6 : 16).padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .controlSize(.large)
                .buttonStyle(.glass)
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.center, for: .alignment)
        }
    }

    private func status(compact: Bool) -> some View {
        VStack(spacing: compact ? 6 : 10) {
            if !compact {
                if session.issue == nil {
                    ProgressView().controlSize(.large).tint(.white)
                } else {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).accessibilityHidden(true)
                }
            }
            Text(session.issue == nil ? "加载时间较长" : "暂时无法播放")
                .font(.title3.bold()).accessibilityAddTraits(.isHeader)
            Text(message).font(.body).foregroundStyle(.white.opacity(0.86))
            if session.recoveryPosition > 0.5 {
                Text("续播位置 \(MediaTime.string(session.recoveryPosition))")
                    .monospacedDigit().font(.subheadline).foregroundStyle(.white.opacity(0.8))
                    .accessibilityIdentifier("recoveryTime")
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var actions: some View {
        if session.issue == nil {
            Button("继续等待") { session.continueWaiting() }
                .accessibilityIdentifier("keepWaiting")
        }
        Button("重试", systemImage: "arrow.clockwise") { session.retry() }
            .tint(.white).foregroundStyle(.black).buttonStyle(.glassProminent)
            .accessibilityIdentifier("retryPlayback")
        if !session.queue.isTest {
            Button("换源", action: chooseSource).accessibilityIdentifier("changeFailedSource")
        }
        if session.issue != nil, let url = session.resolvedURL, WebAddress.allowed(url),
            !session.lastInfuseAttemptFailed
        {
            Button("用 Infuse 打开") { Task { await session.external() } }
                .accessibilityIdentifier("externalRecovery")
        }
    }
}
