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
                    BundledRuleDetail(pick: pick)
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
                let state = existing.enabled ? "已安装" : "已停用"
                let label = existing.rule == rule ? state : "同名规则" + state
                Label(label, systemImage: existing.enabled ? "checkmark.circle" : "pause.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityLabel(rule.name + " " + label)
                    .accessibilityIdentifier("pickState-" + pick.id)
            } else {
                Button("安装") {
                    do { try store.installPicks([pick]) } catch { self.error = readableError(error) }
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(store.loadError != nil)
                .accessibilityLabel("安装 " + rule.name)
                .accessibilityHint("只添加并启用这一条规则")
                .accessibilityIdentifier("pickInstall-" + pick.id)
            }
        }
    }
}
#endif

struct BundledRuleDetail: View {
    let pick: BundledRulePick

    var body: some View {
        List {
            Section {
                LabeledContent("版本", value: pick.rule.version)
                LabeledContent("目标站点", value: pick.rule.targets.joined(separator: "、"))
                LabeledContent("搜索与分集", value: pick.rule.mode)
                if let origin = pick.origin {
                    Link("GitHub · " + pick.upstream, destination: origin)
                }
                LabeledContent("许可", value: "MIT")
            } header: {
                Text("规则信息")
            } footer: {
                Text("第三方社区规则。请只使用有权访问的来源。安装后可在“视频源规则”停用或移除。")
            }
            Section {
                DisclosureGroup("查看 JSON") {
                    Text(pick.rule.json).font(.footnote.monospaced()).textSelection(.enabled)
                }
            }
        }.navigationTitle(pick.rule.name)
    }
}
