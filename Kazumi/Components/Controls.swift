import KazumiCore
import SwiftUI

struct LoadProblem: View {
    var title = "暂时无法加载"
    let message: String
    var icon = "wifi.exclamationmark"
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            Text(message)
        } actions: {
            Button("重试", action: retry).buttonStyle(.borderedProminent)
        }
    }
}

struct ShelfControls: View {
    let show: Show
    @Environment(AppModel.self) private var app
    var body: some View {
        let entry = app.library.entries[show.id]
        ForEach(Shelf.allCases) { shelf in
            Button {
                app.setShelf(show, shelf)
            } label: {
                Label(shelf.title, systemImage: shelf == entry?.shelf ? "checkmark" : shelf.icon)
            }
        }
        if entry?.shelf != nil {
            Button(app.tracking.enabled && show.id > 0 ? "仅在本机取消追番" : "取消追番",
                   systemImage: "minus.circle", role: .destructive) { app.setShelf(show, nil) }
        }
    }
}

struct ShowMenu: View {
    let show: Show
    var includePlay = true
    @Environment(AppModel.self) private var app
    var body: some View {
        let entry = app.library.entries[show.id]
        if includePlay {
            Button(entry?.hasContinuation == true ? "继续观看" : "播放", systemImage: "play.fill") { app.play(show) }
        }
        Menu("追番状态", systemImage: "bookmark") { ShelfControls(show: show) }
        if show.isPersonal, let entry {
            Button("整理本地媒体", systemImage: "pencil.and.list.clipboard") {
                app.sheet = .organize(entry.show)
            }.accessibilityIdentifier("editPersonalMedia")
        } else if !show.isPersonal {
            let active = app.reminders.reminder(show.id) != nil
            Button(active ? "编辑放送提醒" : "放送提醒", systemImage: active ? "bell.fill" : "bell") {
                app.sheet = .reminder(show)
            }.accessibilityIdentifier("editReminder")
        }
        Button(
            entry?.favorite == true ? "取消喜爱" : "标为喜爱",
            systemImage: entry?.favorite == true ? "heart.slash" : "heart"
        ) {
            app.toggleFavorite(show)
        }
        if !app.library.groups.isEmpty {
            Menu("加入片单", systemImage: "text.badge.plus") {
                ForEach(app.library.groups, id: \.self) { name in
                    Button(name, systemImage: entry?.groups.contains(name) == true ? "checkmark" : "plus") {
                        app.edit(show) { item in
                            if item.groups.contains(name) {
                                item.groups.removeAll { $0 == name }
                            } else {
                                item.groups.append(name)
                            }
                        }
                    }
                }
            }
        }
        if let url = show.webURL { ShareLink(item: url, subject: Text(show.title)) }
    }
}

struct FollowButton: View {
    let show: Show
    var overArt = false
    @Environment(AppModel.self) private var app
    @ScaledMetric(relativeTo: .headline) private var slot: CGFloat = 46
    var body: some View {
        let status = app.library.entries[show.id]?.shelf
        Button {
            app.setShelf(show, status == nil ? .wish : nil)
        } label: {
            Image(systemName: status == nil ? "plus" : "checkmark")
                .font(.system(size: min(30, slot * 0.44), weight: .semibold))
                .frame(width: max(46, min(slot, 64)), height: max(46, min(slot, 64)))
                .contentShape(Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .foregroundStyle(overArt ? .white : Color.primary)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(status == nil ? "加入想看" : (app.tracking.enabled && show.id > 0 ? "仅在本机取消追番" : "取消追番"))
        .accessibilityLabel(status == nil ? "加入想看" : (app.tracking.enabled && show.id > 0 ? "仅在本机取消追番" : "取消追番"))
        .accessibilityIdentifier("follow-\(show.id)")
        .contextMenu { ShelfControls(show: show) }
    }
}

struct SectionHeading: View {
    let title: String
    var destination: Destination?
    var body: some View {
        #if os(macOS)
        Group {
            if let destination {
                NavigationLink(value: destination) {
                    HStack(spacing: 8) {
                        Text(title)
                        Spacer()
                        Text("查看全部").font(.body.weight(.medium)).foregroundStyle(.tint)
                        Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(.tint)
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("查看全部" + title)
                .accessibilityLabel(title + "，查看全部")
            } else {
                Text(title).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            }
        }
        .font(.system(size: 19, weight: .bold))
        .accessibilityAddTraits(.isHeader)
        #else
        HStack {
            if let destination {
                NavigationLink(value: destination) {
                    HStack(spacing: 6) {
                        Text(title)
                        Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text(title)
            }
            Spacer()
        }
        .font(.title3.bold())
        .accessibilityAddTraits(.isHeader)
        #endif
    }
}

struct AppToolbar: ToolbarContent {
    @Environment(AppModel.self) private var app
    var body: some ToolbarContent {
        ToolbarItem(placement: .appAction) {
            Button("打开视频", systemImage: "plus") { app.sheet = .open }
                .accessibilityIdentifier("openMedia")
        }
        ToolbarItem(placement: .appAction) {
            Button("设置", systemImage: "gearshape") { app.sheet = .settings }
                .accessibilityIdentifier("settings")
        }
    }
}

struct CloseButton: ToolbarContent {
    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
    var close: (() -> Void)?
    #endif
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            #if os(macOS)
            Button("关闭", systemImage: "xmark", role: .cancel) {
                if let close { close() } else { dismiss() }
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("closeSheet")
            #else
            Button("关闭", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("closeSheet")
            #endif
        }
    }
}

struct StatusMessage: ViewModifier {
    @Binding var error: String?
    func body(content: Content) -> some View {
        content.alert("提示", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }
}

extension View {
    func statusMessage(_ message: Binding<String?>) -> some View { modifier(StatusMessage(error: message)) }
}
