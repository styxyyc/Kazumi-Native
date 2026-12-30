import KazumiCore
import SwiftUI

struct RuleCatalogPage: View {
    var returnToSource = false
    var setupRequest: PlayRequest? = nil
    #if os(iOS)
    @State var showingPicks = false
    #endif
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @AppStorage("ruleRepository") private var source = ""
    @State private var forceRefresh = false
    @State private var indexStatus: String?
    @State private var repository: (any RuleCatalogProviding)?
    @State private var index: [CatalogRule] = []
    @State private var loading = true
    @State private var loadError: (message: String, reason: NetworkFailure)?
    @State private var query = ""
    @State private var config = false
    @State private var error: String?
    @State private var revision = UUID()
    #if os(macOS)
    private var installer: CatalogInstaller { app.ruleSetup.catalog }
    #else
    @State private var installer = CatalogInstaller()
    #endif
    @State private var ownedPlan: UUID?
    @State private var confirmation: CatalogPlan?
    @State private var selected: CatalogRule?
    @State private var ticket = UUID()
    @State private var invalidCount = 0

    private var filtered: [CatalogRule] {
        query.trimmed.isEmpty ? index : index.filter { $0.name.localizedCaseInsensitiveContains(query.trimmed) }
    }
    private var store: RuleStore { app.ruleStore }
    private var usesDefault: Bool {
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if CatalogFixture.active { return false }
        #endif
        return source.trimmed.isEmpty || source.trimmed == RuleRepository.official
    }
    private var repositoryName: String {
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if CatalogFixture.active { return "本机测试仓库" }
        #endif
        return store.bookmarks.label(store.bookmarks.origin(for: source))
    }

