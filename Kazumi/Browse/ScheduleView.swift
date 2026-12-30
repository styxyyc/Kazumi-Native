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
    @State private var next: Int?
    @State private var offset = 0
    @State private var limited = false
    @State private var failure: String?
    @State private var filter: ScheduleFilter
    @State private var fetching = false
    @State private var revision = 0
    @State private var request = UUID()
    @State private var loaded: (season: Season, revision: Int)?
    private let labels = ["一", "二", "三", "四", "五", "六", "日"]
    private var days: [Int] { season == nil ? Array(1...7) : [] }

    init(watchingOnly: Bool = false) {
        _filter = State(initialValue: watchingOnly ? .watching : .all)
    }

    var body: some View {
        let inset: CGFloat = wideLayout ? 28 : 20
        let current = season != nil && loaded?.season == season
        let base = season == nil ? app.discovery.items.today(day) : (current ? quarterly : [])
        let shows = filter.apply(to: base, in: app.library)
        let partial = current && (next != nil || limited)
        let issue = season == nil ? app.discovery.issue([.calendar]) : (current && offset == 0 ? failure : nil)
        let loading = season == nil ? app.discovery.loading([.calendar]) : (!current || fetching)
        ScrollView {
            VStack(alignment: .leading, spacing: 23) {
                if season == nil { weekdays.padding(.horizontal, inset) }
                let stacked = typeSize.isAccessibilitySize
                let heading =
                    stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout())
                heading {
                    HStack(alignment: .firstTextBaseline) {
                        Text(season?.title ?? (day == BroadcastDay.today() ? "今日放送" : "周" + labels[day - 1] + "放送"))
                            .font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        Text(partial ? "已加载 \(base.count) 部" : "\(shows.count) 部")
                            .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    if !stacked { Spacer() }
                    Menu {
                        Picker("时间表筛选", selection: $filter) {
                            ForEach(ScheduleFilter.allCases, id: \.self) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label(filter.rawValue, systemImage: "line.3.horizontal.decrease.circle")
                            .labelStyle(.titleAndIcon).font(.subheadline.weight(.medium))
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("时间表筛选").accessibilityValue(filter.rawValue)
                    .accessibilityIdentifier("scheduleFilter")
                }.padding(.horizontal, inset)
                #if os(macOS)
                .columnSwipe($day, in: days)
                #endif
                if season == nil, let date = app.discovery.items.oldestStaleDate([.calendar]) {
                    Label(
                        "缓存时间表 · 更新于 \(date.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock"
                    )
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, inset)
                }
                if current && limited && !base.isEmpty {
                    Label("季度查询超时，暂按月份或放送日历列出部分作品。", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, inset)
                }
                if !base.isEmpty, !fetching, issue != nil {
                    Button("未能更新，点按重试", systemImage: "arrow.clockwise") { revision += 1 }
                        .font(.subheadline)
                }
                Group {
                    if loading && base.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                    } else if let error = issue, base.isEmpty {
                        LoadProblem(message: error) { revision += 1 }
                    } else if base.isEmpty {
                        ContentUnavailableView(
                            "暂无放送信息", systemImage: "calendar", description: Text("尝试其他日期或季度。"))
                    } else if shows.isEmpty {
                        ContentUnavailableView {
                            Label(
                                partial ? "已加载的作品中暂无匹配" : (filter == .watching ? "没有在看的作品" : "没有已收藏的作品"),
                                systemImage: "calendar")
                        } description: {
                            if partial {
                                Text(limited ? "可稍后刷新季度时间表。" : "继续加载可查找本季度的其他作品。")
                            } else {
                                Text(filter == .watching ? "可在作品详情里将追番状态设为“在看”。" : "可在作品详情里追番、标为喜爱或加入片单。")
                            }
                        } actions: {
                            Button("查看全部") { filter = .all }
                        }
                    } else if filter == .watching {
                        watching(shows)
                            .padding(.horizontal, inset)
                            .transaction(value: day) { $0.animation = nil }
                    } else {
                        PosterWall(shows: shows) { $0.date.nonEmpty }
                            .transaction(value: day) { $0.animation = nil }
                    }
                }
                #if os(macOS)
                .columnSwipe($day, in: days)
                #endif
                if current, let next {
                    pageFooter(next).padding(.horizontal, inset).frame(maxWidth: .infinity)
                }
            }.padding(.vertical, 12)
        }
        .id(season)
        #if os(iOS)
        .columnSwipe($day, in: days)
        #endif
        .onChange(of: app.discovery.epoch) { _, _ in
            if season != nil && (fetching || failure != nil) { revision += 1 }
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
                Button("放送提醒", systemImage: app.reminders.items.isEmpty ? "bell" : "bell.fill") {
                    app.sheet = .reminderList
                }.accessibilityIdentifier("scheduleReminders")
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
                .accessibilityIdentifier("scheduleSeason")
            }
        }
        .task(id: (season?.id ?? "now") + String(revision)) { await update() }
        .refreshable { await update(refresh: true) }
    }

    @ViewBuilder private func pageFooter(_ position: Int) -> some View {
        if fetching {
            ProgressView("正在加载")
        } else if let failure, offset > 0 {
            VStack(spacing: 8) {
                Text("下一页未加载。\(failure)").font(.footnote).foregroundStyle(.secondary)
                Button("重试", systemImage: "arrow.clockwise") { revision += 1 }.frame(minHeight: 44)
            }
        } else {
            Button("加载更多") {
                offset = position
                revision += 1
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("scheduleMore")
        }
    }

    private func watching(_ shows: [Show]) -> some View {
        let wide = wideLayout && !typeSize.isAccessibilitySize
        let column = GridItem(wide ? .adaptive(minimum: 340) : .flexible(), spacing: 26, alignment: .top)
        return LazyVGrid(columns: [column], alignment: .leading, spacing: 16) {
            ForEach(shows) { show in
                if let entry = app.library.entries[show.id] {
                    watchingRow(show, entry: entry)
                }
            }
        }
    }

    private func watchingRow(_ show: Show, entry: LibraryEntry) -> some View {
        let progress = entry.scheduleProgress
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            NavigationLink(value: Destination.show(show)) {
                HStack(spacing: 12) {
                    Poster(show: show, badge: false).frame(width: 62)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(show.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        Text(progress.text).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(show.title)，\(progress.text)")
            .accessibilityIdentifier("poster-\(show.id)")
            .contextMenu { ShowMenu(show: show) }
            if let episode = progress.resumeEpisode {
                Button {
                    app.play(show, episode: episode)
                } label: {
                    Label("续看", systemImage: "play.fill")
                        .labelStyle(.titleAndIcon).fixedSize().frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("继续观看\(show.title)，第 \(episode) 集")
                .accessibilityIdentifier("scheduleResume-\(show.id)")
            }
        }
    }

    private var weekdays: some View {
        ViewThatFits(in: .horizontal) {
            dayStrip
                #if os(macOS)
                .columnSwipe($day, in: days)
                #endif
            ScrollViewReader { proxy in
                ScrollView(.horizontal) { dayStrip }
                    .scrollIndicators(.hidden)
                    .onAppear { proxy.scrollTo(day, anchor: .center) }
                    .onChange(of: day) { _, selection in
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            proxy.scrollTo(selection, anchor: .center)
                        }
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
                    .padding(.top, 6).padding(.bottom, 12)
                    .frame(minWidth: typeSize.isAccessibilitySize ? 92 : 44, maxWidth: .infinity, minHeight: 68)
                    #if os(macOS)
                    .foregroundStyle(selected ? Color.pageBackground : .primary)
                    .background(
                        selected ? Color.primary : .clear,
                        in: RoundedRectangle(cornerRadius: 19, style: .continuous)
                    )
                    #else
                    .foregroundStyle(selected ? theme : Color.primary)
                    #endif
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id(index)
                .accessibilityIdentifier("broadcastDay-\(index)")
                .accessibilityLabel(date.formatted(.dateTime.month().day().weekday(.wide)))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .overlay(alignment: .bottom) {
            // Only the marker moves. It never participates in grid layout
            // or changes the material behind the old and new labels.
            GeometryReader { geometry in
                let stride = geometry.size.width / 7
                Capsule().fill(theme)
                    .frame(width: min(28, stride * 0.52), height: 3)
                    .frame(width: stride)
                    .offset(x: CGFloat(day - 1) * stride)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.21), value: day)
            }.frame(height: 3).padding(.bottom, 4)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .padding(5)
        .background(Color.tileBackground, in: .rect(cornerRadius: 23))
    }

    private func page(for target: Season, at position: Int) async throws -> (items: [Show], next: Int?, limited: Bool) {
        #if DEBUG && targetEnvironment(simulator)
        if PlaybackFixture.usesCatalogPages {
            let sample = app.discovery.items.today(day)
            guard sample.count >= 3 else { throw MediaError.unexpectedData }
            switch position {
            case 0: return ([sample[1], sample[2], sample[1]], 3, false)
            case 3: return ([sample[2], sample[0]], nil, false)
            default: throw MediaError.unexpectedData
            }
        }
        #endif
        let page = try await Bangumi.shared.search(.init(season: target, sort: .heat), offset: position, limit: 100)
        return (page.items, page.next, page.limited)
    }

    private func update(refresh: Bool = false) async {
        guard !Task.isCancelled else { return }
        if loaded?.season != season {
            loaded = nil
            quarterly = []
            limited = false
            next = nil
            offset = 0
            failure = nil
        }
        guard let target = season else {
            request = UUID()
            fetching = false
            let retry = app.discovery.issue([.calendar]) != nil
            await app.discovery.load([.calendar], refresh: refresh || retry)
            return
        }
        // A navigation pop should not replace the pages or replay a failed request.
        if !refresh && loaded?.revision == revision { return }
        if refresh { offset = 0 }
        let id = UUID()
        let position = offset
        let version = revision
        request = id
        fetching = true
        failure = nil
        defer {
            if id == request { fetching = false }
        }
        do {
            let result = try await page(for: target, at: position)
            try Task.checkCancellation()
            guard id == request, season == target, revision == version else { return }
            quarterly = (position == 0 ? result.items : quarterly + result.items).unique()
            next = result.limited ? nil : result.next
            limited = result.limited
        } catch {
            guard id == request, season == target, revision == version else { return }
            if Task.isCancelled {
                guard !quarterly.isEmpty else { return }
            } else {
                failure = readableError(error)
            }
        }
        loaded = (target, version)
    }
}
