import KazumiCore
import SwiftUI

/// Kept above both lists so an unreachable online repository never blocks local installation.
struct MacRuleBrowser: View {
    var returnToSource = false
    @Environment(AppModel.self) private var app
    @State private var online = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("规则来源", selection: $online) {
                Text("随附规则").tag(false)
                Text("当前仓库").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 320)
            .padding(.horizontal).padding(.vertical, 12)
            .disabled(app.ruleSetup.catalog.busy)
            .accessibilityIdentifier("macRuleSource")
            Divider()
            if online {
                RuleCatalogPage(returnToSource: returnToSource)
            } else {
                MacRulePickList(returnToSource: returnToSource)
            }
        }
        .columnSwipe($online, in: app.ruleSetup.catalog.busy ? [] : [false, true])
        .navigationTitle("逐条安装")
    }
}

private struct MacRulePickList: View {
    let returnToSource: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var probe = MacRuleProbe()
    @State private var selected: String?
    @State private var error: String?
    private static let loaded = Result { try MacRulePick.load() }
    private var store: RuleStore { app.ruleStore }
    private var locked: Bool { store.loadError != nil || app.ruleSetup.busy || app.ruleSetup.catalog.busy }

    var body: some View {
        switch Self.loaded {
        case .failure:
            ContentUnavailableView(
                "无法读取随附规则", systemImage: "exclamationmark.triangle",
                description: Text("请切换至当前仓库，或重新安装完整应用。"))
        case .success(let picks):
            let remaining = picks.filter { item in !store.rules.contains { $0.id == item.id } }
            List {
                Section {
                    HStack(spacing: 10) {
                        Button {
                            if probe.busy { probe.stop() } else { probe.start(picks) }
                        } label: {
                            Label(
                                probe.busy ? "取消检测" : "检测当前网络",
                                systemImage: probe.busy ? "stop.circle" : "network")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("macCheckPicks")
                        .disabled(!probe.busy && (app.discovery.offline || app.network.route == .invalid))
                        Spacer(minLength: 4)
                        if remaining.isEmpty {
                            Label("均已添加", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                        } else {
                            Button("安装全部随附规则（\(remaining.count)）") { install(remaining) }
                                .buttonStyle(.bordered).disabled(locked)
                                .accessibilityIdentifier("macInstallPicks")
                        }
                    }.padding(.vertical, 6)
                } footer: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("随附规则可离线安装。点“安装”只添加并启用这一条，已装规则及开关保持不变。")
                        Text("按公开内容代理设置（\(app.network.label)）在下列站点搜索示例词“\(MacRuleProbe.keyword)”。各站只查唯一同名作品的分集列表，核对第 1 集，不测试播放。")
                        if app.network.route == .invalid {
                            Text("指定代理配置无效，请先检查网络设置。").foregroundStyle(.red)
                        } else if app.discovery.offline {
                            Text("当前离线，仍可查看和安装随附规则。")
                        }
                        if let message = store.loadError {
                            Text(message).foregroundStyle(.red)
                        } else if locked {
                            Text("正在安装其他规则，请稍候。")
                        }
                    }.font(.system(size: 12))
                }
                Section("随附规则") {
                    ForEach(picks) { pick in
                        MacRulePickRow(
                            pick: pick, existing: store.rules.first { $0.id == pick.id },
                            outcome: probe.results[pick.id], locked: locked,
                            show: { selected = pick.id }, install: { install([pick]) })
                    }
                }
            }
            .onChange(of: app.discovery.epoch) { _, _ in probe.reset() }
            .onChange(of: app.discovery.offline) { _, _ in probe.reset() }
            .onDisappear { probe.reset() }
            .navigationDestination(item: $selected) { id in
                if let pick = picks.first(where: { $0.id == id }) {
                    BundledRuleDetail(pick: pick)
                }
            }
            .statusMessage($error)
            .toolbar {
                if returnToSource && !store.enabled.isEmpty {
                    ToolbarItem(placement: .appAction) {
                        Button("返回选源") { dismiss() }.accessibilityIdentifier("catalogReturnToSource")
                    }
                }
            }
        }
    }

    private func install(_ chosen: [MacRulePick]) {
        do { try app.ruleSetup.installPicks(chosen, store: store) } catch { self.error = readableError(error) }
    }
}

struct MacRulePickRow: View {
    let pick: MacRulePick
    let existing: InstalledRule?
    let outcome: MacRuleProbe.Outcome?
    let locked: Bool
    let show: () -> Void
    let install: () -> Void

    var body: some View {
        let rule = pick.rule
        HStack(spacing: 12) {
            Button(action: show) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(rule.name).font(.system(size: 14, weight: .semibold))
                        Text("v" + rule.version).font(.system(size: 12)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    }
                    Text(rule.base.host() ?? "").font(.system(size: 12)).foregroundStyle(.secondary)
                    if let outcome {
                        Label(
                            outcome.rawValue,
                            systemImage: outcome == .episodes
                                ? "checkmark.circle" : outcome == .checking ? "clock" : "info.circle"
                        )
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(outcome == .episodes ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("查看域名、规则内容与 GitHub 来源")
            .accessibilityIdentifier("pickInfo-" + pick.id)
            if let existing {
                let label = existing.rule != rule ? "保留同名规则" : existing.enabled ? "已安装" : "已停用"
                Label(label, systemImage: existing.enabled ? "checkmark.circle" : "pause.circle")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .accessibilityLabel(rule.name + " " + label)
                    .accessibilityIdentifier("pickState-" + pick.id)
            } else {
                Button(action: install) {
                    Text("安装").font(.system(size: 13, weight: .semibold))
                        .frame(minWidth: 50, minHeight: 24).contentShape(Rectangle())
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).disabled(locked)
                .help("只安装 " + rule.name).accessibilityLabel("安装 " + rule.name)
                .accessibilityIdentifier("pickInstall-" + pick.id)
            }
        }
        .padding(.vertical, 5)
    }
}