    var body: some View {
        Group {
            #if os(iOS)
            if showingPicks {
                BundledRulesList()
            } else {
                catalog
            }
            #else
            catalog
            #endif
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let setupRequest, !installer.busy {
                SourceSetupPlayback(request: setupRequest, inCatalog: true)
            }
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
    }

    private var catalog: some View {
        List {
            Section {
                Button { config = true } label: {
                    LabeledContent("当前仓库", value: repositoryName)
                }
                .disabled(installer.busy || confirmation != nil)
                .accessibilityHint("选择或管理规则仓库")
                if usesDefault {
                    RuleSourceMenu(compact: true)
                        .disabled(installer.busy || confirmation != nil)
                    Text(
                        app.network.ruleMode == .automatic
                            ? "自动在 GitHub Raw、GitCode、jsDelivr、gh-proxy 和 ghfast 中选择。安装前请核对来源和版本。"
                            : "只访问所选入口。请先核对规则版本与目标域名。"
                    )
                    .font(.footnote).foregroundStyle(.secondary)
                    if let indexStatus { Text(indexStatus).font(.footnote).foregroundStyle(.secondary) }
                    if !loading && repository != nil {
                        Button("刷新规则索引") { reloadIndex() }.disabled(installer.busy)
                    }
                }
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
                Text(loadError.message).foregroundStyle(.secondary)
                Button("重试") { reloadIndex() }
                if !app.discovery.offline, loadError.reason.offersProxySettings(for: app.network.route) {
                    CatalogProxyRecoveryLink()
                        .disabled(installer.busy || confirmation != nil)
                }
                #if os(iOS)
                Button { showingPicks = true } label: { BundledRulesLabel() }
                    .accessibilityIdentifier("browseBundledRules")
                #endif
            } else if let repository {
                if let result = installer.result, result.displaySummary {
                    report(result, repository: repository)
                }
                if invalidCount > 0 {
                    Label("索引有 \(invalidCount) 项无效或版本冲突，已跳过。", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                let rows = filtered
                let origin = RuleOrigin(repository: repository.base)
                Section(query.trimmed.isEmpty ? "可用规则 · \(rows.count)" : "搜索结果 · \(rows.count)") {
                    if rows.isEmpty {
                        Text(index.isEmpty ? "仓库暂无可用规则" : "没有匹配的规则").foregroundStyle(.secondary)
                    }
                    ForEach(rows) { item in
                        CatalogRow(
                            item: item, origin: origin, existing: store.rules.first { $0.id == item.id },
                            installer: installer,
                            show: { selected = item },
                            apply: { kind in
                                let plan = CatalogPlan(
                                    kind, from: [item], base: repository.base, installed: store.rules, single: true)
                                if plan.reviewCount > 0 { selected = item } else { confirmation = plan }
                            }
                        )
                        .disabled(store.loadError != nil)
                    }
                }
            }
        }
        #if os(macOS)
        .disabled(app.ruleSetup.busy)
        #endif
        .searchable(text: $query, prompt: "搜索规则名称")
        .navigationTitle("规则仓库")
        .inlineTitle()
        .navigationDestination(item: $selected) { item in
            if let repository { CatalogInstall(item: item, repository: repository) }
        }
        .onChange(of: app.network.ruleMode) { _, _ in
            guard usesDefault else { return }
            selected = nil
            confirmation = nil
            reloadIndex()
        }
        .onChange(of: source) { _, _ in
            if let ownedPlan, installer.active?.id == ownedPlan { installer.cancel() }
            confirmation = nil
            selected = nil
            indexStatus = nil
            reloadIndex()
        }
        .task(id: revision) {
            // Returning from proxy settings must not retry a failed request.
            if loading || (repository == nil && loadError == nil) { await load() }
        }
        .refreshable {
            forceRefresh = true; await load()
        }
        .onChange(of: installer.busy) { _, busy in
            if !busy && repository == nil && loading { revision = UUID() }
        }
        .onDisappear {
            if let ownedPlan, installer.active?.id == ownedPlan { installer.cancel() }
        }
        .sheet(isPresented: $config) {
            RuleBookmarkSheet(bookmarks: store.bookmarks, source: source)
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
            Text(plan.preview(repository: repositoryName, mode: app.network.ruleMode))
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
            if update.reviewCount > 0 {
                Label("\(update.reviewCount) 条同名规则需核对来源，一键操作会保留本地版本。", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("catalogReviewCount")
            } else if update.items.isEmpty && add.items.isEmpty {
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
                    if plan.items.isEmpty {
                        installer.clearResult()
                        if plan.reviewCount > 0 { error = "\(plan.reviewCount) 条同名规则需核对来源，已跳过重试。" }
                    } else { confirmation = plan }
                }.accessibilityIdentifier("catalogRetry")
            }
        }
    }

    private func start(_ plan: CatalogPlan, repository: any RuleCatalogProviding) {
        guard store.loadError == nil, !loading else { return }
        #if os(macOS)
        guard !app.ruleSetup.busy else { return }
        #endif
        if installer.run(plan, repository: repository, store: store) != nil {
            ownedPlan = plan.id
        } else {
            error = "未能开始安装，请检查仓库或稍后重试。"
        }
    }

    private func reloadIndex() {
        loading = true
        ticket = UUID()
        repository = nil
        index = []
        indexStatus = nil
        forceRefresh = true
        revision = UUID()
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
            if CatalogFixture.active {
                provider = CatalogFixture()
            } else {
                provider = try RuleRepository.configured(source, refresh: forceRefresh)
            }
            #else
            provider = try RuleRepository.configured(source, refresh: forceRefresh)
            #endif
            let snapshot = try await provider.catalog()
            guard !Task.isCancelled, ticket == request else { return }
            forceRefresh = false
            if let date = snapshot.fetchedAt, let host = snapshot.source {
                let state = snapshot.cached ? "缓存" : "已更新"
                let stamp = date.formatted(date: .abbreviated, time: .shortened)
                let notice = snapshot.refreshFailure.map { "。刷新失败，" + readableError($0) } ?? ""
                indexStatus = "\(host) · \(state) · \(stamp)\(notice)"
            }
            repository = provider
            index = snapshot.rules
            invalidCount = snapshot.invalidCount
        } catch {
            guard !Task.isCancelled, ticket == request else { return }
            indexStatus = nil
            repository = nil
            index = []
            let message = error is CancellationError ? "网络已更改，请重新获取索引。" : "规则索引读取失败。" + readableError(error)
            loadError = (message, NetworkFailure.classify(error))
        }
    }
}

private struct CatalogRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var fontSize
    let item: CatalogRule
    let origin: RuleOrigin
    let existing: InstalledRule?
    let installer: CatalogInstaller
    let show: () -> Void
    let apply: (CatalogPlan.Kind) -> Void

    private var action: CatalogRule.Action { item.action(for: existing?.revision, from: origin) }
    private var pending: Bool { installer.downloading.contains(item.id) }
    private var failure: String? { installer.result?.failed[item.id] }
    private var version: String {
        if let existing, action == .update { return "v" + existing.rule.version + " → v" + item.version }
        if let existing, action == .review { return "已装 v\(existing.rule.version) · 仓库 v\(item.version)" }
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
                        #if os(macOS)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                        #else
                    .font(.caption).foregroundStyle(.secondary)
                        #endif
                    if let existing {
                        Text(app.ruleStore.bookmarks.label(existing.origin, endpoint: existing.repositorySource))
                            .font(.caption).foregroundStyle(.secondary)
                    }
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
            } else if action == .review {
                Button("核对来源", action: show)
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    .disabled(installer.busy)
                    .accessibilityLabel("核对来源 " + item.name)
                    .accessibilityIdentifier("catalogReview-\(item.id)")
            } else if action == .current {
                Text("已安装").font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityLabel(item.name + " 已安装")
                    .accessibilityIdentifier("installed-\(item.id)")
            } else {
                let kind: CatalogPlan.Kind = action == .update ? .update : .install
                Button {
                    apply(kind)
                } label: {
                    Text(failure == nil ? kind.rawValue : "重试")
                        #if os(macOS)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(minWidth: 50, minHeight: 24).contentShape(Rectangle())
                        #else
                    .font(.subheadline.weight(.semibold)).frame(minWidth: 41, minHeight: 24)
                        #endif
                }
                #if os(macOS)
                .buttonStyle(.borderedProminent)
                .help("只" + kind.rawValue + " " + item.name)
                #else
                .buttonStyle(.bordered)
                #endif
                .buttonBorderShape(.capsule)
                .disabled(installer.busy)
                .accessibilityLabel((failure == nil ? kind.rawValue : "重试") + " " + item.name)
                .accessibilityIdentifier("catalogApply-\(item.id)")
            }
        }.padding(.vertical, 2)
    }
}
