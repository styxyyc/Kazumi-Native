import AVFoundation
import KazumiCore
import SwiftUI

struct SeekPreview: View {
    let session: PlaybackSession
    var hint: String? = nil
    @State private var frame: CGImage?

    var body: some View {
        let time = session.seeking ?? session.engine.position
        let difference = Int(time - session.engine.position)
        let change =
            difference == 0 ? nil : (difference > 0 ? "+" : "−") + MediaTime.string(Double(abs(difference)))
        VStack(spacing: 8) {
            if let frame {
                Image(decorative: frame, scale: 1).resizable().scaledToFit()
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
            .task(id: session.track.url) { await previews() }
    }

    private func previews() async {
        guard let url = session.resolvedURL, url.isFileURL, url.pathExtension.lowercased() != "movpkg" else {
            return
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.maximumSize = CGSize(width: 360, height: 220)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.45, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.45, preferredTimescale: 600)
        defer { generator.cancelAllCGImageGeneration() }
        var sampled = -10.0
        while !Task.isCancelled, let time = session.seeking {
            if abs(sampled - time) >= 0.5 {
                sampled = time
                let point = CMTime(
                    seconds: max(0, min(time, session.engine.duration - 0.08)), preferredTimescale: 600)
                guard let next = try? await generator.image(at: point).image, !Task.isCancelled else { break }
                frame = next
            }
            do { try await Task.sleep(for: .milliseconds(145)) } catch { break }
        }
    }
}
