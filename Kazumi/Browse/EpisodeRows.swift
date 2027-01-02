import KazumiCore
import SwiftUI
import Translation

struct EpisodeRows: View {
    @Environment(\.kazumiTint) private var theme
    let show: Show
    let episodes: [Episode]
    let preferred: Int
    let scroll: ScrollViewProxy
    var stills: [Int: URL] = [:]
    var wide = false
    var inlineDates = false
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @AppStorage("episodeGrid") private var grid = false
    @AppStorage("showEpisodeDescriptions") private var descriptions = true
    @State private var page = 0
    @State private var reversed = false
    @State private var schedule: EpisodeSchedule?
    @State private var target: Int?
    @State private var highlighted: Set<Int> = []
    @State private var positioned = false
    @State private var synopsis: Episode?
    @State private var translating = false
    private var pageSize: Int { grid ? 72 : 24 }
    private var entry: LibraryEntry? { app.library.entries[show.id] }
    private var ranges: Int { max(1, (episodes.count + pageSize - 1) / pageSize) }
    private var visible: [Episode] { section(page) }
    private func section(_ index: Int) -> [Episode] {
        let start = min(index * pageSize, episodes.count)
        let end = min(episodes.count, start + pageSize)
        if reversed { return Array(episodes[(episodes.count - end)..<(episodes.count - start)].reversed()) }
        return Array(episodes[start..<end])
    }
    private func range(_ index: Int) -> String {
        let list = section(index)
        guard let first = list.first, let last = list.last else { return "集数" }
        return first.id == last.id ? first.label : first.ordinal + " – " + last.ordinal
    }
    static func pageIndex(for number: Int, in episodes: [Episode], reversed: Bool, size: Int) -> Int? {
        guard let index = episodes.firstIndex(where: { $0.number == number }) else { return nil }
        return (reversed ? episodes.count - 1 - index : index) / size
    }

    private func revealPreferred() {
        if let index = Self.pageIndex(for: preferred, in: episodes, reversed: reversed, size: pageSize) {
            page = index
        } else if page >= ranges {
            page = 0
        }
    }

    private func updateSchedule() {
        schedule = show.isPersonal ? nil : EpisodeSchedule(episodes)
    }

    static func scheduleLabel(_ group: EpisodeSchedule.Group, in episodes: [Episode]) -> String {
        let first = group.numbers.prefix(2).compactMap { number in episodes.first { $0.number == number } }
        if group.numbers.count == 1 { return first.first?.labelWithSeason ?? "" }
        let names = first.map(\.ordinal).joined(separator: "、")
        return "第 \(names) 集" + (group.numbers.count > 2 ? "等，共 \(group.numbers.count) 集" : "")
    }

    private func locate(_ number: Int, group: [Int]? = nil) {
        guard let index = Self.pageIndex(for: number, in: episodes, reversed: reversed, size: pageSize) else { return }
        page = index
        highlighted = Set(group ?? [number])
        target = number
    }

