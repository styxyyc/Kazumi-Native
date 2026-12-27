import AVKit
import KazumiCore
import SwiftUI

/// PlayerLayer extends beneath system chrome. Only place overlays in the intersection
/// of its visible video and the controls' safe content area.
struct OverlayBounds {
    let video: CGRect
    let comments: CGRect
    let captionBottom: CGFloat

    init(size: CGSize, safe: EdgeInsets, source: CGSize, fill: Bool, controls: Bool, captionHeight: CGFloat) {
        let visible = CGRect(origin: .zero, size: size)
        let player = CGRect(
            x: -safe.leading, y: -safe.top, width: size.width + safe.leading + safe.trailing,
            height: size.height + safe.top + safe.bottom)
        let natural =
            source.width > 0 && source.height > 0 && !fill
            ? AVMakeRect(aspectRatio: source, insideRect: player) : player
        let fitted = natural.intersection(visible)
        let frame = fitted.isNull ? visible : fitted
        video = frame
        let top = max(frame.minY + 8, controls ? 70 : 8)
        let bottom = max(0, size.height - (controls ? 144 : 14))
        // Use a small part of the lower letterbox on a portrait phone, if present.
        let line =
            frame.maxY + captionHeight + 8 <= bottom ? frame.maxY + captionHeight + 8 : min(frame.maxY - 10, bottom)
        captionBottom = max(0, size.height - max(0, line))
        let limit = min(frame.maxY - 8, bottom, line - captionHeight - 6)
        comments = CGRect(x: frame.minX, y: top, width: frame.width, height: max(0, limit - top))
    }
}

struct PlayerOverlay: View {
    let session: PlaybackSession
    @AppStorage("showBullets") private var showBullets = true
    @AppStorage("subtitleSize") private var subtitleSize = 19.0
    @AppStorage("subtitleOutline") private var subtitleOutline = true

    var body: some View {
        GeometryReader { proxy in
            let external = session.overlays.externalSubtitle && session.overlays.subtitle != nil
            let captions = external || session.engine.subtitleIndex != nil
            let bounds = OverlayBounds(
                size: proxy.size, safe: proxy.safeAreaInsets, source: session.engine.videoSize,
                fill: session.fill, controls: session.controls && !session.locked,
                captionHeight: captions ? subtitleSize * 2.5 + 8 : 0)
            if let track = session.overlays.bullets, showBullets, bounds.comments.height > 24 {
                BulletCanvas(track: track, session: session)
                    .frame(width: bounds.comments.width, height: bounds.comments.height)
                    .clipped()
                    .position(x: bounds.comments.midX, y: bounds.comments.midY)
            }
            if external, let subtitles = session.overlays.subtitle,
                let text = subtitles.text(at: session.engine.position - session.overlays.subtitleOffset)
            {
                Text(text)
                    .accessibilityIdentifier("externalCaption")
                    .multilineTextAlignment(.center)
                    .font(.system(size: subtitleSize, weight: .semibold))
                    .lineLimit(5).minimumScaleFactor(0.68)
                    .foregroundStyle(.white).shadow(color: .black, radius: 2)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.black.opacity(subtitleOutline ? 0.6 : 0), in: .rect(cornerRadius: 6))
                    .padding(.horizontal, 16)
                    .padding(.bottom, bounds.captionBottom)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
            }
        }.allowsHitTesting(false)
    }
}

private struct BulletCanvas: View {
    let track: BulletTrack
    let session: PlaybackSession
    @AppStorage("bulletSize") private var size = 18.0
    @AppStorage("bulletAlpha") private var opacity = 0.85
    @AppStorage("bulletLife") private var lifetime = 7.0
    @AppStorage("bulletRows") private var maxRows = 7
    @AppStorage("hideFixed") private var hideFixed = false
    @AppStorage("blockedWords") private var blocked = ""
    @State private var layout: [FlyingText] = []

    var body: some View {
        GeometryReader { proxy in
            let rows = max(1, min(maxRows, Int(proxy.size.height * 0.8 / (size + 7))))
            let width = max(1, proxy.size.width.rounded())
            let key = "\(rows)-\(lifetime)-\(width)-\(size)-\(hideFixed)-\(blocked)-\(track.id)"
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !session.engine.playing)) { _ in
                let raw = session.engine.player.currentTime().seconds
                let t = (raw.isFinite ? raw : session.engine.position) - session.overlays.bulletOffset
                Canvas { context, bounds in
                    context.opacity = opacity
                    for row in layout.visible(at: t, lifetime: lifetime) {
                        let bullet = row.bullet
                        let fraction = (t - bullet.time) / row.lifetime
                        guard (0...1).contains(fraction) else { continue }
                        let color = Color(
                            red: Double(bullet.rgb >> 16) / 255, green: Double((bullet.rgb >> 8) & 255) / 255,
                            blue: Double(bullet.rgb & 255) / 255)
                        let text = Text(bullet.text).font(.system(size: size, weight: .bold))
                        let resolved = context.resolve(text.foregroundStyle(color))
                        let width = resolved.measure(in: CGSize(width: 10000, height: 70)).width
                        let x =
                            bullet.mode == .scroll
                            ? bounds.width - fraction * (bounds.width + width) : (bounds.width - width) / 2
                        let y =
                            bullet.mode == .bottom
                            ? bounds.height - Double(rows - row.row) * (size + 7) : Double(row.row) * (size + 7)
                        context.draw(
                            text.foregroundStyle(.black), at: CGPoint(x: x + 1, y: y + 1.2), anchor: .topLeading)
                        context.draw(resolved, at: CGPoint(x: x, y: y), anchor: .topLeading)
                    }
                }
            }
            .task(id: key) {
                let life = lifetime, filter = blocked, fixed = hideFixed, track = track, fontSize = size
                let job = Task.detached(priority: .userInitiated) {
                    track.layout(
                        rows: rows, lifetime: life, filtering: filter, hideFixed: fixed, width: width,
                        fontSize: fontSize)
                }
                let result = await withTaskCancellationHandler {
                    await job.value
                } onCancel: {
                    job.cancel()
                }
                guard !Task.isCancelled else { return }
                layout = result
            }
        }.accessibilityHidden(true)
    }
}
