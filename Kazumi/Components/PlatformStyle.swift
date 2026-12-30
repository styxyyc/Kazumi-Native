import KazumiCore
import SwiftUI

extension Episode {
    var seasonPosition: String? {
        guard !ordinal.isEmpty, ordinal != String(number) else { return nil }
        return "本季第 \(number) 集"
    }

    var labelWithSeason: String {
        guard let seasonPosition else { return "第 \(number) 集" }
        return "\(label)（\(seasonPosition)）"
    }

    var captionWithSeason: String {
        [labelWithSeason, title.nonEmpty].compactMap { $0 }.joined(separator: "  ")
    }
}

extension PlayRequest {
    /// Use the catalog's display number while keeping the season index for source matching.
    func episodeLabel(_ index: Int) -> String {
        episode(index)?.labelWithSeason ?? "第 \(index) 集"
    }

    func episodeRangeLabel(from first: Int, to last: Int) -> String {
        if first == last { return episodeLabel(first) }
        let range = "第 \(first)–\(last) 集"
        guard let start = episode(first), let end = episode(last),
            !start.ordinal.isEmpty, !end.ordinal.isEmpty,
            start.seasonPosition != nil || end.seasonPosition != nil
        else { return range }
        return "第 \(start.ordinal)–\(end.ordinal) 集（本季\(range)）"
    }

    func episodeTitle(_ track: PlayTrack) -> String? {
        guard let title = track.episodeTitle else { return nil }
        guard let number = SourceEpisode.bareNumber(in: title) else { return title }
        let item = episode(track.number)
        if let item, Int(item.ordinal) == number { return nil }
        // A rule track uses the catalog title first, even when that title is itself a number.
        guard track.rule != nil, item?.title.nonEmpty == nil else { return title }
        return "来源第 \(number) 集"
    }

    func episodeCaption(_ track: PlayTrack) -> String {
        let label = episodeLabel(track.number)
        guard let title = episodeTitle(track) else { return label }
        return label + "  " + title
    }
}

// Shared views describe the available content area. A Mac split view supplies
// its detail width directly, including changes while the sidebar is hidden.
extension EnvironmentValues {
    #if os(macOS)
    @Entry var wideLayout = true
    var shortLayout: Bool { false }
    #else
    var wideLayout: Bool { horizontalSizeClass == .regular }
    var shortLayout: Bool { verticalSizeClass == .compact }
    #endif
}

extension Color {
    #if os(macOS)
    static let pageBackground = Color(nsColor: .windowBackgroundColor)
    static let groupedPageBackground = pageBackground
    static let tileBackground = Color(nsColor: .quaternaryLabelColor).opacity(0.45)
    static let rowBackground = Color(nsColor: .controlBackgroundColor)
    static let artworkFill = Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
    #else
    static let pageBackground = Color(uiColor: .systemBackground)
    static let groupedPageBackground = Color(uiColor: .systemGroupedBackground)
    static let tileBackground = Color(uiColor: .secondarySystemBackground)
    static let rowBackground = Color(uiColor: .secondarySystemGroupedBackground)
    static let artworkFill = Color(uiColor: .secondarySystemFill)
    #endif
}

extension Image {
    static func screenshot(_ data: Data) -> Image? {
        #if os(macOS)
        NSImage(data: data).map { Image(nsImage: $0) }
        #else
        UIImage(data: data).map { Image(uiImage: $0) }
        #endif
    }
}

extension ToolbarItemPlacement {
    static var appAction: Self {
        #if os(macOS)
        .primaryAction
        #else
        .topBarTrailing
        #endif
    }
}

extension SearchFieldPlacement {
    static var appSearch: Self {
        #if os(macOS)
        .toolbar
        #else
        .navigationBarDrawer(displayMode: .always)
        #endif
    }
}

enum InputKeyboard { case standard, url, ascii, digits, port }

@MainActor enum PlatformText {
    #if os(macOS)
    static let chooseFile: LocalizedStringKey = "选择文件…"
    #else
    static let chooseFile: LocalizedStringKey = "从“文件”选取"
    #endif
}

extension View {
    func rowActions<Actions: View>(@ViewBuilder _ actions: () -> Actions) -> some View {
        #if os(macOS)
        contextMenu(menuItems: actions)
        #else
        swipeActions(content: actions)
        #endif
    }

    func inlineTitle() -> some View {
        #if os(macOS)
        self
        #else
        navigationBarTitleDisplayMode(.inline)
        #endif
    }

    func preserveCase() -> some View {
        #if os(macOS)
        self
        #else
        textInputAutocapitalization(.never)
        #endif
    }

    func inputKeyboard(_ kind: InputKeyboard) -> some View {
        #if os(macOS)
        self
        #else
        let type: UIKeyboardType =
            switch kind {
            case .standard: .default
            case .url: .URL
            case .ascii: .asciiCapable
            case .digits: .numberPad
            case .port: .numbersAndPunctuation
            }
        return keyboardType(type)
        #endif
    }
}
