import KazumiCore
import SwiftUI

/// Keep the positions in the original playlist. Filtering never renumbers a
/// selection, and a search result must not imply a gap in the source.
struct EpisodeSection: Identifiable {
    var positions: [Int]
    var gap: EpisodeGap?
    var id: Int { positions.first ?? -1 }

    static func make(
        _ tracks: [PlayTrack], files: [Int: SavedFile], episodes: [Episode] = [], query: String
    ) -> [Self] {
        let keyword = query.folding(options: .widthInsensitive, locale: nil).trimmingCharacters(
            in: .whitespacesAndNewlines)
        if !keyword.isEmpty {
            let ordinal = keyword.lowercased().wholeMatch(
                of: /(?:第\s*|ep?\s*)?([0-9]+(?:\.[0-9]+)?)\s*(?:集|话|話|回)?/
            ).map { String($0.1) }
            let number = ordinal.flatMap { Int($0) }
            // Prefer the number shown in the list. Keep the original positions for selection.
            if let ordinal, !episodes.isEmpty {
                let matches = Set(episodes.lazy.filter {
                    $0.ordinal == ordinal || (number != nil && Int($0.ordinal) == number)
                }.map(\.number))
                let positions = tracks.indices.filter { matches.contains(tracks[$0].number) }
                if !positions.isEmpty { return [Self(positions: positions)] }
            }
            let results = tracks.indices.filter { index in
                let track = tracks[index]
                if let number { return track.number == number }
                return track.name.localizedStandardContains(keyword)
                    || files[track.number]?.displayName.localizedStandardContains(keyword) == true
            }
            return results.isEmpty ? [] : [Self(positions: results)]
        }
        var sections: [Self] = []
        var start = tracks.startIndex
        for index in tracks.indices.dropFirst() {
            if let gap = EpisodeGap(after: tracks[index - 1].number, before: tracks[index].number) {
                sections.append(Self(positions: Array(start..<index), gap: gap))
                start = index
            }
        }
        if start < tracks.endIndex { sections.append(Self(positions: Array(start..<tracks.endIndex))) }
        return sections
    }
}

struct EpisodeSwitcher: View {
    let session: PlaybackSession
    let close: () -> Void
    @Environment(AppModel.self) private var app
    @State private var query = ""

    var body: some View {
        let tracks = session.queue.tracks
        let entry = app.library.entries[session.show.id]
        let sections = EpisodeSection.make(
            tracks, files: entry?.files ?? [:], episodes: session.queue.request.episodes, query: query)
        ScrollViewReader { proxy in
            Group {
                if tracks.count > 7 {
                    episodes(sections, entry: entry)
                        .searchable(text: $query, prompt: "输入集号、标题或文件名")
                } else {
                    episodes(sections, entry: entry)
                }
            }
            .onAppear {
                if session.index > 1 { proxy.scrollTo(session.index, anchor: .center) }
            }
            .onChange(of: query) { _, text in
                if text.isEmpty { proxy.scrollTo(session.index, anchor: .center) }
            }
        }
        .navigationTitle("选集")
        .navigationSubtitle(Text(session.show.title))
        .inlineTitle()
        .presentationBackground(.thickMaterial)
    }

    private func episodes(_ sections: [EpisodeSection], entry: LibraryEntry?) -> some View {
        let tracks = session.queue.tracks
        return List {
            ForEach(sections) { section in
                Section {
                    ForEach(section.positions, id: \.self) { index in
                        let track = tracks[index]
                        let current = index == session.index
                        let mark =
                            current && session.engine.ready
                            ? PlaybackMark(
                                episode: track.number, elapsed: session.engine.position,
                                duration: session.engine.duration, completed: session.finished)
                            : entry?.progress[track.number]
                        EpisodeChoice(
                            track: track, label: session.queue.request.episodeCaption(track),
                            current: current, file: entry?.files[track.number], mark: mark
                        ) { restart in
                            guard session.queue.tracks.indices.contains(index), session.queue.tracks[index] == track
                            else { return }
                            if !current || restart || session.finished {
                                session.select(index, fromBeginning: restart)
                            }
                            close()
                        }
                        .id(index)
                    }
                } footer: {
                    if let gap = section.gap {
                        let label = session.queue.request.episodeRangeLabel(
                            from: gap.range.lowerBound, to: gap.range.upperBound)
                        Text("列表中没有\(label)，连播会在这里停下。")
                            .accessibilityIdentifier("episodeGap-\(gap.range.lowerBound)")
                    }
                }
            }
        }
        .contentMargins(.top, 12, for: .scrollContent)
        .overlay {
            if sections.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
    }
}

private struct EpisodeChoice: View {
    let track: PlayTrack
    let label: String
    let current: Bool
    let file: SavedFile?
    let mark: PlaybackMark?
    let choose: (Bool) -> Void
    @Environment(\.kazumiTint) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var status: String {
        var values: [String] = []
        if current { values.append("当前集") }
        if let mark, mark.completed {
            values.append("已看完")
        } else if let mark, current || mark.elapsed > 0.5 {
            let position = MediaTime.string(mark.elapsed)
            let time = mark.duration > 0 ? position + " / " + MediaTime.string(mark.duration) : position
            values.append(current ? time : "看到 " + time)
        } else if !current {
            values.append("未观看")
        }
        return values.joined(separator: "  ·  ")
    }

    var body: some View {
        Button {
            choose(false)
        } label: {
            HStack(spacing: 12) {
                if let file, !typeSize.isAccessibilitySize {
                    EpisodeStill(file: file)
                        .frame(width: 88, height: 50)
                        .overlay(alignment: .bottomLeading) {
                            if let mark, mark.fraction > 0, !mark.completed {
                                GeometryReader { size in
                                    theme.frame(width: max(0, size.size.width * mark.fraction))
                                }
                                .frame(height: 4).background(.black.opacity(0.55))
                            }
                        }
                        .clipShape(.rect(cornerRadius: 10))
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(label).font(.subheadline.weight(.semibold))
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .truncationMode(.middle)
                    Text(status).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if current {
                    Image(systemName: "waveform").foregroundStyle(theme).font(.body.bold())
                } else if mark?.completed == true {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14))
        .listRowBackground(
            Color.rowBackground.opacity(reduceTransparency ? 1 : 0.9)
                .overlay(current ? theme.opacity(0.12) : Color.clear)
        )
        .accessibilityLabel(label)
        .accessibilityValue(status)
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityIdentifier("switchEpisode-\(track.number)")
        .contextMenu {
            Button("从头播放", systemImage: "backward.end") { choose(true) }
                .accessibilityIdentifier("restartEpisode-\(track.number)")
        }
    }
}
