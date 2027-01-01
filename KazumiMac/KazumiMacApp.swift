import SwiftUI

@main
struct KazumiMacApp: App {
    @NSApplicationDelegateAdaptor(MacDelegate.self) private var delegate
    @State private var workspace: MacWorkspace = {
        #if DEBUG
        if LocalFiles.hostsUnitTests {
            // Leave the shared download queue available for the test's isolated library.
            return MacWorkspace(app: AppModel(store: LocalFiles.root.appending(path: "host.json")))
        }
        if PlaybackFixture.active { return MacWorkspace(app: PlaybackFixture.makeApp()) }
        #endif
        return MacWorkspace()
    }()

    private var launchBehavior: SceneLaunchBehavior {
        #if DEBUG
        if LocalFiles.hostsUnitTests { return .suppressed }
        #endif
        return .presented
    }

    #if DEBUG
    private var testingWindows: Bool {
        ProcessInfo.processInfo.arguments.contains("-UITesting")
            && LocalFiles.root.lastPathComponent.hasPrefix("Test-")
    }

    private var initialSize: CGSize {
        if testingWindows {
            let arguments = ProcessInfo.processInfo.arguments
            switch zip(arguments, arguments.dropFirst()).first(where: { $0.0 == "-MacTestWindow" })?.1 {
            case "narrow": return CGSize(width: 760, height: 520)
            case "wide": return CGSize(width: 1600, height: 900)
            default: break
            }
        }
        return CGSize(width: 1180, height: 780)
    }
    #endif

    var body: some Scene {
        Window("Kazumi", id: "library") {
            #if DEBUG
            if LocalFiles.hostsUnitTests {
                Color.clear
            } else {
                library
            }
            #else
            library
            #endif
        }
        .handlesExternalEvents(matching: ["*"])
        .defaultLaunchBehavior(launchBehavior)
        #if DEBUG
        .defaultPosition(testingWindows ? .bottomTrailing : .center)
        .defaultSize(width: initialSize.width, height: initialSize.height)
        .restorationBehavior(testingWindows ? .disabled : .automatic)
        #else
        .defaultSize(width: 1180, height: 780)
        #endif
        .commands {
            SidebarCommands()
            MacCommands(workspace: workspace)
        }

        Window("播放器", id: "player") {
            MacPlayerHost(workspace: workspace)
                .macEnvironment(workspace)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .windowManagerRole(.principal)
        .windowBackgroundDragBehavior(.enabled)
        #if DEBUG
        .defaultPosition(testingWindows ? .bottomTrailing : .center)
        #endif
        .defaultSize(width: 960, height: 540)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Settings {
            MacSettingsWindow()
                .macEnvironment(workspace)
        }
        #if DEBUG
        .defaultPosition(testingWindows ? .bottomTrailing : .center)
        #endif
    }

    private var library: some View {
        MacLibraryWindow(workspace: workspace)
            .safeAreaInset(edge: .top, spacing: 0) { PublicNetworkNotice() }
            .frame(minWidth: 760, minHeight: 520)
            .modifier(MacLaunchTransition(workspace: workspace))
            .macEnvironment(workspace)
            .onAppear { delegate.workspace = workspace }
            .onOpenURL { workspace.open($0) }
    }
}

private struct MacEnvironment: ViewModifier {
    let workspace: MacWorkspace
    @AppStorage("appearance", store: .kazumi) private var appearance = "system"
    @AppStorage("accent", store: .kazumi) private var accent: Accent = .ocean

    func body(content: Content) -> some View {
        content
            .defaultAppStorage(.kazumi)
            .environment(\.rulePlatformViews, RulePlatformViews(
                install: { AnyView(MacInstallRulesButton(compact: $0)) },
                browser: { AnyView(MacRuleBrowser(returnToSource: $0)) }))
            .environment(workspace.app)
            .environment(workspace)
            .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
            .environment(\.kazumiTint, accent.color)
            .formStyle(.grouped)
            .tint(accent.color)
    }
}

extension View {
    func macEnvironment(_ workspace: MacWorkspace) -> some View {
        modifier(MacEnvironment(workspace: workspace))
    }
}

extension FocusedValues {
    @Entry var kazumiBrowserPath: Binding<[Destination]>?
    @Entry var kazumiPlayerShortcuts: Bool?
}

struct MacCommands: Commands {
    let workspace: MacWorkspace
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.kazumiBrowserPath) private var browserPath
    @FocusedValue(\.kazumiPlayerShortcuts) private var playerShortcuts

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Group {
                Button("打开视频…") { library { workspace.choosingFiles = true } }
                    .keyboardShortcut("o")
                Button("导入文件夹…") { library { workspace.choosingFolder = true } }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Button("打开网址…") { library { workspace.app.sheet = .open } }
                    .keyboardShortcut("l")
                Divider()
                Button("播放测试片") { library { workspace.preview() } }
            }
            .disabled(!workspace.canOpen)
        }
        CommandMenu("前往") {
            Button("返回") {
                guard NSApp.modalWindow == nil, NSApp.keyWindow?.attachedSheet == nil else { return }
                workspace.goBack(in: browserPath)
            }
            .keyboardShortcut("[")
            .disabled(!workspace.canOpen || browserPath?.wrappedValue.isEmpty != false)
            Divider()
            Group {
                Button("首页") { library { workspace.show(.home) } }.keyboardShortcut("1")
                Button("媒体库") { library { workspace.show(.library) } }.keyboardShortcut("2")
                Button("时间表") { library { workspace.show(.schedule) } }.keyboardShortcut("3")
                Button("搜索") { library { workspace.show(.search) } }.keyboardShortcut("f")
                Divider()
                Button("观看历史") { library { workspace.app.openLibrary(.history) } }.keyboardShortcut("y")
                Button("本地媒体") { library { workspace.app.openLibrary(.storage) } }.keyboardShortcut("4")
            }
            .disabled(!workspace.canOpen)
        }
        CommandMenu("播放") {
            if let session = workspace.player {
                Group {
                    Button(session.engine.intendsPlayback ? "暂停" : "播放") { session.toggle() }
                    Button("上一集") { changeEpisode(-1, in: session) }
                        .keyboardShortcut(
                            playerShortcuts == true ? KeyboardShortcut(.leftArrow, modifiers: .command) : nil
                        )
                        .disabled(!session.hasPrevious || session.together.active)
                    Button("下一集") { changeEpisode(1, in: session) }
                        .keyboardShortcut(
                            playerShortcuts == true ? KeyboardShortcut(.rightArrow, modifiers: .command) : nil
                        )
                        .disabled(!session.hasNext || session.together.active)
                }
                .disabled(
                    session.showingSheet || session.notice != nil || session.locked
                        || session.renderer.active || session.renderer.preparing || session.issue != nil)
                Divider()
                Button("显示播放器") { openWindow(id: "player") }
            } else {
                Button("继续观看") {
                    library {
                        if let item = workspace.app.library.continuing.first { workspace.app.play(item.show) }
                    }
                }
                .disabled(workspace.app.library.continuing.isEmpty || !workspace.canOpen)
            }
        }
    }

    private func changeEpisode(_ offset: Int, in session: PlaybackSession) {
        // The menu is still usable with a mouse in the library. Only key
        // equivalents are scoped to the active video window.
        if NSApp.currentEvent?.type == .keyDown {
            guard playerShortcuts == true, workspace.videoWindow?.macPlayerInput.allowsShortcuts == true,
                NSApp.currentEvent?.isARepeat != true
            else { return }
        }
        session.select(session.index + offset)
    }

    private func library(_ action: () -> Void) {
        openWindow(id: "library")
        action()
    }
}
