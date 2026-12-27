import SwiftUI

extension PlayRequest {
    /// Use the catalog's display number while keeping the season index for source matching.
    func episodeLabel(_ index: Int) -> String {
        #if os(macOS)
        if index > 0, !episodes.isEmpty {
            let episode = index <= episodes.count && episodes[index - 1].number == index
                ? episodes[index - 1] : episodes.first { $0.number == index }
            if let episode, !episode.ordinal.isEmpty, episode.ordinal != String(index) {
                return "\(episode.label)（本季第 \(index) 集）"
            }
        }
        #endif
        return "第 \(index) 集"
    }

    func episodeCaption(_ track: PlayTrack) -> String {
        let label = episodeLabel(track.number)
        guard let title = track.episodeTitle else { return label }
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
        let type: UIKeyboardType = switch kind {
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
