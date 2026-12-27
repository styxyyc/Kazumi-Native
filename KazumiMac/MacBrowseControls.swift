import AVFoundation
import KazumiCore
import SwiftUI

extension EnvironmentValues {
    @Entry var macContentSize = CGSize(width: 968, height: 720)
}

/// AppKit reduces a Menu's label to its title and symbol. Size the menu button itself
/// so its entire visible capsule responds to a click, including the space around the text.
struct MacMenuTarget: ButtonStyle {
    var width: CGFloat = 36
    var height: CGFloat = 36

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: width, minHeight: height)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.58 : 1)
    }
}

extension View {
    /// Keep native trackpad scrolling. A mouse can advance by one visible shelf at a time.
    func macPaging(step: CGFloat, inset: CGFloat, label: String) -> some View {
        modifier(MacShelfPaging(step: step, inset: inset, label: label))
    }
}

private struct MacShelfPaging: ViewModifier {
    private struct Page: Equatable {
        var offset: CGFloat = 0
        var width: CGFloat = 0
        var end: CGFloat = 0
    }

    let step: CGFloat
    let inset: CGFloat
    let label: String
    @State private var position = ScrollPosition(edge: .leading)
    @State private var page = Page()
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: Page.self) { geo in
                let width = max(0, geo.containerSize.width - 2 * inset)
                let offset = geo.contentOffset.x + geo.contentInsets.leading
                return Page(offset: max(0, offset), width: width, end: max(0, geo.contentSize.width - width))
            } action: { _, value in page = value }
            .overlay(alignment: .leading) {
                if (hovered || voiceOver) && page.offset > 1 { arrow(-1) }
            }
            .overlay(alignment: .trailing) {
                if (hovered || voiceOver) && page.offset < page.end - 1 { arrow(1) }
            }
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }

    private func arrow(_ direction: CGFloat) -> some View {
        MacPageButton(back: direction < 0, label: label) {
            let delta = max(1, floor(page.width / step)) * step
            let next = max(0, min(page.end, page.offset + direction * delta))
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                if next < 1 {
                    position.scrollTo(edge: .leading)
                } else if next >= page.end - 1 {
                    position.scrollTo(edge: .trailing)
                } else {
                    position.scrollTo(x: next - inset)
                }
            }
        }
        .accessibilityIdentifier(direction < 0 ? "macShelfPrevious" : "macShelfNext")
        .padding(.horizontal, 8).padding(.bottom, 42)
    }
}

struct MacPageButton: View {
    let back: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: back ? "chevron.left" : "chevron.right")
                .font(.body.bold()).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.black.opacity(0.52), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label + (back ? "上一页" : "下一页"))
        .help(back ? "上一页" : "下一页")
    }
}

struct MacPosterPlay: ViewModifier {
    let show: Show
    @Environment(AppModel.self) private var app
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topLeading) {
                if hovering {
                    Button {
                        app.play(show)
                    } label: {
                        Image(systemName: "play.fill").font(.body.bold())
                            .foregroundStyle(.black).frame(width: 29, height: 29)
                            .background(.white, in: .circle).shadow(color: .black.opacity(0.25), radius: 4)
                    }
                    .buttonStyle(.plain).padding(8)
                    .help(app.library.entries[show.id]?.hasContinuation == true ? "继续观看" : "播放")
                    .accessibilityLabel("播放" + show.title)
                }
            }
            .onHover { hovering = $0 }
            .help(show.title)
    }
}

/// Use a frame from the included movie when no catalog or local shelf is available.
struct MacLocalWelcome: View {
    let issue: String?
    let retry: () -> Void
    @Environment(MacWorkspace.self) private var workspace
    @Environment(\.macContentSize) private var pane
    @State private var image: CGImage?

    var body: some View {
        let wide = pane.width >= 690
        VStack(alignment: .leading, spacing: 16) {
            ZStack(alignment: .bottomLeading) {
                Color(red: 0.10, green: 0.16, blue: 0.29)
                    .overlay {
                        if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
                    }
                    .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 12) {
                    Text("从本机开始观看").font(wide ? .largeTitle.bold() : .title.bold())
                    Text("把视频拖到窗口，或选择一整季的文件夹。")
                    HStack(spacing: 12) {
                        Button { workspace.choosingFiles = true } label: {
                            Label("打开视频", systemImage: "film").font(.headline)
                                .foregroundStyle(.black).padding(.horizontal, 24)
                                .frame(minHeight: 46).background(.white, in: Capsule())
                        }
                        Button { workspace.choosingFolder = true } label: {
                            Image(systemName: "folder.badge.plus").font(.title3)
                                .frame(width: 46, height: 46).glassEffect(.regular.interactive(), in: .circle)
                        }.accessibilityLabel("导入文件夹").help("导入文件夹  ⇧⌘O")
                    }
                    .buttonStyle(.plain).environment(\.colorScheme, .dark)
                    .disabled(!workspace.canOpen)
                }.foregroundStyle(.white).padding(wide ? 36 : 22)
            }
            .frame(height: min(372, max(258, pane.height * 0.49)))
            .clipShape(.rect(cornerRadius: wide ? 27 : 24))
            Button("播放《暮色湖畔》 · 40 秒静音样片", systemImage: "play.fill") { workspace.preview() }
                .buttonStyle(.link).accessibilityIdentifier("macPreview")
            if let issue {
                HStack {
                    Text(issue).foregroundStyle(.secondary).textSelection(.enabled)
                    Button("重试", action: retry)
                }
            }
        }
        .task {
            guard let url = Bundle.main.url(forResource: "Dusk", withExtension: "mp4") else { return }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.maximumSize = CGSize(width: 1600, height: 900)
            image = try? await generator.image(at: CMTime(seconds: 9, preferredTimescale: 600)).image
        }
    }
}
