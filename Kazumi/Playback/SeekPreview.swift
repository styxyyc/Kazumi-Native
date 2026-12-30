import AVFoundation
import KazumiCore
import SwiftUI

struct SeekPreview: View {
    let session: PlaybackSession
    var hint: String? = nil

    @Environment(\.scenePhase) private var phase

    private struct Target: Equatable {
        let token: PlaybackToken
        let item: ObjectIdentifier
        let epoch: NetworkEpoch?
        let hls: Bool
        let seconds: Double
    }

    @State private var generator: AVAssetImageGenerator?
    @State private var stream: HLSSeekPreview?
    @State private var frame: (target: Target, actual: Double, image: CGImage)?
    @State private var nextSample = ContinuousClock.now

    var body: some View {
        let time = session.seeking ?? session.engine.position
        let target = self.target
        let difference = Int(time - session.engine.position)
        let change =
            difference == 0 ? nil : (difference > 0 ? "+" : "−") + MediaTime.string(Double(abs(difference)))
        VStack(spacing: 8) {
            if let frame, frame.target == target, abs(frame.actual - time) <= 0.5 {
                Image(decorative: frame.image, scale: 1).resizable().scaledToFit()
                    .frame(maxWidth: 170, maxHeight: 90).clipShape(.rect(cornerRadius: 10))
            }
            Text(MediaTime.string(time) + " / " + MediaTime.string(session.engine.duration))
                .font(.headline).monospacedDigit()
            if hint != nil || change != nil {
                Text([hint, change].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }.padding(14)
            .background(.black.opacity(0.77), in: .rect(cornerRadius: 19))
            .allowsHitTesting(false)
            .task(id: target) { await preview(target) }
            .onChange(of: target) { previous, next in
                guard let previous, previous.hls else { return }
                guard previous.item == next?.item, previous.token == next?.token, previous.epoch == next?.epoch
                else { session.allowsStreamPreview = false; clear(); return }
                frame = nil
                stream?.cancel()
            }
            .onReceive(
                session.engine.player.publisher(for: \.isExternalPlaybackActive).receive(on: DispatchQueue.main)
            ) { active in
                if active {
                    session.allowsStreamPreview = false
                    if stream != nil { clear() }
                }
            }
            .onDisappear { clear() }
    }

    private var target: Target? {
        let engine = session.engine
        // The relay and custom range loader report transport failures to the
        // playing item. An optional thumbnail must never retire that grant.
        guard phase == .active, let time = session.seeking, time.isFinite,
            engine.ready, !engine.usesControlledTransport,
            let item = engine.player.currentItem, item.status == .readyToPlay,
            item.duration.isNumeric, item.duration.seconds > 0, let asset = item.asset as? AVURLAsset
        else { return nil }
        let package = asset.url.pathExtension.lowercased() == "movpkg"
        guard !package || asset.url.isFileURL else { return nil }
        let network = CatalogRouting.shared.snapshot
        guard PlaybackNetwork.allowsSystemPlayer(asset.url, route: network.route) else { return nil }
        if !asset.url.isFileURL, let rule = session.track.rule, !session.permitsRule(rule) { return nil }
        let hls = engine.hasNetworkStream || package
        if hls {
            guard !session.renderer.active, !session.renderer.preparing, !session.picture.active,
                !engine.player.isExternalPlaybackActive, !session.showingSheet, !session.locked
            else { return nil }
        }
        if engine.hasNetworkStream {
            // Even a second item on the same asset can download whole segments.
            guard session.allowsStreamPreview, let path = network.path, path.status == .satisfied,
                !path.metered, !path.constrained,
                !path.interfaces.isDisjoint(with: [.wifi, .ethernet]),
                session.resolvedURL == asset.url, session.track.rule?.referrer == nil
            else { return nil }
        }
        let point = hls ? time : (time * 2).rounded() / 2
        return Target(
            token: session.playbackToken, item: ObjectIdentifier(item),
            epoch: asset.url.isFileURL ? nil : network.transportEpoch, hls: hls,
            seconds: max(0, min(point, item.duration.seconds - 0.08)))
    }

    private func clear() {
        stream?.stop()
        stream = nil
        generator?.cancelAllCGImageGeneration()
        generator = nil
        frame = nil
    }

    private func previewStream(_ request: Target) async {
        // Only a settled finger starts a seek. Movement cancels the delay.
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        let player = session.engine.player
        guard target == request, session.accepts(request.token), player.rate == 0,
            let item = player.currentItem, let asset = item.asset as? AVURLAsset
        else { return }
        if stream == nil {
            if asset.url.isFileURL {
                guard let preview = await session.engine.makeOfflinePreviewItem(for: item),
                    target == request, session.accepts(request.token)
                else { return }
                stream = HLSSeekPreview(item: preview)
            } else {
                guard WebAddress.allowed(asset.url), await AppleEngine.playbackType(item) == "VOD",
                    !Task.isCancelled, (try? await asset.load(.hasProtectedContent)) == false,
                    !Task.isCancelled, target == request, session.accepts(request.token), player.rate == 0
                else { return }
                stream = HLSSeekPreview(item: AVPlayerItem(asset: asset))
            }
        }
        guard let sample = await stream?.image(at: request.seconds),
            !Task.isCancelled, target == request, session.accepts(request.token), player.rate == 0
        else { return }
        frame = (request, sample.actualTime.seconds, sample.image)
    }

    private func preview(_ request: Target?) async {
        guard !Task.isCancelled else { return }
        guard let request else { clear(); return }
        if request.hls { await previewStream(request); return }
        // Keep the deadline fixed as the finger moves. Only the latest target
        // survives the delay, and a stationary finger costs no more work.
        if nextSample > .now {
            do { try await Task.sleep(until: nextSample, clock: .continuous) } catch { return }
        }
        guard !Task.isCancelled, target == request, let item = session.engine.player.currentItem else { return }
        nextSample = .now + (request.epoch == nil ? .milliseconds(145) : .milliseconds(300))
        if generator?.asset !== item.asset {
            clear()
            let asset = item.asset
            if request.epoch != nil {
                // Before stream detection settles, don't use a file generator
                // on a playlist. Some progressive files have no access event.
                let type = await AppleEngine.playbackType(item)
                if type != "FILE" {
                    guard type == nil, case .loaded(let tracks) = asset.status(of: .tracks), !tracks.isEmpty
                    else { return }
                }
            }
            guard !Task.isCancelled, (try? await asset.load(.hasProtectedContent)) == false,
                !Task.isCancelled, target == request
            else { return }
            let reader = AVAssetImageGenerator(asset: asset)
            reader.maximumSize = CGSize(width: 360, height: 220)
            reader.appliesPreferredTrackTransform = true
            reader.requestedTimeToleranceBefore = CMTime(seconds: 0.45, preferredTimescale: 600)
            reader.requestedTimeToleranceAfter = reader.requestedTimeToleranceBefore
            generator = reader
        }
        guard let generator else { return }
        generator.cancelAllCGImageGeneration()
        let point = CMTime(seconds: request.seconds, preferredTimescale: 600)
        for await case let .success(_, image, actual) in generator.images(for: [point]) {
            guard !Task.isCancelled, target == request, session.accepts(request.token),
                actual.isNumeric, abs(actual.seconds - request.seconds) <= 0.45
            else { return }
            frame = (request, actual.seconds, image)
        }
    }
}
