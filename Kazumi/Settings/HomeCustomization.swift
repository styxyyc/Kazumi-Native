import SwiftUI

enum HomeShelf: String, CaseIterable, Identifiable, Sendable {
    case resume, showcase, recent, today, following, season, suggestions, local, popular, favorites, ranking
    case latest

    var id: String { rawValue }
    var title: String {
        switch self {
        case .resume: "继续观看"
        case .showcase: "精选推荐"
        case .recent: "追番新集"
        case .today: "今日放送"
        case .following: "正在追番"
        case .season: "当季新番"
        case .suggestions: "根据喜爱推荐"
        case .local: "本地视频"
        case .popular: "热门动画"
        case .favorites: "我的喜爱"
        case .ranking: "高分佳作"
        case .latest: "最新动画"
        }
    }
    var usesCatalog: Bool { !catalogParts.isEmpty }
    var catalogParts: Set<DiscoveryPart> {
        switch self {
        case .showcase, .suggestions: [.trends, .season]
        case .today: [.calendar]
        case .season: [.season]
        case .popular: [.trends]
        case .ranking: [.ranking]
        case .latest: [.latest]
        default: []
        }
    }

    static func catalogParts(for visible: [HomeShelf], hasFavorites: Bool) -> Set<DiscoveryPart> {
        visible.reduce(into: Set<DiscoveryPart>()) { result, shelf in
            if shelf != .suggestions || hasFavorites { result.formUnion(shelf.catalogParts) }
        }
    }
}

@MainActor @Observable
final class HomePreferences {
    private struct Saved: Codable {
        let order: [String]
        let hidden: [String]
    }
    private(set) var order = HomeShelf.allCases
    private(set) var hidden = Set<HomeShelf>()
    private(set) var batch: Int
    @ObservationIgnored private var lastRotation: Date?
    var visible: [HomeShelf] { order.filter { !hidden.contains($0) } }
    var customized: Bool { !hidden.isEmpty || order != HomeShelf.allCases }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key: String

    init(defaults: UserDefaults = .kazumi, key: String = "home.v1") {
        self.defaults = defaults
        self.key = key
        batch = max(0, defaults.integer(forKey: key + ".batch"))
        guard let data = defaults.data(forKey: self.key),
            let saved = try? JSONDecoder().decode(Saved.self, from: data)
        else { return }
        var inserted = Set<HomeShelf>()
        order = (saved.order.compactMap(HomeShelf.init(rawValue:)) + HomeShelf.allCases)
            .filter { inserted.insert($0).inserted }
        hidden = Set(saved.hidden.compactMap(HomeShelf.init(rawValue:)))
        // Preserve a local-only home when upgrading a layout saved before the feed existed.
        if !saved.order.contains(HomeShelf.latest.rawValue),
            !visible.contains(where: { $0 != .latest && $0.usesCatalog && $0 != .suggestions }) {
            hidden.insert(.latest)
        }
    }

    /// A new process starts with the next batch. Short trips into a detail
    /// page, another tab or the background preserve the current selection.
    func rotateIfNeeded(at now: Date = Date(), force: Bool = false) {
        if !force, let lastRotation, Calendar.current.isDate(lastRotation, inSameDayAs: now),
            (0..<1800).contains(now.timeIntervalSince(lastRotation))
        {
            return
        }
        lastRotation = now
        batch = batch == Int.max ? 0 : batch + 1
        defaults.set(batch, forKey: key + ".batch")
    }

    func setVisible(_ visible: Bool, for row: HomeShelf) {
        if visible { hidden.remove(row) } else { hidden.insert(row) }
        save()
    }
    func move(from indices: IndexSet, to target: Int) {
        guard !indices.isEmpty, indices.allSatisfy(order.indices.contains),
            (0...order.count).contains(target)
        else { return }
        order.move(fromOffsets: indices, toOffset: target)
        save()
    }

    /// AppKit reports an insertion gap in the original table, including the gap after its final row.
    @discardableResult
    func move(_ item: HomeShelf, toGap gap: Int) -> Bool {
        guard let index = order.firstIndex(of: item), (0...order.count).contains(gap),
              gap != index, gap != index + 1 else { return false }
        move(from: IndexSet(integer: index), to: gap)
        return true
    }
    func reset() {
        hidden.removeAll()
        order = HomeShelf.allCases
        defaults.removeObject(forKey: key)
    }
    private func save() {
        let settings = Saved(order: order.map(\.rawValue), hidden: hidden.map(\.rawValue).sorted())
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: key) }
    }
}

struct HomeCustomization: View {
    @Environment(AppModel.self) private var app
    @State private var confirm = false

    var body: some View {
        let preferences = app.home
        #if os(macOS)
        VStack(alignment: .leading, spacing: 12) {
            Label("拖动左侧手柄或栏目名称排序，勾选要显示的栏目。", systemImage: "arrow.up.arrow.down")
                .foregroundStyle(.secondary)
            MacHomeOrderTable(preferences: preferences, rows: preferences.order, hidden: preferences.hidden)
                .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
                .clipShape(.rect(cornerRadius: 10))
            Text("空栏目会自动隐藏。“最新动画”放在最后时会自动向下加载，移到前面时可点标题继续浏览。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("显示 \(preferences.visible.count) 个栏目").foregroundStyle(.secondary)
                Spacer()
                Button("恢复默认布局") { confirm = true }
                    .disabled(!preferences.customized)
                    .accessibilityIdentifier("resetHome")
                    .confirmationDialog("恢复全部栏目和默认顺序？", isPresented: $confirm, titleVisibility: .visible) {
                        Button("恢复全部栏目") { preferences.reset() }
                        Button("取消", role: .cancel) {}
                    }
            }
        }
        .padding(20)
        .navigationTitle("自定义首页")
        #else
        List {
            Section {
                ForEach(preferences.order) { item in
                    let visible = !preferences.hidden.contains(item)
                    Button {
                        preferences.setVisible(!visible, for: item)
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: visible ? "checkmark.circle.fill" : "circle")
                                .font(.title2)
                                .foregroundStyle(visible ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                                .accessibilityHidden(true)
                            Text(item.title)
                                .multilineTextAlignment(.leading)
                                .foregroundStyle(visible ? .primary : .secondary)
                            Spacer()
                        }
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityValue(visible ? "显示" : "隐藏")
                    .accessibilityHint(visible ? "轻点以隐藏该栏目" : "轻点以显示该栏目")
                    .accessibilityIdentifier("homeRow-" + item.rawValue)
                }
                .onMove(perform: preferences.move)
            } header: {
                Text("轻点显示或隐藏，拖动右侧调整顺序")
            } footer: {
                Text("点首页的“换一批”可更换精选和公开片单，点栏目标题可查看完整排序。空栏目会自动隐藏。追番新集只显示已缓存的近 14 天放送信息。喜爱推荐在本机计算。")
            }
            Section {
                Button("恢复默认布局") { confirm = true }
                    .disabled(!preferences.customized)
                    .accessibilityIdentifier("resetHome")
                    .confirmationDialog("恢复全部栏目和默认顺序？", isPresented: $confirm, titleVisibility: .visible) {
                        Button("恢复全部栏目") { preferences.reset() }
                        Button("取消", role: .cancel) {}
                    }
            }
        }
        #if os(iOS)
        .environment(\.editMode, .constant(.active))
        #endif
        .navigationTitle("自定义首页")
        .inlineTitle()
        #endif
    }
}
