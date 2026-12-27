import KazumiCore
import SwiftUI

struct ReminderList: View {
    @Environment(AppModel.self) private var app
    @State private var editing: Show?
    @State private var removing: WeeklyReminder?

    var body: some View {
        let store = app.reminders
        List {
            if store.denied { NotificationHelp() }
            if !store.loaded {
                ProgressView()
            } else if store.items.isEmpty {
                ContentUnavailableView(
                    "还没有放送提醒", systemImage: "bell",
                    description: Text("打开时间表中海报的快捷菜单，或在详情页点按“更多”，选择“放送提醒”。")
                )
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(store.items) { item in
                        let show = app.library.entries[item.id]?.show ?? item.show
                        Button {
                            editing = show
                        } label: {
                            HStack(spacing: 12) {
                                if show.thumbnail != nil { Poster(show: show, badge: false).frame(width: 44) }
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.title).font(.headline).lineLimit(2)
                                    Text("每\(item.timeLabel)").font(.subheadline.monospacedDigit()).foregroundStyle(
                                        .secondary)
                                }
                                Spacer()
                                Image(systemName: "bell.fill").foregroundStyle(.tint).accessibilityHidden(true)
                            }
                        }.buttonStyle(.plain)
                            .rowActions {
                                Button("移除", systemImage: "trash", role: .destructive) { removing = item }
                            }
                    }
                } footer: {
                    Text("提醒只在这台设备上生效。点按作品调整时间。")
                }
            }
        }
        .navigationTitle("放送提醒")
        .task { await store.refresh() }
        .sheet(item: $editing) { show in
            NavigationStack { ReminderEditor(show: show).toolbar { CloseButton() } }
                .presentationDetents([.medium, .large])
        }
        .confirmationDialog(
            "移除这部作品的放送提醒？",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { item in
            Button("移除提醒", role: .destructive) { store.remove(item) }
        }
    }
}

private struct NotificationHelp: View {
    var body: some View {
        Section {
            #if os(iOS)
            if let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
                Link("打开系统通知设置", destination: settings)
            }
            #else
            Text("请在“系统设置 → 通知 → Kazumi”中允许通知。")
            #endif
        } footer: {
            Text("当前设备未允许 Kazumi 发送通知。请在通知设置中启用。")
        }
    }
}

struct ReminderEditor: View {
    let show: Show
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var day = BroadcastDay.today()
    @State private var time = Date()
    @State private var saving = false
    @State private var remove = false
    @State private var issue: String?
    @State private var ready = false

    var body: some View {
        let store = app.reminders
        let current = store.reminder(show.id)
        Form {
            if store.denied { NotificationHelp() }
            Section {
                Text(show.title).font(.headline)
                Picker("每周", selection: $day) {
                    ForEach(1...7, id: \.self) { n in Text(WeeklyReminder.days[n - 1]).tag(n) }
                }.accessibilityIdentifier("reminderDay")
                DatePicker("本地时间", selection: $time, displayedComponents: .hourAndMinute)
                    .accessibilityIdentifier("reminderTime")
            } footer: {
                Text("按设备当前时区每周提醒。实际播出时间可能调整，提醒不代表视频源已经更新，完结后可手动移除。")
            }
            if current != nil {
                Button("移除提醒", role: .destructive) { remove = true }
            }
        }
        .navigationTitle("放送提醒").inlineTitle()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", systemImage: "checkmark") { Task { await save() } }
                    .disabled(saving || !ready || store.denied)
                    .accessibilityIdentifier("saveReminder")
            }
        }
        .disabled(saving || !ready)
        .interactiveDismissDisabled(saving)
        .confirmationDialog("停止每周提醒？", isPresented: $remove, titleVisibility: .visible) {
            if let current {
                Button("移除提醒", role: .destructive) {
                    store.remove(current); dismiss()
                }
            }
        }
        .task {
            guard !ready else { return }
            await store.refresh()
            let existing = store.reminder(show.id)
            let scheduled = app.discovery.items.days.first { $0.shows.contains { $0.id == show.id } }?.id
            let selected = existing?.weekday ?? scheduled ?? show.weekday ?? BroadcastDay.today()
            day = (1...7).contains(selected) ? selected : BroadcastDay.today()
            time =
                Calendar.current.date(
                    bySettingHour: existing?.hour ?? 20, minute: existing?.minute ?? 0, second: 0, of: Date())
                ?? Date()
            ready = true
        }
        .statusMessage($issue)
    }

    private func save() async {
        let calendar = Calendar.current
        guard !saving,
            let item = WeeklyReminder(
                show: show, weekday: day, hour: calendar.component(.hour, from: time),
                minute: calendar.component(.minute, from: time))
        else { return }
        saving = true
        defer { saving = false }
        do {
            try await app.reminders.save(item)
            dismiss()
        } catch { issue = readableError(error) }
    }
}
