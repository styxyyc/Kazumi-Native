import AVFoundation
import KazumiCore
import SwiftUI

/// The header and its close control stay outside the scrolling recovery content.
struct PlaybackRecovery: View {
    let session: PlaybackSession
    @Binding var sheet: PlayerSheet?
    @Environment(AppModel.self) private var app
    @State private var availableCopy: SavedFile?

    private var heading: String {
        if session.mp4ToConfirm != nil { return "确认本集线路" }
        if session.recoveringSource { return "正在恢复播放" }
        return session.issue == nil ? "加载时间较长" : "暂时无法播放"
    }

    private var message: String {
        if session.recoveringSource, session.mp4ToConfirm == nil {
            if let issue = session.issue { return "正在从当前进度试播。\n\(issue)" }
            return "正在从当前进度试播。如果原视频恢复播放，将停止切换。"
        }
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
        // Check just this file when the offer changes, never the whole queue on a progress update.
        .onChange(of: session.recoveryFile(in: app.library), initial: true) { _, file in
            availableCopy = file.flatMap { LocalFiles.location($0) == nil ? nil : $0 }
        }
    }

    private func status(compact: Bool) -> some View {
        let confirming = session.mp4ToConfirm != nil
        return VStack(spacing: compact ? 6 : 10) {
            if !compact {
                if !confirming && (session.recoveringSource || session.issue == nil) {
                    ProgressView().controlSize(.large).tint(.white)
                } else {
                    Image(systemName: confirming ? "play.circle" : "exclamationmark.triangle")
                        .font(.largeTitle).accessibilityHidden(true)
                }
            }
            Text(heading)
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
        Group {
            if let token = session.mp4ToConfirm {
                Button("使用这条线路", systemImage: "checkmark") { session.confirmMP4(token) }
                    .accessibilityIdentifier("confirmMatchedMP4")
            } else {
                Button("重试", systemImage: "arrow.clockwise") { session.retry() }
                    .accessibilityIdentifier("retryPlayback")
            }
        }
        .tint(.white).foregroundStyle(.black).buttonStyle(.glassProminent)
        if !session.queue.isTest {
            if let file = availableCopy, file == session.recoveryFile(in: app.library) {
                let token = session.playbackToken
                Button("用本地副本续播") {
                    if !session.resumeLocalCopy(file, for: token, in: app.library), session.accepts(token) {
                        availableCopy = nil
                    }
                }
                .accessibilityHint("从当前集继续，本次队列只播放本地副本")
                .accessibilityIdentifier("resumeLocalCopy")
            }
            if !app.discovery.offline, let road = session.recoveryRoad?.binding?.road {
                let token = session.playbackToken
                Button("换到线路 \(road + 1)") { session.changeRecoveryRoad(for: token) }
                    .accessibilityIdentifier("changeFailedRoad")
            }
            Button("换源") { sheet = .sources }.accessibilityIdentifier("changeFailedSource")
            if !app.discovery.offline, session.offersProxySettings(for: app.network.route) {
                CatalogProxyRecoveryLink(open: { sheet = .proxy })
                    .accessibilityIdentifier("playbackProxySettings")
            }
        }
        if session.allowsExport, session.issue != nil, let url = session.resolvedURL, WebAddress.allowed(url),
            !session.lastInfuseAttemptFailed
        {
            Button("用 Infuse 打开") { Task { await session.external() } }
                .accessibilityIdentifier("externalRecovery")
        }
    }
}

extension PlaybackSession {
    func recoveryFile(in library: MediaLibrary) -> SavedFile? {
        guard !queue.isTest, !track.url.isFileURL, !resolving, !recoveringSource,
            failure != nil, issue != nil, mp4ToConfirm == nil,
            !renderer.active, !renderer.preparing, !engine.player.isExternalPlaybackActive
        else { return nil }
        return library.entries[show.id]?.files[track.number]
    }

    func resumeLocalCopy(_ file: SavedFile, for token: PlaybackToken, in library: MediaLibrary) -> Bool {
        guard accepts(token), recoveryFile(in: library) == file, let entry = library.entries[show.id],
            let local = Playlist.localCopies(entry, request: request)
        else { return false }
        replace(local)
        return true
    }

    func offersProxySettings(for route: CatalogRoute) -> Bool {
        guard !queue.isTest, !track.url.isFileURL, !resolving, !recoveringSource,
            mp4ToConfirm == nil, issue != nil, let failure,
            failure.reason.offersProxySettings(for: route)
        else { return false }
        switch failure.stage {
        case .page, .manifest, .segment: return true
        case .preparing: return !requiresMP4Proxy
        default: return false
        }
    }

    var recoveryRoad: Playlist? {
        guard let failure, !failure.blocksAutomaticRetry, !failure.reason.proxy,
            failure.stage != .matching, !recoveringSource, !resolving, !queue.isTest,
            queue.roads.count > 1, let currentRoad, queue.roads.indices.contains(currentRoad),
            let rule = track.rule, permitsRule(rule)
        else { return nil }
        let network = CatalogRouting.shared.snapshot
        guard network.route != .invalid, network.path?.status != .unsatisfied else { return nil }

        // A different episode can be playing while queue.initial still points at the first one.
        let seed = Playlist(
            request: request, tracks: queue.tracks, initial: index, binding: queue.binding, roads: queue.roads)
        // A tap walks the original list once, independent of the five automatic trial slots.
        for step in 1..<seed.roads.count {
            let index = (currentRoad + step) % seed.roads.count
            guard let other = SourceSelection.alternative(seed, on: index) else { continue }
            let next = other.tracks[other.initial]
            guard next.number == track.number, next.url != track.url, next.url != resolvedURL,
                WebAddress.allowed(next.url)
            else { continue }
            if case .proxy = network.route, !rule.useWebView || PageResolver.direct(next.url) {
                guard HLSGrant.hasPlaylistExtension(next.url) else { continue }
            }
            return other
        }
        return nil
    }

    func changeRecoveryRoad(for token: PlaybackToken) {
        guard accepts(token), let next = recoveryRoad else { return }
        replace(next)
    }
}
