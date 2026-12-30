import KazumiCore
import SwiftUI

#if os(iOS)
struct BundledRulesLabel: View {
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("随附规则")
                Text("可离线查看和安装").font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "tray.full")
        }
    }
}

struct BundledRulesList: View {
    let installer: CatalogInstaller
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var fontSize
    @State private var selected: String?
    @State private var error: String?
    private static let loaded = Result { try BundledRulePick.load() }
    private var store: RuleStore { app.ruleStore }

    var body: some View {
        switch Self.loaded {
        case .failure:
            ContentUnavailableView(
                "无法读取随附规则", systemImage: "exclamationmark.triangle",
                description: Text("请返回选择规则仓库，或重新安装完整应用。"))
        case .success(let picks):
            List {
                Section {
                    Text("点按“安装”只添加并启用所选规则，已有规则保持不变。")
                    Text("搜索、获取分集和在线播放需要联网。搜索时会向参与匹配的站点发送公开番名。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let problem = store.loadError {
                        Text(problem).foregroundStyle(.red)
                    }
                }
                Section("点按名称查看来源与域名") {
                    ForEach(picks) { pick in
                        row(pick)
                    }
                }
            }
            .navigationTitle("随附规则")
            .inlineTitle()
            .navigationDestination(item: $selected) { id in
                if let pick = picks.first(where: { $0.id == id }) {
                    BundledRuleDetail(pick: pick, installer: installer)
                }
            }
            .statusMessage($error)
        }
    }

    private func row(_ pick: BundledRulePick) -> some View {
        let rule = pick.rule
        let layout =
            fontSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button { selected = pick.id } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(rule.name).font(.headline)
                    Text(rule.base.host() ?? "").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看规则来源、版本与目标域名")
            .accessibilityIdentifier("pickInfo-" + pick.id)
            if let existing = store.rules.first(where: { $0.id == pick.id }) {
                BundledRuleStatus(pick: pick, existing: existing)
            } else {
                Button("安装") {
                    do { try store.installPicks([pick]) } catch { self.error = readableError(error) }
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(store.loadError != nil || installer.busy)
                .accessibilityLabel("安装 " + rule.name)
                .accessibilityHint("只添加并启用这一条规则")
                .accessibilityIdentifier("pickInstall-" + pick.id)
            }
        }
    }
}
#endif

private struct BundledRuleStatus: View {
    let pick: BundledRulePick
    let existing: InstalledRule

    var body: some View {
        let state = existing.enabled ? "已安装" : "已停用"
        let label = existing.rule == pick.rule ? state : "同名规则" + state
        Label(label, systemImage: existing.enabled ? "checkmark.circle" : "pause.circle")
            .font(.subheadline).foregroundStyle(.secondary)
            .accessibilityLabel(pick.rule.name + " " + label)
            .accessibilityIdentifier("pickState-" + pick.id)
    }
}

struct BundledRuleDetail: View {
    let pick: BundledRulePick
    #if os(iOS)
    let installer: CatalogInstaller
    #endif
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var probe = BundledRuleProbe()
    @State private var error: String?

    private var installing: Bool {
        #if os(macOS)
        app.ruleSetup.busy || app.ruleSetup.catalog.busy
        #else
        installer.busy
        #endif
    }

    private func install() {
        do {
            #if os(macOS)
            let added = try app.ruleSetup.installPicks([pick], store: app.ruleStore)
            #else
            guard !installer.busy else { return }
            let added = try app.ruleStore.installPicks([pick])
            #endif
            if added > 0 { dismiss() }
        } catch { self.error = readableError(error) }
    }

    private var unavailableReason: String? {
        if app.discovery.offline { return "当前离线，联网后可检测。" }
        if app.network.route == .invalid { return "指定代理无效，请先检查公开内容代理设置。" }
        return nil
    }

    var body: some View {
        let site = pick.rule.targets.joined(separator: "、")
        List {
            Section {
                LabeledContent("版本", value: pick.rule.version)
                LabeledContent("目标站点", value: site)
                LabeledContent("搜索与分集", value: pick.rule.mode)
                if let origin = pick.origin {
                    Link("GitHub · " + pick.upstream, destination: origin)
                }
                LabeledContent("许可", value: "MIT")
                if let problem = app.ruleStore.loadError {
                    Text(problem).foregroundStyle(.red)
                } else if let existing = app.ruleStore.rules.first(where: { $0.id == pick.id }) {
                    BundledRuleStatus(pick: pick, existing: existing)
                } else if installing {
                    Text("正在安装其他规则，请稍候。").foregroundStyle(.secondary)
                } else {
                    Button("仅安装并启用 " + pick.rule.name, systemImage: "plus.circle", action: install)
                        .accessibilityHint("可离线安装，完成后返回随附规则列表")
                        .accessibilityIdentifier("pickDetailInstall-" + pick.id)
                }
            } header: {
                Text("规则信息")
            } footer: {
                Text("第三方社区规则。请只使用有权访问的来源。安装后可在“视频源规则”停用或移除。")
            }
            Section {
                Text("仅用随附规则在 \(site) 搜索示例词“\(BundledRuleProbe.keyword)”。只有一部同名作品时，才读取一次分集列表，核对第 1 集。")
                    .accessibilityIdentifier("pickCheckScope-" + pick.id)
                LabeledContent("公开内容代理", value: app.network.label)
                    .accessibilityIdentifier("pickCheckRoute-" + pick.id)
                Button(probe.busy ? "取消检测" : "检测这条规则", systemImage: probe.busy ? "stop.circle" : "network") {
                    if probe.busy {
                        probe.stop()
                    } else if unavailableReason == nil {
                        probe.start([pick])
                    }
                }
                .disabled(!probe.busy && unavailableReason != nil)
                .accessibilityIdentifier("pickCheck-" + pick.id)
                if let unavailableReason {
                    Text(unavailableReason).foregroundStyle(.secondary)
                } else if let result = probe.results[pick.id] {
                    LabeledContent("示例结果", value: result.rawValue)
                        .accessibilityIdentifier("pickCheckResult-" + pick.id)
                }
            } header: {
                Text("单条检测（可选）")
            } footer: {
                Text("无需检测即可离线安装。检测不请求视频，列表中有第 1 集也不保证能播放。")
            }
            Section {
                DisclosureGroup("查看 JSON") {
                    Text(pick.rule.json).font(.footnote.monospaced()).textSelection(.enabled)
                }
            }
        }
        .navigationTitle(pick.rule.name)
        .statusMessage($error)
        .onChange(of: pick.id) { _, _ in probe.reset() }
        .onChange(of: app.discovery.epoch) { _, _ in probe.reset() }
        .onChange(of: app.discovery.offline) { _, _ in probe.reset() }
        .onDisappear { probe.reset() }
    }
}
