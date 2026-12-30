import AVKit
import Combine
import KazumiCore
import SwiftUI

/// PlayerLayer extends beneath system chrome. Only place overlays in the intersection
/// of its visible video and the controls' safe content area.
struct OverlayBounds {
    let video: CGRect
    let presentation: CGRect
    let captionArea: CGRect
    let comments: CGRect
    let captionBottom: CGFloat

    init(size: CGSize, safe: EdgeInsets, source: CGSize, fill: Bool, controls: Bool, captionHeight: CGFloat) {
        let visible = CGRect(origin: .zero, size: size)
        let player = CGRect(
            x: -safe.leading, y: -safe.top, width: size.width + safe.leading + safe.trailing,
            height: size.height + safe.top + safe.bottom)
        if source.width > 0, source.height > 0, !player.isEmpty {
            if fill {
                // Keep the cropped part of the picture in the script coordinate system.
                let scale = max(player.width / source.width, player.height / source.height)
                let width = source.width * scale
                let height = source.height * scale
                presentation = CGRect(
                    x: player.midX - width / 2, y: player.midY - height / 2, width: width, height: height)
            } else {
                presentation = AVMakeRect(aspectRatio: source, insideRect: player)
            }
        } else {
            presentation = player
        }
        let fitted = presentation.intersection(visible)
        let frame = fitted.isNull ? visible : fitted
        video = frame
        let top = max(frame.minY + 8, controls ? 70 : 8)
        let bottom = max(0, size.height - (controls ? 144 : 14))
        let inset = min(12, frame.width * 0.04)
        let available = min(frame.maxY - 8, bottom) - top
        captionArea =
            available >= min(frame.height * 0.6, max(48, captionHeight))
            ? CGRect(x: frame.minX + inset, y: top, width: frame.width - 2 * inset, height: available)
            : frame.insetBy(dx: inset, dy: min(8, frame.height * 0.04))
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
    private var script = ScriptCaptionPreferences()

    var body: some View {
        let external = session.overlays.externalSubtitle && session.overlays.subtitle != nil
        let scripted = external && session.overlays.subtitle?.format == .script
        let first = scripted ? session.overlays.subtitle?.cues.first : nil
        GeometryReader { proxy in
            let captions = external || session.engine.subtitleIndex != nil
            let reserved = scripted ? max(subtitleSize, script.secondSize) : subtitleSize
            let bounds = OverlayBounds(
                size: proxy.size, safe: proxy.safeAreaInsets, source: session.engine.videoSize,
                fill: session.fill, controls: session.controls && !session.locked,
                captionHeight: captions ? reserved * 2.5 + 8 : 0)
            if let track = session.overlays.bullets, showBullets, bounds.comments.height > 24 {
                BulletCanvas(track: track, session: session)
                    .frame(width: bounds.comments.width, height: bounds.comments.height)
                    .clipped()
                    .position(x: bounds.comments.midX, y: bounds.comments.midY)
            }
            let time = session.engine.position - session.overlays.subtitleOffset
            if scripted,
                let captions = session.overlays.subtitle?.scriptCaptions(at: time, secondaryStyle: script.secondaryStyle)
            {
                ScriptCaptionCanvas(
                    captions: captions, renderer: script.renderer(size: subtitleSize, background: subtitleOutline),
                    video: bounds.presentation, visible: bounds.video, safe: bounds.captionArea
                )
                .equatable()
                .frame(width: proxy.size.width, height: proxy.size.height)
            } else if external, !scripted, let text = session.overlays.subtitle?.text(at: time) {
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
        }
        .allowsHitTesting(false)
        .task(id: first, priority: .utility) {
            guard let first, session.engine.position - session.overlays.subtitleOffset < first.start else { return }
            await ScriptCaptionRenderer.prepare(first.text, size: subtitleSize)
        }
    }
}

private struct ScriptCaptionCanvas: View, Equatable {
    let captions: ScriptCaptions
    let renderer: ScriptCaptionRenderer
    let video: CGRect
    let visible: CGRect
    let safe: CGRect

    var body: some View {
        Canvas(rendersAsynchronously: true) { context, _ in
            context.withCGContext { cg in
                renderer.draw(captions, video: video, visible: visible, safe: safe, in: cg)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: captions.cues.map(\.text).joined(separator: "\n")))
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("externalCaption")
    }
}

struct ScrubReturnButton: View {
    let session: PlaybackSession

    var body: some View {
        if let time = session.scrubReturnTime {
            let position = MediaTime.string(time)
            Button {
                session.returnFromScrub()
            } label: {
                Label("回到 \(position)", systemImage: "arrow.uturn.backward")
                    .labelStyle(.titleAndIcon)
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(.black.opacity(0.72), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityLabel("回到拖动前的位置，\(position)")
            .accessibilityIdentifier("returnFromScrub")
        }
    }
}

/// Draw inside the existing slider's background. Only the native slider handles input.
struct BulletDistribution: View {
    let session: PlaybackSession
    @AppStorage("showBulletDistribution") private var enabled = false
    @AppStorage("showBullets") private var showBullets = true
    @AppStorage("hideFixed") private var hideFixed = false
    @AppStorage("blockedWords") private var blocked = ""
    @State private var external = false

    var body: some View {
        let engine = session.engine
        let tracks = session.overlays
        if enabled, showBullets, let id = tracks.bullets?.id, !session.renderer.active, !session.picture.active,
            engine.hasTimeline, engine.duration.isFinite, engine.duration > 0, tracks.bulletOffset.isFinite
        {
            let player = engine.player
            ZStack {
                if !external && !player.isExternalPlaybackActive {
                    let key = EpisodeText.DistributionKey(
                        trackID: id, duration: engine.duration, offset: tracks.bulletOffset,
                        blocked: blocked, hideFixed: hideFixed)
                    if let result = tracks.distribution, result.key == key {
                        if !result.counts.isEmpty { bars(result.counts) }
                    } else {
                        Color.clear.task(id: key, priority: .utility) { await tracks.prepareDistribution(key) }
                    }
                }
            }
            .onReceive(player.publisher(for: \.isExternalPlaybackActive).receive(on: DispatchQueue.main)) {
                if external != $0 { external = $0 }
            }
            .frame(height: 10)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func bars(_ counts: [Int]) -> some View {
        Canvas { context, size in
            guard let peak = counts.max(), peak > 0 else { return }
            let step = size.width / CGFloat(counts.count)
            let width = min(4, step * 0.7)
            var path = Path()
            for (index, count) in counts.enumerated() where count > 0 {
                let height = max(2, size.height * CGFloat(count) / CGFloat(peak))
                let x = (CGFloat(index) + 0.5) * step - width / 2
                let rect = CGRect(x: x, y: size.height - height, width: width, height: height)
                path.addRoundedRect(in: rect, cornerSize: CGSize(width: 1, height: 1))
            }
            context.fill(path, with: .color(.white.opacity(0.75)))
        }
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
    @State private var prepared: (key: String, items: [FlyingText]) = ("", [])

    var body: some View {
        GeometryReader { proxy in
            let rows = max(1, min(maxRows, Int(proxy.size.height * 0.8 / (size + 7))))
            let width = max(1, proxy.size.width.rounded())
            let key = "\(rows)-\(lifetime)-\(width)-\(size)-\(hideFixed)-\(blocked)-\(track.id)"
            let layout = prepared.key == key && !session.picture.active ? prepared.items : []
            let engine = session.engine
            let offset = session.overlays.bulletOffset
            let now = engine.position - offset
            // Wake ahead of two 0.25 s position updates. Fixed comments can expire before scrolling ones.
            let lead = 0.5 * max(1, Double(engine.speed))
            let animate = engine.playing && layout.visible(at: now + lead, lifetime: lifetime + lead)
                .contains { $0.bullet.time + $0.lifetime > now }
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !animate)) { _ in
                let raw = engine.player.currentTime().seconds
                let t = raw.isFinite && !engine.isSeeking && !engine.waitingForConnection ? raw - offset : now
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
                prepared = (key, result)
            }
        }.accessibilityHidden(true)
    }
}
