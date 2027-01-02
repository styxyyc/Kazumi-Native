import KazumiCore
import SwiftUI

struct EmbyPlayer: View {
    let client: EmbyClient
    let account: EmbyAccount
    let item: EmbyItem
    let choice: EmbyChoice
    let session: EmbySession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("skipSeconds") private var skip = 10
    @State private var motion: PlaybackSwipe?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let input = session.input {
                if input.active {
                    EmbyCanvas(input: input, skip: skip, motion: $motion)
                        .id(input.playbackToken)
                        .ignoresSafeArea()
                    if input.picture.active {
                        Button("返回播放器", systemImage: "pip.exit") { input.picture.toggle() }
                    } else if let time = input.seeking {
                        EmbySeekPreview(client: client, account: account, item: item, input: input,
                                        time: time, hint: motion?.hint)
                    } else if let banner = input.banner {
                        Text(banner).padding(12).background(.black.opacity(0.75), in: Capsule())
                            .allowsHitTesting(false)
                    } else if input.engine.buffering {
                        ProgressView().allowsHitTesting(false)
                    }
                } else {
                    recovery
                }
                if input.controls || !input.active {
                    chrome(input)
                }
            }
        }
        .foregroundStyle(.white).tint(.white).preferredColorScheme(.dark)
        .buttonStyle(.plain)
        #if os(macOS)
        .frame(minWidth: 580, idealWidth: session.input?.expanded == true ? 1160 : 820,
               minHeight: 340, idealHeight: session.input?.expanded == true ? 660 : 470)
        .presentationSizing(.fitted)
        #endif
        .onAppear { [dismiss, weak session] in
            session?.input?.onClose = { [weak session] in session?.finish(); dismiss() }
        }
        .onChange(of: phase) { _, next in
            guard let input = session.input, next != .active else { return }
            input.fastForward(false)
            if input.seeking != nil { input.cancelScrubbing() }
        }
        .task(id: session.recovery.requested) { await session.run(client, account: account, item: item, choice: choice) }
        .onDisappear { session.finish() }
    }

    private var recovery: some View {
        VStack(spacing: 14) {
            Text(session.status).multilineTextAlignment(.center)
            if session.recovery.offered {
                Button("切换到兼容流 · 从 \(MediaTime.string(session.recovery.seconds)) 继续") {
                    session.recovery.request()
                }.buttonStyle(.borderedProminent)
            }
        }.padding()
    }

    private func chrome(_ input: EmbyInput) -> some View {
        VStack {
            HStack {
                if input.active && input.locked {
                    Button("解锁", systemImage: "lock.open") { input.locked = false; input.armDismissal() }
                } else {
                    Button("关闭", systemImage: "chevron.down") { session.finish(); dismiss() }
                        .accessibilityIdentifier("closeEmby")
                    Text(item.Name).lineLimit(1).font(.headline)
                    Spacer()
                    if input.picture.possible && !input.picture.active {
                        Button("画中画", systemImage: "pip.enter") { input.picture.toggle() }.labelStyle(.iconOnly)
                    }
                    if input.active {
                        Button("画面缩放", systemImage: "aspectratio") { input.fill.toggle() }.labelStyle(.iconOnly)
                        Button("锁定", systemImage: "lock.open") { input.locked = true }.labelStyle(.iconOnly)
                    }
                }
            }
            .frame(minHeight: 44).padding(.horizontal).padding(.vertical, 4)
            .background(.black.opacity(0.55))
            if session.syncError { Text("部分播放进度未同步。").font(.caption) }
            if let error = input.picture.error {
                Button(error + " · 知道了") { input.picture.error = nil }
            }
            Spacer()
            if input.active && !input.locked && !input.picture.active {
                EmbyTransport(input: input, skip: skip, status: session.status)
            }
        }
    }
}

private struct EmbyTransport: View {
    @Bindable var input: EmbyInput
    let skip: Int
    let status: String
    private var engine: AppleEngine { input.engine }

    var body: some View {
        VStack(spacing: 4) {
            if let point = input.drag.returnPoint, input.seeking == nil {
                Button("返回 " + MediaTime.string(point)) { input.returnFromScrub() }
            }
            HStack {
                Text(MediaTime.string(input.seeking ?? engine.position))
                PlaybackTimeline(session: input).accessibilityIdentifier("embyTimeline")
                Text(MediaTime.string(engine.duration))
            }.font(.caption.monospacedDigit()).frame(minHeight: 38)
            HStack(spacing: 6) {
                Menu {
                    PlaybackSpeedChoices(speed: engine.speed) { speed in
                        input.fastForward(false)
                        engine.speed = speed
                        input.armDismissal()
                    }
                } label: { Text(engine.speed.formatted() + "×").frame(minWidth: 40, minHeight: 44) }
                .fixedSize().accessibilityLabel("播放速度")
                Spacer(minLength: 1)
                icon("后退 \(skip) 秒", "gobackward.\(skip)") { input.jump(-Double(skip)) }
                icon(engine.intendsPlayback ? "暂停" : "播放", engine.intendsPlayback ? "pause.fill" : "play.fill") {
                    input.toggle()
                }
                icon("前进 \(skip) 秒", "goforward.\(skip)") { input.jump(Double(skip)) }
                Spacer(minLength: 1)
                #if os(macOS)
                icon("静音", input.muted ? "speaker.slash" : "speaker.wave.2") { input.muted.toggle() }
                Slider(value: $input.volume, in: 0...1).frame(width: 80).accessibilityLabel("播放器音量")
                icon("调整播放器大小", "arrow.up.left.and.arrow.down.right") { input.expanded.toggle() }
                #endif
                tracks
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(.black.opacity(0.7), in: .rect(cornerRadius: 22))
        .frame(maxWidth: 800).padding(.horizontal, 12).padding(.bottom, 8)
    }

    private var tracks: some View {
        Menu {
            Text(status)
            if !engine.audio.isEmpty {
                Section("音轨") { options(engine.audio, selected: engine.audioIndex, subtitles: false) }
            }
            if !engine.subtitles.isEmpty {
                Section("字幕") {
                    if engine.canDisableSubtitles {
                        Button("关闭") { engine.externalCaptions = true; engine.select(nil, subtitles: true) }
                    }
                    options(engine.subtitles, selected: engine.subtitleIndex, subtitles: true)
                }
            }
        } label: { Image(systemName: "captions.bubble").frame(width: 44, height: 44) }
        .fixedSize().accessibilityLabel("音轨和字幕")
    }

    private func options(_ names: [String], selected: Int?, subtitles: Bool) -> some View {
        ForEach(names.indices, id: \.self) { index in
            Button(names[index], systemImage: selected == index ? "checkmark" : "circle") {
                if subtitles { engine.externalCaptions = false }
                engine.select(index, subtitles: subtitles)
            }
        }
    }

    private func icon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.title3).frame(width: 44, height: 44) }
            .accessibilityLabel(title)
    }
}
