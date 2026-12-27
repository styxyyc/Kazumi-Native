import KazumiCore
import SwiftUI

struct ScheduleView: View {
    @Environment(\.kazumiTint) private var theme
    @Environment(AppModel.self) private var app
    @Environment(\.wideLayout) private var wideLayout
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var day = BroadcastDay.today()
    @State private var season: Season?
    @State private var quarterly: [Show] = []
    @State private var limited = false
    @State private var failure: String?
    @State private var trackingOnly = false
    @State private var fetching = false
    @State private var revision = 0
    @State private var request = UUID()
    @State private var loaded: Season?
    @State private var reminders = false
    private let labels = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        let inset: CGFloat = wideLayout ? 28 : 20
        let base = season == nil ? app.discovery.items.today(day) : (loaded == season ? quarterly : [])
        let shows = trackingOnly ? base.filter { app.library.entries[$0.id]?.isCollected == true } : base
        ScrollView {
            VStack(alignment: .leading, spacing: 23) {
                if season == nil { weekdays.padding(.horizontal, inset) }
                let stacked = typeSize.isAccessibilitySize && !wideLayout
                let heading =
                    stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout())
                heading {
                    HStack(alignment: .firstTextBaseline) {
                        Text(season?.title ?? (day == BroadcastDay.today() ? "今日放送" : "周" + labels[day - 1] + "放送"))
                            .font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        Text("\(shows.count) 部").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    if !stacked { Spacer() }
                    Button {
                        trackingOnly.toggle()
                    } label: {
                        Label("只看追番", systemImage: trackingOnly ? "checkmark.circle.fill" : "circle")
                            .font(.subheadline)
                            .foregroundStyle(trackingOnly ? theme : Color.secondary)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    #if os(macOS)
                    .buttonStyle(.plain)
                    #endif
                    .accessibilityAddTraits(trackingOnly ? .isSelected : [])
                }.padding(.horizontal, inset)
                if season != nil && limited && !base.isEmpty {
                    Label("季度查询超时，暂按月份或放送日历列出部分作品。", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, inset)
                }
                if !base.isEmpty, !fetching,
                    (season == nil ? app.discovery.issue([.calendar]) : failure) != nil
                {
                    Button("未能更新，点按重试", systemImage: "arrow.clockwise") { revision += 1 }
                        .font(.subheadline)
                }
                if (fetching || (season == nil && app.discovery.loading([.calendar]))) && base.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                } else if let error = season == nil ? app.discovery.issue([.calendar]) : failure, base.isEmpty {
                    LoadProblem(message: error) { revision += 1 }
                } else if shows.isEmpty {
                    ContentUnavailableView(
                        trackingOnly ? "没有已追番剧" : "暂无放送信息", systemImage: "calendar",
                        description: Text(trackingOnly ? "可在详情页将作品加入媒体库。" : "尝试其他日期或季度。"))
                } else {
                    PosterWall(shows: shows) { $0.date.nonEmpty }
                }
            }.padding(.vertical, 12)
        }
        .navigationTitle("时间表")
        .toolbar {
            #if os(macOS)
            ToolbarItem(placement: .primaryAction) {
                Button("刷新时间表", systemImage: "arrow.clockwise") {
                    Task { await update(refresh: true) }
                }
                .keyboardShortcut("r").help("刷新时间表  ⌘R")
                .disabled(fetching || (season == nil && app.discovery.loading([.calendar])))
            }
            #endif
            ToolbarItem(placement: .navigation) {
                Button("放送提醒", systemImage: app.reminders.items.isEmpty ? "bell" : "bell.fill") { reminders = true }
                    .accessibilityIdentifier("scheduleReminders")
            }
            ToolbarItem(placement: .appAction) {
                Menu {
                    Picker("选择季度", selection: $season) {
                        Text("本周放送").tag(Season?.none)
                        ForEach((-10...1).reversed().map { Season().shifted($0) }) { item in
                            Text(item.title).tag(Optional(item))
                        }
                    }
                } label: {
                    Label(season?.title ?? "本周", systemImage: "calendar")
                        .labelStyle(.titleAndIcon).font(.subheadline.weight(.semibold))
                }
            }
        }
        .task(id: (season?.id ?? "now") + String(revision)) { await update() }
        .sheet(isPresented: $reminders) {
            #if os(macOS)
            NavigationStack { ReminderList().toolbar { CloseButton { reminders = false } } }.macSheet()
            #else
            NavigationStack { ReminderList().toolbar { CloseButton() } }
            #endif
        }
        .refreshable { await update(refresh: true) }
    }

    private var weekdays: some View {
        ViewThatFits(in: .horizontal) {
            dayStrip
            ScrollViewReader { proxy in
                ScrollView(.horizontal) { dayStrip }
                    .scrollIndicators(.hidden)
                    .onAppear { proxy.scrollTo(day, anchor: .center) }
                    .onChange(of: day) { _, selection in
                        withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(selection, anchor: .center) }
                    }
            }
        }
    }

    private var dayStrip: some View {
        let calendar = Calendar.current
        let now = Date()
        let today = BroadcastDay.today(now)
        return HStack(spacing: 0) {
            ForEach(1...7, id: \.self) { index in
                let selected = index == day
                let date = calendar.date(byAdding: .day, value: index - today, to: now) ?? now
                Button {
                    day = index
                } label: {
                    VStack(spacing: 8) {
                        Text(index == today ? "今天" : labels[index - 1]).font(.caption.weight(.medium)).lineLimit(1)
                        Text(String(calendar.component(.day, from: date))).font(
                            .title3.weight(.semibold).monospacedDigit()
                        )
                        .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.vertical, 8)
                    .frame(minWidth: typeSize.isAccessibilitySize ? 92 : 44, maxWidth: .infinity, minHeight: 68)
                    .foregroundStyle(selected ? Color.pageBackground : .primary)
                    .background(
                        selected ? Color.primary : .clear,
                        in: RoundedRectangle(cornerRadius: 19, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: selected)
                .id(index)
                .accessibilityLabel(date.formatted(.dateTime.month().day().weekday(.wide)))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(5)
        .background(Color.tileBackground, in: .rect(cornerRadius: 23))
    }
    private func update(refresh: Bool = false) async {
        let id = UUID()
        request = id
        guard let target = season else {
            fetching = false
            let retry = app.discovery.issue([.calendar]) != nil
            await app.discovery.load([.calendar], refresh: refresh || retry)
            return
        }
        if loaded != target {
            quarterly = []
            limited = false
        }
        fetching = true
        failure = nil
        defer {
            if id == request { fetching = false }
        }
        do {
            let result = try await Bangumi.shared.search(.init(season: target, sort: .heat), limit: 100)
            try Task.checkCancellation()
            guard id == request, season == target else { return }
            loaded = target
            quarterly = result.items.unique()
            limited = result.limited
        } catch {
            guard !Task.isCancelled, id == request, season == target else { return }
            failure = readableError(error)
        }
    }
}
