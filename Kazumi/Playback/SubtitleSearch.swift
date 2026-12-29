import KazumiCore
import SwiftUI

/// Identifies the episode and imported track that the user opened, even if a
/// new import has the same number of lines and timestamps.
struct SubtitleSelection: Hashable {
    private let token: PlaybackToken
    private let trackID: UUID
    let anchor: Int

    @MainActor init(session: PlaybackSession, track: SubtitleTrack) {
        token = session.playbackToken
        trackID = track.id
        anchor = track.cueIndex(near: session.engine.position - session.overlays.subtitleOffset)
    }

    @MainActor static func canSeek(_ session: PlaybackSession) -> Bool {
        session.engine.hasTimeline && session.engine.duration > 0
            && !session.renderer.active && session.renderer.stage != .loading
    }

    @MainActor func track(in session: PlaybackSession) -> SubtitleTrack? {
        guard session.accepts(token), let track = session.overlays.subtitle, track.id == trackID else { return nil }
        return track
    }

    @MainActor func seek(_ index: Int, in session: PlaybackSession) -> Bool {
        guard Self.canSeek(session), let track = track(in: session), track.cues.indices.contains(index),
            let time = track.cues[index].playbackTime(
                offset: session.overlays.subtitleOffset, duration: session.engine.duration)
        else { return false }
        session.seek(to: time)
        return true
    }
}

struct SubtitleSearch: View {
    let session: PlaybackSession
    let selection: SubtitleSelection
    let close: () -> Void
    @State private var query = ""
    @State private var result: (term: String, indices: [Int])?
    @State private var returning = false

    var body: some View {
        Group {
            if let track = selection.track(in: session) {
                lines(track)
            } else {
                ContentUnavailableView(
                    "剧集或字幕已更换", systemImage: "captions.bubble",
                    description: Text("请返回字幕面板，重新查找台词。"))
            }
        }
        .navigationTitle("查找台词").inlineTitle()
    }

    private func lines(_ track: SubtitleTrack) -> some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return ScrollViewReader { proxy in
            List {
                if term.isEmpty {
                    ForEach(track.cues.indices, id: \.self) { index in
                        row(track.cues[index], index: index, lineLimit: 3)
                    }
                } else if let result, result.term == term {
                    ForEach(result.indices, id: \.self) { index in
                        row(track.cues[index], index: index)
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                if !term.isEmpty {
                    if result?.term != term {
                        ProgressView("正在查找")
                    } else if result?.indices.isEmpty == true {
                        ContentUnavailableView.search(text: term)
                    }
                }
            }
            .onAppear { proxy.scrollTo(selection.anchor, anchor: .center) }
            .onChange(of: term) { _, text in
                if text.isEmpty { proxy.scrollTo(selection.anchor, anchor: .center) }
            }
            .task(id: term) {
                guard !term.isEmpty else { result = nil; return }
                guard let matches = try? await track.matchingCueIndices(term), !Task.isCancelled else { return }
                result = (term, matches)
            }
        }
        #if os(iOS)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "输入台词")
        .textInputAutocapitalization(.never)
        .scrollDismissesKeyboard(.immediately)
        #else
        .searchable(text: $query, prompt: "输入台词")
        #endif
        .autocorrectionDisabled()
    }

    private func row(_ cue: SubtitleCue, index: Int, lineLimit: Int? = nil) -> some View {
        let time = cue.playbackTime(offset: session.overlays.subtitleOffset, duration: session.engine.duration)
        return Button {
            guard !returning, selection.seek(index, in: session) else { return }
            returning = true
            close()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(time.map(MediaTime.string) ?? "超出片长").monospacedDigit()
                    if index == selection.anchor { Text("当前附近").foregroundStyle(.tint) }
                }
                .font(.subheadline).foregroundStyle(.secondary)
                Text(cue.text).font(.body).lineLimit(lineLimit).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(returning || time == nil || !SubtitleSelection.canSeek(session))
        .accessibilityIdentifier("dialogueLine-\(index)")
    }
}