    private func scheduleButton(_ group: EpisodeSchedule.Group, next: Bool) -> some View {
        let title = group.isToday ? "今日排期" : (next ? "下次排期" : "最近排期") + " · " + group.date
        let label = title + " · " + Self.scheduleLabel(group, in: episodes)
        return Button {
            if let number = reversed ? group.numbers.last : group.numbers.first {
                locate(number, group: group.numbers)
            }
        } label: {
            Label(label, systemImage: "scope")
                .multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("定位到分集，不开始播放")
        .accessibilityIdentifier(next ? "episodeNextSchedule" : "episodeLatestSchedule")
    }

    private var hasOtherDates: Bool { schedule?.latest?.isToday == false || schedule?.next != nil }

    private var otherDates: some View {
        Menu {
            if let latest = schedule?.latest, !latest.isToday { scheduleButton(latest, next: false) }
            if let next = schedule?.next { scheduleButton(next, next: true) }
        } label: {
            let title = schedule?.next.map { "下次 " + $0.date.suffix(5).replacingOccurrences(of: "-", with: "/") }
            Label(title ?? "排期", systemImage: "calendar").font(.footnote).frame(minHeight: 44)
        }
        #if os(macOS)
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        #endif
        .accessibilityLabel("查看放送排期")
        .accessibilityIdentifier("episodeScheduleMenu")
    }

    @ViewBuilder private var today: some View {
        if let latest = schedule?.latest, latest.isToday {
            scheduleButton(latest, next: false).font(.footnote.weight(.medium)).foregroundStyle(theme)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let source = SavedEpisodeSource(showID: show.id, app: app) {
                SavedSourceListing(source: source, episodes: episodes, current: preferred, locate: { locate($0) }) {
                    today
                }
                // Public episodes are in season order. Only automatic checks depend on their catalog numbers.
                .id(source.binding.requiresExplicitNumbers == true ? episodes.map(\.ordinal) : [])
            } else {
                today
            }
            if episodes.count > 1 {
                let selectors =
                    typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 11))
                    : AnyLayout(HStackLayout(spacing: 10))
                selectors {
                    if ranges > 1 {
                        Menu {
                            Picker("集数", selection: $page) {
                                ForEach(0..<ranges, id: \.self) { index in Text(range(index)).tag(index) }
                            }
                        } label: {
                            Label(range(page), systemImage: "rectangle.stack")
                                .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                                .frame(minHeight: 44)
                        }
                        #if os(macOS)
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        #endif
                        .accessibilityIdentifier("episodeRanges")
                    }
                    if hasOtherDates { otherDates }
                    if (ranges == 1 || wide) && !grid && episodes.contains(where: { $0.synopsis.nonEmpty != nil }) {
                        Button(descriptions ? "隐藏简介" : "显示简介") { descriptions.toggle() }
                            .font(.footnote).frame(minHeight: 44)
                    }
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    HStack(spacing: 10) {
                        if episodes.count > 4 {
                            Button(reversed ? "正序" : "倒序", systemImage: reversed ? "arrow.up" : "arrow.down") {
                                reversed.toggle()
                                page = 0
                            }.font(.footnote.weight(.medium)).frame(minHeight: 44)
                                .accessibilityIdentifier("episodeSort")
                        }
                        Button {
                            grid.toggle()
                        } label: {
                            Image(systemName: grid ? "list.bullet" : "square.grid.3x3")
                                .font(.body.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.accessibility2)
                                .frame(
                                    width: typeSize.isAccessibilitySize ? 62 : 44,
                                    height: typeSize.isAccessibilitySize ? 62 : 44
                                )
                                .background(Color.tileBackground, in: .circle)
                        }
                        #if os(macOS)
                        .buttonStyle(.plain).help(grid ? "列表选集" : "网格选集")
                        #endif
                        .accessibilityLabel(grid ? "列表选集" : "网格选集")
                        .accessibilityIdentifier("episodeLayout")
                    }
                }
                #if os(macOS)
                .buttonStyle(.plain).foregroundStyle(theme)
                #endif
            } else if hasOtherDates && !inlineDates {
                otherDates
            }
            if grid && episodes.count > 1 {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 108 : 52), spacing: 9)],
                    spacing: 10
                ) {
                    ForEach(visible) { episode in
                        let mark = entry?.progress[episode.number]
                        play(episode) {
                            ordinal(episode, mark: mark)
                                .overlay(alignment: .bottom) {
                                    if let mark, !mark.completed && mark.fraction > 0 {
                                        ProgressView(value: mark.fraction).padding(.horizontal, 7).padding(
                                            .bottom, 5)
                                    }
                                }
                        }.contextMenu { actions(episode, mark: mark) }
                    }
                }
            } else if wide && visible.count > 1 {
                Grid(horizontalSpacing: 32, verticalSpacing: 0) {
                    let items = visible
                    ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { index in
                        GridRow {
                            listRow(items[index])
                            if items.indices.contains(index + 1) {
                                listRow(items[index + 1])
                            } else {
                                Color.clear.gridCellUnsizedAxes(.vertical)
                            }
                        }
                        if index + 2 < items.count {
                            GridRow {
                                Divider(); Divider()
                            }
                        }
                    }
                }
            } else {
                let section = visible
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(section) { episode in
                        listRow(episode)
                        if episode.id != section.last?.id { Divider() }
                    }
                }
            }
        }
        .onAppear {
            updateSchedule()
            if !positioned { revealPreferred(); positioned = true }
        }
        .onChange(of: episodes) { _, _ in updateSchedule() }
        .onChange(of: phase) { _, value in if value == .active { updateSchedule() } }
        .onChange(of: target) { _, number in
            guard let number else { return }
            scroll.scrollTo("episode-\(number)", anchor: .center)
            target = nil
        }
        .onChange(of: grid) { _, _ in revealPreferred() }
        .onChange(of: preferred) { _, number in
            if !visible.contains(where: { $0.number == number }) { revealPreferred() }
        }
        .onChange(of: episodes.count) { previous, count in
            if previous == 0 || page >= ranges || (previous < preferred && preferred <= count) {
                revealPreferred()
            }
        }
        .sheet(item: $synopsis) { episode in
            NavigationStack {
                ScrollView {
                    Text(episode.synopsis).lineSpacing(5).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .navigationTitle(episode.captionWithSeason).inlineTitle().toolbar {
                    CloseButton()
                    ToolbarItem(placement: .appAction) {
                        Button("翻译简介", systemImage: "translate") { translating = true }
                            .translationPresentation(isPresented: $translating, text: episode.synopsis)
                    }
                }
            }.presentationDetents([.medium, .large])
        }
    }

    private func listRow(_ episode: Episode) -> some View {
        let mark = entry?.progress[episode.number]
        return HStack(spacing: 5) {
            play(episode) { row(episode, mark: mark) }
                #if os(macOS)
            .contextMenu { actions(episode, mark: mark) }
                #endif
            if inlineDates && hasOtherDates { otherDates }
            Menu {
                actions(episode, mark: mark)
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(.secondary)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    #if !os(macOS)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    #endif
            }
            #if os(macOS)
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            #endif
            .accessibilityLabel(episode.labelWithSeason + "操作")
            .accessibilityIdentifier("episodeActions-\(episode.number)")
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func play(_ episode: Episode, @ViewBuilder content: () -> some View) -> some View {
        let located = highlighted.contains(episode.number)
        let status: String? = entry?.progress[episode.number]?.completed == true
            ? "已看" : episode.number == preferred ? "当前集" : nil
        return Button {
            app.play(show, episode: episode.number, episodes: episodes)
        } label: {
            content()
        }
        .buttonStyle(.plain)
        .id("episode-\(episode.number)")
        .overlay(alignment: .leading) {
            if located {
                Capsule().fill(theme).frame(width: 3, height: 22).offset(x: -6)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityLabel(episode.captionWithSeason)
        .accessibilityValue([status, located ? "已定位" : nil].compactMap { $0 }.joined(separator: "，"))
        .accessibilityIdentifier("episode-\(episode.number)")
    }

    private func ordinal(_ episode: Episode, mark: PlaybackMark?) -> some View {
        let selected = episode.number == preferred
        return ZStack {
            RoundedRectangle(cornerRadius: 13).fill(selected ? theme : Color.tileBackground)
            Text(episode.ordinal).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
                .foregroundStyle(selected ? Color.pageBackground : .primary)
                .padding(.horizontal, 3)
        }
        .frame(height: typeSize.isAccessibilitySize ? 76 : 49)
        .overlay(alignment: .topTrailing) {
            if mark?.completed == true {
                Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                    .foregroundStyle(.white, theme).font(.footnote).offset(x: 2, y: -3)
            }
        }
    }

    private func row(_ episode: Episode, mark: PlaybackMark?) -> some View {
        let file = entry?.files[episode.number]
        let still = stills[episode.number]
        let info = [
            typeSize.isAccessibilitySize ? nil : episode.seasonPosition,
            episode.date.nonEmpty, episode.duration.flatMap { $0 > 0 ? "\($0/60) 分钟" : nil },
            mark?.completed == true ? "已看" : nil,
        ].compactMap { $0 }.joined(separator: "  ·  ")
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 13))
        return layout {
            if typeSize.isAccessibilitySize {
                Text(episode.labelWithSeason)
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(episode.number == preferred ? theme : .secondary)
            } else {
                if file != nil || still != nil {
                    EpisodeStill(file: file, remote: still)
                        .frame(width: 110, height: 62)
                        .overlay(alignment: .bottomLeading) {
                            Text(episode.ordinal).font(.caption.bold().monospacedDigit()).lineLimit(1)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .foregroundStyle(.white).background(.black.opacity(0.68), in: .capsule).padding(5)
                        }
                        .clipShape(.rect(cornerRadius: 11))
                } else {
                    ordinal(episode, mark: mark).frame(width: 51)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(episode.title.nonEmpty ?? episode.label).font(.subheadline.weight(.semibold)).lineLimit(2)
                if descriptions, let synopsis = episode.synopsis.nonEmpty {
                    Text(synopsis).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 6) {
                    if let file {
                        Image(systemName: file.downloaded ? "arrow.down.circle.fill" : "film").foregroundStyle(
                            .tint)
                    }
                    if !info.isEmpty {
                        Text(info).lineLimit(typeSize.isAccessibilitySize ? 3 : 1).minimumScaleFactor(0.75)
                    }
                }.font(.caption).foregroundStyle(.secondary)
                if let mark, mark.fraction > 0 && !mark.completed {
                    ProgressView(value: mark.fraction).frame(maxWidth: 146)
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if let job = app.downloads.job(showID: show.id, number: episode.number) {
                if job.state == .failed {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                } else {
                    ProgressView(value: job.fraction).progressViewStyle(.circular).controlSize(.small)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 11).contentShape(Rectangle())
    }

    @ViewBuilder private func actions(_ episode: Episode, mark: PlaybackMark?) -> some View {
        if episode.synopsis.nonEmpty != nil {
            Button("查看分集简介", systemImage: "text.alignleft") { synopsis = episode }
            Button(descriptions ? "隐藏分集简介" : "显示分集简介", systemImage: descriptions ? "eye.slash" : "eye") {
                descriptions.toggle()
            }
        }
        Button("选择视频源", systemImage: "rectangle.stack") {
            app.sheet = .sources(.init(show, number: episode.number, episodes: episodes))
        }
        if entry?.files[episode.number] == nil {
            if let job = app.downloads.job(showID: show.id, number: episode.number), job.state != .failed {
                Button("取消下载", systemImage: "xmark.circle", role: .destructive) { app.downloads.cancel(job.id) }
                    .disabled(job.state == .verifying)
            } else {
                Button("下载本集", systemImage: "arrow.down.circle") {
                    app.play(show, episode: episode.number, episodes: episodes, action: .download)
                }
            }
        }
        Button(mark?.completed == true ? "标为未看" : "标为看过", systemImage: "checkmark.circle") {
            app.edit(show, episode: episode) { entry in
                if mark?.completed == true {
                    entry.progress[episode.number] = nil
                } else {
                    entry.record(.init(episode: episode.number, completed: true))
                }
            }
        }
        if mark != nil && mark?.completed == false {
            Button("从头播放", systemImage: "arrow.counterclockwise") {
                app.play(show, episode: episode.number, episodes: episodes, restart: true)
            }
        }
    }
}

struct EpisodeStill: View {
    let file: SavedFile?
    var remote: URL?
    @State private var frame: CGImage?
    @State private var triedLocal = false
    var body: some View {
        GeometryReader { proxy in
            Group {
                if let frame {
                    Image(decorative: frame, scale: 1).resizable().scaledToFill()
                } else {
                    Artwork(url: file == nil || triedLocal ? remote : nil, pixels: 450, symbol: "film")
                }
            }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }
        .task(id: file) {
            frame = nil
            triedLocal = false
            if let file, let value = await MovieFrames.shared.frame(for: file), !Task.isCancelled { frame = value }
            if !Task.isCancelled { triedLocal = true }
        }
        .accessibilityHidden(true)
    }
}
