import KazumiCore
import SwiftUI

struct SourceLookupProgress: View {
    @Environment(AppModel.self) private var app
    let lookup: PlaybackLookup
    @State private var visible = false

    var body: some View {
        Color.black.opacity(visible ? 0.25 : 0)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .overlay {
                if visible {
                    VStack(spacing: 14) {
                        ProgressView("正在连接视频源")
                        Text(lookup.status).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(2).multilineTextAlignment(.center)
                        HStack(spacing: 16) {
                            Button("取消", role: .cancel) { app.cancelLookup() }
                                .accessibilityIdentifier("cancelLookup")
                            Button("手动选源") { app.chooseSourceInstead() }
                                .accessibilityIdentifier("chooseSourceInstead")
                        }
                        .buttonStyle(.glass)
                    }
                    .padding(26).frame(maxWidth: 340)
                    .glassEffect(.regular, in: .rect(cornerRadius: 30))
                    .padding()
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                }
            }
            .task(id: ObjectIdentifier(lookup)) {
                // A fast lookup goes straight to the player without flashing a dialog.
                visible = false
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                if !Task.isCancelled { visible = true }
            }
    }
}

/// Reuse only evidence from the current episode. Opening the picker must
/// never trigger another matching or media request.
struct PlaybackSources: View {
    let session: PlaybackSession
    let choose: (Playlist) -> Void

    var body: some View {
        Section("当前来源") {
            let size = resolution(session.engine.output.displayedSize)
            Label(label(session.track, size), systemImage: "play.rectangle")
            if let failure = session.failure {
                Text(failure.localizedDescription).font(.footnote).foregroundStyle(.secondary)
                Button("重试当前来源") {
                    choose(
                        Playlist(
                            request: session.request, tracks: session.queue.tracks, initial: session.index,
                            binding: session.queue.binding, roads: session.queue.roads))
                }
            }
        }
        #if os(iOS)
        if let candidate = recent {
            Section {
                Button {
                    guard let current = recent, current.queue.id == candidate.queue.id else {
                        session.notice = "试播结果已过期，请重新选择来源。"
                        return
                    }
                    var manual = current.queue
                    manual.lookup = nil
                    choose(manual)
                } label: {
                    let track = candidate.queue.tracks[candidate.queue.initial]
                    Label(label(track, resolution(candidate.preview.presentationSize)), systemImage: "rectangle.stack")
                }
                .accessibilityIdentifier("selectPreviewedSource")
            } header: {
                Text("本集最近试播")
            } footer: {
                Text("已静音解码出画面，声音需在播放时确认。")
            }
        }
        #endif
    }

    #if os(iOS)
    private var recent: SourceSelection.Candidate? {
        guard session.canAutoSelect, session.mayPrepareStandby, let candidate = session.standby.recent,
            candidate.queue.show.id == session.show.id
        else { return nil }
        let track = candidate.queue.tracks[candidate.queue.initial]
        guard track.number == session.track.number, let rule = track.rule, session.permitsRule(rule)
        else { return nil }
        return candidate
    }
    #endif

    private func label(_ track: PlayTrack, _ size: String?) -> String {
        track.provider + (size.map { " · " + $0 } ?? "")
    }

    private func resolution(_ size: CGSize?) -> String? {
        guard let size,
            (1...65536).contains(size.width), (1...65536).contains(size.height)
        else { return nil }
        return "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }
}

struct SourceSetupPlayback: View {
    let request: PlayRequest
    var inCatalog = false
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.ruleStore.automaticMatching, !app.ruleStore.enabled.isEmpty,
            app.sheet?.id == request.id.uuidString, request.show.id > 0, request.action == .play
        {
            if inCatalog {
                VStack(spacing: 8) {
                    Text("点按后会向参与匹配的站点发送片名《\(request.show.title)》。")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .lineLimit(2)
                    playButton.buttonStyle(.borderedProminent).controlSize(.large)
                }
                .padding(.horizontal).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(.bar)
            } else {
                playButton
            }
        }
    }

    private var playButton: some View {
        Button("自动匹配并播放" + request.episodeLabel(request.number), systemImage: "play.fill") {
            app.playAfterSetup(request)
        }
        .accessibilityIdentifier(inCatalog ? "catalogPlayAfterSetup" : "playAfterSourceSetup")
    }
}
