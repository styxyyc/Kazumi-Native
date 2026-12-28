import AppKit
import SwiftUI

enum MacAppIcon: String, CaseIterable, Identifiable {
    case amber = "Amber", ocean = "Ocean", teal = "Teal", indigo = "Indigo"

    var id: Self { self }
    var title: String {
        switch self {
        case .amber: "暖霞琥珀"
        case .ocean: "经典晴蓝"
        case .teal: "深邃海青"
        case .indigo: "暮色钴靛"
        }
    }

    func resource(dark: Bool) -> String { "Mac" + rawValue + (dark ? "Dark" : "Default") }

    @MainActor func artwork(dark: Bool, bundle: Bundle) -> Image {
        // These are standalone Icon Composer renders, not asset-catalog names.
        guard let image = bundle.image(forResource: resource(dark: dark)) else {
            return Image(systemName: "play.square.fill")
        }
        return Image(nsImage: image)
    }

    // ictool exports edge-to-edge artwork. Leave the standard margin inside
    // a Dock tile. Passing nil restores the system-rendered primary icon.
    @MainActor func dockImage(dark: Bool, bundle: Bundle = .main) -> NSImage? {
        guard self != .amber, let image = bundle.image(forResource: resource(dark: dark)) else { return nil }
        return NSImage(size: NSSize(width: 512, height: 512), flipped: false) { bounds in
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.2)
            shadow.shadowOffset = NSSize(width: 0, height: -6)
            shadow.shadowBlurRadius = 10
            shadow.set()
            image.draw(in: bounds.insetBy(dx: 50, dy: 50))
            return true
        }
    }
}

@MainActor @Observable
final class MacIconSelection {
    private let defaults: UserDefaults
    private static let key = "macAppIcon"
    private(set) var current: MacAppIcon

    init(defaults: UserDefaults = .kazumi) {
        self.defaults = defaults
        current = defaults.string(forKey: Self.key).flatMap(MacAppIcon.init(rawValue:)) ?? .amber
    }

    func select(_ icon: MacAppIcon) {
        current = icon
        if icon == .amber {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set(icon.rawValue, forKey: Self.key)
        }
    }

    func apply(dark: Bool) {
        #if DEBUG
        if LocalFiles.hostsUnitTests { return }
        #endif
        NSApp.applicationIconImage = current.dockImage(dark: dark)
    }
}

struct MacIconPicker: View {
    let selection: MacIconSelection
    var bundle: Bundle = .main
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Section {
            HStack(spacing: 8) {
                ForEach(MacAppIcon.allCases) { icon in
                    let chosen = selection.current == icon
                    Button {
                        selection.select(icon)
                        selection.apply(dark: scheme == .dark)
                    } label: {
                        VStack(spacing: 6) {
                            icon.artwork(dark: scheme == .dark, bundle: bundle)
                                .resizable().interpolation(.high).frame(width: 52, height: 52)
                                .shadow(color: .black.opacity(0.13), radius: 2, y: 1)
                                .padding(5)
                                .overlay {
                                    if chosen {
                                        RoundedRectangle(cornerRadius: 18).strokeBorder(.tint, lineWidth: 2)
                                    }
                                }
                                .overlay(alignment: .bottomTrailing) {
                                    if chosen {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 17, weight: .semibold))
                                            .symbolRenderingMode(.palette).foregroundStyle(.white, .tint)
                                            .background(.background, in: .circle)
                                    }
                                }
                            Text(icon.title).font(.system(size: 12, weight: chosen ? .semibold : .regular))
                                .lineLimit(1).minimumScaleFactor(0.9)
                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(icon == .amber ? "恢复默认图标" : icon.title)
                    .accessibilityLabel(icon.title + (icon == .amber ? "，默认图标" : ""))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .accessibilityIdentifier("macIcon-" + icon.rawValue)
                }
            }.padding(.vertical, 7)
        } header: {
            Text("应用图标")
        } footer: {
            Text("用于启动动画和运行时的程序坞图标。访达保留默认图标。")
        }
    }
}

/// A single, non-interactive overlay. The split view, its navigation stack
/// and the first page load are already live underneath it.
struct MacLaunchTransition: ViewModifier {
    let workspace: MacWorkspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var progress: Double = 0

    func body(content: Content) -> some View {
        content
            .onChange(of: scheme, initial: true) { _, scheme in
                workspace.icon.apply(dark: scheme == .dark)
            }
            .overlay {
                if !workspace.didLaunch && !reduceMotion {
                    KazumiLaunchMark(icon: workspace.icon.current, progress: progress)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .onAppear {
                            withAnimation(.linear(duration: KazumiLaunchMark.duration), completionCriteria: .removed) {
                                progress = 1
                            } completion: {
                                workspace.didLaunch = true
                            }
                        }
                }
            }
            .onChange(of: reduceMotion, initial: true) { _, reduced in
                if reduced { workspace.didLaunch = true }
            }
            .onDisappear { workspace.didLaunch = true }
    }
}
