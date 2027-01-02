import ImageIO
import KazumiCore
import SwiftUI

struct EmbySeekPreview: View {
    let client: EmbyClient
    let account: EmbyAccount
    let item: EmbyItem
    let input: EmbyInput
    let time: Double
    let hint: String?
    @Environment(\.scenePhase) private var phase
    @State private var still: (EmbyItem.Preview, CGImage)?

    var body: some View {
        let token = input.playbackToken
        let target = phase == .active && !input.picture.active && !input.engine.output.externalPlayback
            ? item.preview(at: time) : nil
        VStack(spacing: 6) {
            if let target, let still, still.0 == target {
                Image(decorative: still.1, scale: 1).resizable().scaledToFit()
                    .frame(maxWidth: 170, maxHeight: 90).clipShape(.rect(cornerRadius: 10))
                Text("章节 · " + MediaTime.string(target.seconds)).font(.caption)
            }
            Text(MediaTime.string(time) + " / " + MediaTime.string(input.engine.duration))
                .font(.headline.monospacedDigit())
            if let hint { Text(hint).font(.caption) }
        }
        .padding(14).background(.black.opacity(0.77), in: .rect(cornerRadius: 19))
        .allowsHitTesting(false)
        .task(id: target) {
            still = nil
            guard let target else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                guard input.accepts(token) else { return }
                let bytes = try await client.chapterImage(account, preview: target)
                guard !Task.isCancelled, input.accepts(token),
                      let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 360,
                        kCGImageSourceCreateThumbnailWithTransform: true
                      ] as CFDictionary) else { return }
                still = (target, image)
            } catch { return } // Time remains available even without a chapter thumbnail.
        }
    }
}
