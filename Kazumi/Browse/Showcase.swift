import KazumiCore
import SwiftUI

struct Showcase: View {
    let shows: [Show]
    let wide: Bool
    #if os(macOS)
    @Environment(\.macContentSize) private var pane
    @State private var hovering = false
    #endif
    @State private var selected: Int?
    @State private var visible = false
    @State private var scrolling = false
    @AppStorage("pauseShowcase") private var paused = false
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize

    private var nextPage: Int? {
        #if os(macOS)
        guard !hovering else { return nil }
        #endif
        guard shows.count > 1, visible, !scrolling, !paused, !reduceMotion, !voiceOver,
            phase == .active, app.tab == .home, app.sheet == nil, app.playback == nil,
            app.notice == nil, !app.resolving
        else { return nil }
        let index = shows.firstIndex { $0.id == selected } ?? 0
        return shows[(index + 1) % shows.count].id
    }

    #if os(macOS)
    private func turn(_ delta: Int) {
        guard !shows.isEmpty else { return }
        let from = shows.firstIndex { $0.id == selected } ?? 0
        let to = (from + delta + shows.count) % shows.count
        withAnimation(reduceMotion || abs(from - to) > 1 ? nil : .easeInOut(duration: 0.32)) {
            selected = shows[to].id
        }
    }
    #endif

