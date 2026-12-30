import AVFoundation
import KazumiCore
import SwiftUI

struct SeekPreview: View {
    let session: PlaybackSession
    var hint: String? = nil

    private struct Target: Equatable {
        let token: PlaybackToken
        let item: ObjectIdentifier
        let epoch: NetworkEpoch?
        let seconds: Double
    }

    @State private var generator: AVAssetImageGenerator?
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
            .onDisappear { clear() }
    }

    private var target: Target? {
        let engine = session.engine
        // The relay and custom range loader report transport failures to the
        // playing item. An optional thumbnail must never retire that grant.
        guard let time = session.seeking, time.isFinite, engine.ready, !engine.usesControlledTransport,
            let item = engine.player.currentItem, item.status == .readyToPlay,
            item.duration.isNumeric, item.duration.seconds > 0, let asset = item.asset as? AVURLAsset,
            asset.url.pathExtension.lowercased() != "movpkg"
        else { return nil }
        guard !engine.hasNetworkStream else { return nil }
        let network = CatalogRouting.shared.snapshot
        guard PlaybackNetwork.allowsSystemPlayer(asset.url, route: network.route) else { return nil }
        if !asset.url.isFileURL, let rule = session.track.rule, !session.permitsRule(rule) { return nil }
        return Target(
            token: session.playbackToken, item: ObjectIdentifier(item),
            epoch: asset.url.isFileURL ? nil : network.transportEpoch,
            seconds: max(0, min((time * 2).rounded() / 2, item.duration.seconds - 0.08)))
    }

    private func clear() {
        generator?.cancelAllCGImageGeneration()
        generator = nil
        frame = nil
    }

    private func isLive(_ item: AVPlayerItem) async -> Bool {
        let log: AVPlayerItemAccessLog?
        #if compiler(>=6.4)
        if #available(iOS 27, macOS 27, *) {
            log = await item.accessLog
        } else {
            log = item.accessLog()
        }
        #else
        log = item.accessLog()
        #endif
        return log?.events.last?.playbackType == "LIVE"
    }

    private func preview(_ request: Target?) async {
        guard !Task.isCancelled else { return }
        guard let request else { clear(); return }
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
            if request.epoch != nil, await isLive(item) { return }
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
