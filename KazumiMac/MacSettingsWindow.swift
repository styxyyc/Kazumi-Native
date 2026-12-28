import SwiftUI

struct MacSettingsWindow: View {
    private enum Pane: String, Identifiable {
        case general = "通用", playback = "播放", comments = "弹幕", rules = "视频源规则", reminders = "放送提醒"
        case bangumi = "Bangumi", artwork = "分集剧照", webDAV = "WebDAV 同步"
        case backup = "导入与导出", network = "网络与缓存", diagnostics = "播放诊断", about = "关于 Kazumi"

        var id: Self { self }
        var icon: String {
            switch self {
            case .general: "gearshape"
            case .playback: "play.rectangle"
            case .comments: "text.bubble"
            case .rules: "square.stack.3d.up"
            case .reminders: "bell"
            case .bangumi: "person.crop.circle"
            case .artwork: "photo.stack"
            case .webDAV: "arrow.triangle.2.circlepath"
            case .backup: "externaldrive"
            case .network: "network"
            case .diagnostics: "waveform.path.ecg"
            case .about: "info.circle"
            }
        }
    }

    @Environment(AppModel.self) private var app
    @State private var selected: Pane? = .general

    var body: some View {
        NavigationSplitView {
            List(selection: $selected) {
                rows([.general, .playback, .comments, .rules, .reminders])
                Section("账号与服务") { rows([.bangumi, .artwork, .webDAV]) }
                Section("数据与支持") { rows([.backup, .network, .diagnostics, .about]) }
            }
            .listStyle(.sidebar)
            .environment(\.defaultMinListRowHeight, 32)
            .navigationSplitViewColumnWidth(min: 165, ideal: 192, max: 256)
        } detail: {
            let pane = selected ?? .general
            NavigationStack {
                page(pane)
                    .navigationTitle(pane.rawValue)
            }
            .id(pane)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 720, idealWidth: 840, minHeight: 500, idealHeight: 610)
        .task { await app.services.restore() }
    }

    private func rows(_ panes: [Pane]) -> some View {
        ForEach(panes) { pane in
            Label(pane.rawValue, systemImage: pane.icon).tag(pane)
        }
    }

    @ViewBuilder private func page(_ pane: Pane) -> some View {
        switch pane {
        case .general: MacGeneralPreferences()
        case .playback: PlayerPreferences()
        case .comments:
            Form {
                Section("在线弹幕") {
                    NavigationLink {
                        DanmakuSettings()
                    } label: {
                        LabeledContent("弹弹play 弹幕", value: app.services.comments == nil ? "关闭" : "已启用")
                    }.disabled(app.services.restoring)
                }
                BulletPreferences()
            }
        case .rules: RuleManager()
        case .reminders: ReminderList()
        case .bangumi: AccountSettings().disabled(app.services.restoring)
        case .artwork: ArtworkSettings().disabled(app.services.restoring)
        case .webDAV: WebDAVSettings().disabled(app.services.restoring)
        case .backup: BackupView()
        case .network: NetworkSettings()
        case .diagnostics: PlaybackDiagnostics()
        case .about: AboutView()
        }
    }
}

private struct MacGeneralPreferences: View {
    @Environment(AppModel.self) private var app
    @Environment(MacWorkspace.self) private var workspace
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("accent") private var accent: Accent = .ocean
    @AppStorage("pauseShowcase") private var pauseShowcase = false

    var body: some View {
        Form {
            Section("外观") {
                LabeledContent("显示模式") {
                    HStack(spacing: 14) {
                        mode("跟随系统", value: "system")
                        mode("浅色", value: "light")
                        mode("深色", value: "dark")
                    }.padding(.vertical, 6)
                }
                LabeledContent("强调色") {
                    HStack(spacing: 12) {
                        ForEach(Accent.allCases, id: \.self) { item in
                            Button {
                                accent = item
                            } label: {
                                Circle().fill(item.color.gradient)
                                    .frame(width: 24, height: 24)
                                    .overlay {
                                        if item == accent {
                                            Image(systemName: "checkmark").font(.caption.bold())
                                                .foregroundStyle(.white).shadow(radius: 2)
                                        }
                                    }
                            }
                            .accessibilityLabel(item.label)
                            .accessibilityAddTraits(item == accent ? .isSelected : [])
                            .help(item.label)
                        }
                    }.buttonStyle(.plain).padding(.vertical, 4)
                }
            }
            MacIconPicker(selection: workspace.icon)
            Section("首页") {
                NavigationLink {
                    HomeCustomization()
                } label: {
                    LabeledContent("自定义首页", value: "显示 \(app.home.visible.count) 个栏目")
                }
                Toggle("自动轮播精选推荐", isOn: Binding(
                    get: { !pauseShowcase }, set: { pauseShowcase = !$0 }))
            }
            if let issue = app.services.issue {
                Section("账号与服务") {
                    Text(issue).foregroundStyle(.secondary)
                    Button("重新读取钥匙串") { Task { await app.services.restore() } }
                }
            }
        }
    }

    private func mode(_ title: String, value: String) -> some View {
        Button {
            appearance = value
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    preview(dark: value == "dark")
                    if value == "system" {
                        preview(dark: true).mask { HStack(spacing: 0) { Color.clear; Color.black } }
                    }
                }
                .frame(width: 82, height: 52)
                .clipShape(.rect(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.12)) }
                .padding(3)
                .overlay {
                    if appearance == value {
                        RoundedRectangle(cornerRadius: 10).strokeBorder(accent.color, lineWidth: 2)
                    }
                }
                Text(title).font(.system(size: 12))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("macAppearance-" + value)
        .accessibilityAddTraits(appearance == value ? .isSelected : [])
    }

    private func preview(dark: Bool) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 4).fill(accent.color.opacity(0.18))
                .frame(width: 19)
                .overlay(alignment: .top) {
                    Capsule().fill(accent.color).frame(height: 4).padding(3)
                }
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 3).fill(accent.color.gradient)
                HStack(spacing: 3) {
                    ForEach(0..<4) { _ in
                        RoundedRectangle(cornerRadius: 2).fill(.primary.opacity(0.18))
                    }
                }
            }
        }
        .padding(4)
        .background(dark ? Color(white: 0.14) : .white)
        .environment(\.colorScheme, dark ? .dark : .light)
        .accessibilityHidden(true)
    }
}
