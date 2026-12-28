import KazumiCore
import SwiftUI

struct RuleCatalogPage: View {
    var returnToSource = false
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @AppStorage("ruleRepository") private var source = ""
    @State private var repository: (any RuleCatalogProviding)?
    @State private var index: [CatalogRule] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var query = ""
    @State private var config = false
    @State private var address = ""
    @State private var error: String?
    @State private var revision = UUID()
    private var installer: CatalogInstaller { app.ruleSetup.catalog }
    @State private var ownedPlan: UUID?
    @State private var confirmation: CatalogPlan?
    @State private var selected: CatalogRule?
    @State private var ticket = UUID()
    @State private var invalidCount = 0

    private var filtered: [CatalogRule] {
        query.trimmed.isEmpty ? index : index.filter { $0.name.localizedCaseInsensitiveContains(query.trimmed) }
    }
    private var store: RuleStore { app.ruleStore }
    private var repositoryName: String {
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if CatalogFixture.active { return "本机测试仓库" }
        #endif
        return source.isEmpty ? "KazumiRules" : URL(string: source)?.host() ?? "自定义"
    }

    var body: some View {
        List {
            Section {
                Button {
                    address = source
                    config = true
                } label: {
                    LabeledContent("仓库地址", value: repositoryName)
                }.disabled(installer.busy)
                if !loading, let repository, !index.isEmpty {
                    batchControls(repository)
                }
            } footer: {
                if let problem = store.loadError {
                    Text(problem + " 请返回规则管理处理。").foregroundStyle(.red)
                } else if let active = installer.active, !active.single {
                    Text("退出仓库会结束下载。已保存的规则会保留。")
                } else {
                    Text("点名称可查看域名、版本与 JSON。只安装可信且有使用权限的规则，启用后搜索词会发送给对应站点。")
                }
            }

            if loading {
                ProgressView("正在获取索引")
            } else if let loadError {
                Text(loadError).foregroundStyle(.secondary)
                Button("重试") { revision = UUID() }
            } else if let repository {
                if let result = installer.result, result.displaySummary {
                    report(result, repository: repository)
                }
                if invalidCount > 0 {
                    Label("索引有 \(invalidCount) 项无效或版本冲突，已跳过。", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                let rows = filtered
                Section(query.trimmed.isEmpty ? "可用规则 · \(rows.count)" : "搜索结果 · \(rows.count)") {
                    if rows.isEmpty {
                        Text(index.isEmpty ? "仓库暂无可用规则" : "没有匹配的规则").foregroundStyle(.secondary)
                    }
                    ForEach(rows) { item in
                        CatalogRow(
                            item: item, existing: store.rules.first { $0.id == item.id }, installer: installer,
                            show: { selected = item },
                            apply: { kind in
                                let plan = CatalogPlan(
                                    kind, from: [item], base: repository.base, installed: store.rules, single: true)
                                start(plan, repository: repository)
                            }
                        )
                        .disabled(store.loadError != nil)
                    }
                }
            }
        }
        .disabled(app.ruleSetup.busy)
        .searchable(text: $query, prompt: "搜索规则名称")
        .navigationTitle("规则仓库")
        .inlineTitle()
        .navigationDestination(item: $selected) { item in
            if let repository { CatalogInstall(item: item, repository: repository) }
        }
        .task(id: revision) { if repository == nil || loading { await load() } }
        .refreshable { await load() }
        .onChange(of: installer.busy) { _, busy in
            if !busy && repository == nil && loading { revision = UUID() }
        }
        .onDisappear {
            if let ownedPlan, installer.active?.id == ownedPlan { installer.cancel() }
        }
        .toolbar {
            if installer.busy {
                ToolbarItem(placement: .appAction) {
                    Button("取消") { installer.cancel() }
                        .disabled(installer.cancelling).accessibilityIdentifier("cancelCatalog")
                }
            } else if returnToSource && !store.enabled.isEmpty {
                ToolbarItem(placement: .appAction) {
                    Button("返回选源") { dismiss() }
                        .accessibilityIdentifier("catalogReturnToSource")
                }
            }
        }
        .alert("仓库根地址", isPresented: $config) {
            TextField("留空使用官方仓库", text: $address).autocorrectionDisabled().preserveCase()
                .inputKeyboard(.url)
            Button("取消", role: .cancel) {}
            Button("保存") {
                do {
                    _ = try RuleRepository(address)
                    source = address.trimmed
                    repository = nil
                    index = []
                    revision = UUID()
                } catch { self.error = readableError(error) }
            }
        } message: {
            Text("输入提供 index.json 的 HTTPS 目录。")
        }
        .alert(
            "确认仓库来源", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            presenting: confirmation
        ) { plan in
            Button("取消", role: .cancel) {}
            Button("确认" + plan.kind.rawValue) {
                if let repository { start(plan, repository: repository) }
            }
        } message: { plan in
            Text(
                "将从 \(plan.base.absoluteString) \(plan.kind.rawValue) \(plan.items.count) 条规则。\n\n仅下载并校验规则文件。新规则可用时将启用，更新若改变目标域名会暂停使用。"
            )
        }
        .statusMessage($error)
    }

    @ViewBuilder
    private func batchControls(_ repository: any RuleCatalogProviding) -> some View {
        if let plan = installer.active, !plan.single {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(installer.cancelling ? "正在取消" : "正在" + plan.kind.rawValue)
                    Spacer()
                    Text("\(installer.processed) / \(plan.items.count)")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                ProgressView(value: Double(installer.processed), total: Double(plan.items.count))
            }.accessibilityElement(children: .combine).accessibilityIdentifier("catalogProgress")
        } else if query.trimmed.isEmpty {
            let add = CatalogPlan(.install, from: index, base: repository.base, installed: store.rules)
            let update = CatalogPlan(.update, from: index, base: repository.base, installed: store.rules)
            if !update.items.isEmpty {
                batchButton("一键更新全部", symbol: "arrow.triangle.2.circlepath", id: "catalogUpdateAll", plan: update)
            }
            if !add.items.isEmpty {
                batchButton("一键安装全部", symbol: "arrow.down.circle", id: "catalogInstallAll", plan: add)
            }
            if update.items.isEmpty && add.items.isEmpty {
                Label("已全部安装，暂无更新", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    .accessibilityIdentifier("catalogComplete")
            }
        }
    }

    private func batchButton(_ title: String, symbol: String, id: String, plan: CatalogPlan) -> some View {
        Button {
            confirmation = plan
        } label: {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Text("\(plan.items.count) 条").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier(id)
        .disabled(store.loadError != nil || installer.busy)
    }

    @ViewBuilder
    private func report(_ result: CatalogResult, repository: any RuleCatalogProviding) -> some View {
        Section {
            if result.remaining > 0 {
                Text("已取消，保留已安装的规则").font(.subheadline.weight(.medium))
            }
            Label(
                result.summary,
                systemImage: result.failed.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle"
            )
            .font(.subheadline).accessibilityIdentifier("catalogResult")
            if !result.paused.isEmpty {
                Text("其中 \(result.paused.count) 条保持停用。请在规则详情中核对域名和兼容性后再启用。")
                    .font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("catalogPaused")
            }
            if !result.failed.isEmpty {
                Button("重试失败项", systemImage: "arrow.clockwise") {
                    let retry = index.filter { result.failed[$0.id] != nil }
                    let plan = CatalogPlan(.retry, from: retry, base: repository.base, installed: store.rules)
                    if plan.items.isEmpty { installer.clearResult() } else { start(plan, repository: repository) }
                }.accessibilityIdentifier("catalogRetry")
            }
        }
    }

    private func start(_ plan: CatalogPlan, repository: any RuleCatalogProviding) {
        guard store.loadError == nil, !loading, !app.ruleSetup.busy else { return }
        if installer.run(plan, repository: repository, store: store) != nil {
            ownedPlan = plan.id
        }
    }

    private func load() async {
        guard !installer.busy, confirmation == nil else { return }
        let request = UUID()
        ticket = request
        loadError = nil
        loading = true
        defer { if ticket == request { loading = false } }
        installer.clearResult()
        do {
            let provider: any RuleCatalogProviding
            #if DEBUG && (targetEnvironment(simulator) || os(macOS))
            if CatalogFixture.active { provider = CatalogFixture() } else { provider = try RuleRepository(source) }
            #else
            provider = try RuleRepository(source)
            #endif
            let snapshot = try await provider.catalog()
            guard !Task.isCancelled, ticket == request else { return }
            repository = provider
            index = snapshot.rules
            invalidCount = snapshot.invalidCount
        } catch {
            guard !Task.isCancelled, ticket == request else { return }
            repository = nil
            index = []
            loadError = readableError(error)
        }
    }
}

private struct CatalogRow: View {
    @Environment(\.dynamicTypeSize) private var fontSize
    let item: CatalogRule
    let existing: InstalledRule?
    let installer: CatalogInstaller
    let show: () -> Void
    let apply: (CatalogPlan.Kind) -> Void

    private var canUpdate: Bool { existing.map { item.newer(than: $0.rule.version) } ?? false }
    private var pending: Bool { installer.downloading.contains(item.id) }
    private var failure: String? { installer.result?.failed[item.id] }
    private var version: String {
        if let existing, canUpdate { return "v" + existing.rule.version + " → v" + item.version }
        if let existing { return "v" + existing.rule.version + (existing.enabled ? "" : " · 停用") }
        return "v" + item.version
    }

    var body: some View {
        let layout =
            fontSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Button(action: show) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(item.name).font(.headline).lineLimit(2)
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                    }
                    Text(version + (item.antiCrawlerEnabled == true ? " · 可能要求网站验证" : ""))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    if let failure { Text(failure).font(.caption).foregroundStyle(.red) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看目标域名、规则内容和离线测试")
            .accessibilityIdentifier("catalogInfo-\(item.id)")
            .disabled(installer.busy)
            .foregroundStyle(.primary)

            if pending {
                ProgressView().accessibilityLabel("正在下载 " + item.name).frame(minWidth: 70, minHeight: 44)
            } else if existing != nil && !canUpdate {
                Text("已安装").font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityLabel(item.name + " 已安装")
                    .accessibilityIdentifier("installed-\(item.id)")
            } else {
                let kind: CatalogPlan.Kind = canUpdate ? .update : .install
                Button {
                    apply(kind)
                } label: {
                    Text(failure == nil ? kind.rawValue : "重试").font(.system(size: 13, weight: .semibold))
                        .frame(minWidth: 50, minHeight: 24).contentShape(Rectangle())
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .disabled(installer.busy)
                .help("只" + kind.rawValue + " " + item.name)
                .accessibilityLabel((failure == nil ? kind.rawValue : "重试") + " " + item.name)
                .accessibilityIdentifier("catalogApply-\(item.id)")
            }
        }.padding(.vertical, 2)
    }
}