    var body: some View {
        let height: CGFloat =
            typeSize >= .accessibility3 ? 555 : typeSize.isAccessibilitySize ? 495 : (wide ? 372 : 365)
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(shows) { show in
                    ShowcasePage(show: show, wide: wide)
                        .containerRelativeFrame(.horizontal)
                        .id(show.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $selected)
        .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
        .onScrollVisibilityChange(threshold: 0.55) { visible = $0 }
        #if os(macOS)
        .frame(
            height: typeSize.isAccessibilitySize
                ? height : min(425, max(260, min(pane.width * 0.40, pane.height * 0.52))))
        #else
        .frame(height: height)
        #endif
        .clipShape(.rect(cornerRadius: wide ? 27 : 24, style: .continuous))
        #if os(macOS)
        .overlay(alignment: .topTrailing) {
            if shows.count > 1 && (hovering || voiceOver) {
                HStack(spacing: 6) {
                    MacPageButton(back: true, label: "精选") { turn(-1) }
                    .accessibilityIdentifier("macFeaturedPrevious")
                    MacPageButton(back: false, label: "精选") { turn(1) }
                    .accessibilityIdentifier("macFeaturedNext")
                }.padding(14)
            }
        }
        .onHover { hovering = $0 }
        #endif
        .overlay(alignment: .bottom) {
            if shows.count > 1 {
                HStack(spacing: 6) {
                    ForEach(shows) { show in
                        let active = show.id == (selected ?? shows.first?.id)
                        Capsule().fill(.white.opacity(active ? 0.98 : 0.45)).frame(
                            width: active ? 16 : 5, height: 5)
                    }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.23), value: selected)
                .padding(.bottom, 14)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if shows.count > 1, !reduceMotion, !voiceOver {
                Button {
                    paused.toggle()
                } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill")
                        .font(.caption2.bold()).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(.black.opacity(0.42), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(paused ? "继续轮播" : "暂停轮播")
                .accessibilityValue(shows.first(where: { $0.id == selected })?.title ?? shows.first?.title ?? "")
                .accessibilityIdentifier("toggleShowcase")
                .help(paused ? "继续轮播" : "暂停轮播")
                .padding(6)
            }
        }
        .task(id: nextPage) {
            guard let next = nextPage else { return }
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            guard !Task.isCancelled, nextPage == next else { return }
            // Don't scroll backwards through the entire deck on wraparound.
            withAnimation(next == shows.first?.id ? nil : .easeInOut(duration: 0.46)) { selected = next }
        }
        .onChange(of: shows.map(\.id)) { _, ids in
            if !ids.contains(selected ?? 0) { selected = ids.first }
        }
    }
}

struct ArtworkBackdrop: View {
    let show: Show
    let wide: Bool
    @Environment(AppModel.self) private var app
    var body: some View {
        GeometryReader { size in
            ZStack(alignment: .trailing) {
                Color(red: 0.09, green: 0.14, blue: 0.21)
                if wide {
                    Artwork(url: show.thumbnail)
                        .scaleEffect(1.2)
                        .blur(radius: 42, opaque: true)
                        .overlay(.black.opacity(0.34))
                }
                Group {
                    if show.image == nil, let file = app.library.entries[show.id]?.previewFile {
                        EpisodeStill(file: file)
                    } else {
                        Artwork(url: show.image, pixels: 1350, alignment: .top)
                    }
                }
                .frame(width: size.size.width * (wide && show.image != nil ? 0.80 : 1))
                .mask {
                    if wide && show.image != nil {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black.opacity(0.06), location: 0.10),
                                .init(color: .black.opacity(0.65), location: 0.34),
                                .init(color: .black, location: 0.54),
                            ], startPoint: .leading, endPoint: .trailing)
                    } else {
                        Color.black
                    }
                }
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.025), location: 0),
                        .init(color: .black.opacity(wide ? 0.10 : 0.20), location: 0.37),
                        .init(color: .black.opacity(wide ? 0.22 : 0.74), location: 0.74),
                        .init(color: .black.opacity(0.88), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                if wide {
                    LinearGradient(
                        colors: [.black.opacity(0.52), .black.opacity(0.28), .clear], startPoint: .leading,
                        endPoint: UnitPoint(x: 0.74, y: 0.5))
                }
            }
            .frame(width: size.size.width, height: size.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}

private struct ShowcasePage: View {
    @Environment(AppModel.self) private var app
    @Namespace private var origin
    let show: Show
    let wide: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            NavigationLink(value: Destination.artwork(show, origin)) {
                ArtworkBackdrop(show: show, wide: wide)
                    .contentShape(Rectangle())
                    .matchedTransitionSource(id: show.id, in: origin) {
                        $0.clipShape(.rect(cornerRadius: wide ? 27 : 24, style: .continuous))
                    }
            }
            .accessibilityLabel(show.title)
            .buttonStyle(.plain)
            .accessibilityIdentifier("hero-\(show.id)")
            VStack(alignment: .leading, spacing: wide ? 14 : 10) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(show.title)
                        .font(
                            typeSize.isAccessibilitySize
                                ? .title2.bold() : (wide ? .largeTitle.bold() : .title.bold())
                        )
                        .lineLimit(2).minimumScaleFactor(0.78)
                        .shadow(color: .black.opacity(0.3), radius: 8, y: 1)
                    MetadataLine(show: show, onDark: true)
                }
                .allowsHitTesting(false)
                if wide, let synopsis = show.summary.nonEmpty, !typeSize.isAccessibilitySize {
                    Text(synopsis).font(.subheadline).lineSpacing(4).lineLimit(2)
                        .foregroundStyle(.white.opacity(0.84)).allowsHitTesting(false)
                }
                HStack(spacing: 12) {
                    let resume = app.library.entries[show.id]?.hasContinuation == true
                    Button {
                        app.play(show)
                    } label: {
                        Label(resume ? "继续观看" : "播放", systemImage: "play.fill")
                            .font(.headline).foregroundStyle(.black)
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .padding(.horizontal, typeSize.isAccessibilitySize ? 18 : 28).padding(.vertical, 8)
                            .frame(minWidth: 120, minHeight: 46)
                            .background(.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("heroPlay")
                    FollowButton(show: show, overArt: true)
                }
                .environment(\.colorScheme, .dark)
                .padding(.top, 6)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: wide ? (typeSize.isAccessibilitySize ? 690 : 410) : .infinity, alignment: .leading)
            .padding(.horizontal, wide ? 36 : 21)
            .padding(.bottom, wide ? 45 : 36)
        }
    }
}

struct MetadataLine: View {
    let show: Show
    var onDark = false
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let pieces = [show.year, show.format.nonEmpty, show.episodeCount.map { "\($0) 集" }].compactMap { $0 }
        let tags = show.tags.filter { !pieces.contains($0) && $0 != "日本" }.prefix(pieces.count >= 2 ? 1 : 3)
        let compact = [show.year, show.episodeCount.map { "\($0) 集" }].compactMap { $0 }
        let info = typeSize.isAccessibilitySize ? compact : pieces + tags
        HStack(spacing: 9) {
            if let score = show.scoreLabel {
                Label(score, systemImage: "star.fill")
                    .fontWeight(.bold)
                    .foregroundStyle(onDark ? Color.yellow : .orange)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel("评分 \(score)")
            }
            if !info.isEmpty {
                Text(info.joined(separator: typeSize.isAccessibilitySize ? " · " : "  ·  "))
                    .lineLimit(1).minimumScaleFactor(typeSize.isAccessibilitySize ? 0.65 : 0.8)
                    .foregroundStyle(onDark ? .white.opacity(0.88) : Color.secondary)
            }
        }
        .font((typeSize.isAccessibilitySize ? Font.caption : .subheadline).weight(.medium))
        .accessibilityElement(children: .combine)
    }
}
