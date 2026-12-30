import KazumiCore
import SwiftUI

/// The sidebar, source picker and settings all observe the same operation.
/// Leaving any one of them doesn't interrupt a batch started in another.
@MainActor @Observable
final class MacRuleSetup {
    let installer = CatalogInstaller()
    let catalog = CatalogInstaller()
    private(set) var busy = false
    private(set) var message: String?
    private(set) var canRetry = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var retry: (origin: RuleOrigin, ids: Set<String>)?

    func dismiss() {
        message = nil
        canRetry = false
        retry = nil
    }

    struct Preview {
        let plan: CatalogPlan
        let repository: any RuleCatalogProviding
        let invalidCount: Int
    }

    @discardableResult
    func install(
        source: String, store: RuleStore, provider: (any RuleCatalogProviding)? = nil,
        preview: ((Preview) -> Void)? = nil
    ) -> Task<Void, Never>? {
        guard !busy, !catalog.busy, store.loadError == nil else { return nil }
        let existing = store.rules
        if !canRetry { retry = nil }
        busy = true
        message = nil
        canRetry = false
        installer.clearResult()
        let work = Task {
            defer { task = nil; busy = false }
            do {
                let repository: any RuleCatalogProviding
                if let provider {
                    repository = provider
                } else {
                    #if DEBUG
                    if CatalogFixture.active {
                        repository = CatalogFixture()
                    } else {
                        repository = try RuleRepository.configured(source)
                    }
                    #else
                    repository = try RuleRepository.configured(source)
                    #endif
                }
                // Freeze the retry scope before awaiting an index refresh.
                if retry?.origin != RuleOrigin(repository: repository.base) { retry = nil }
                let ids = retry?.ids
                let index = try await repository.catalog()
                try Task.checkCancellation()
                if let failure = index.refreshFailure {
                    canRetry = true
                    message = "规则索引未更新，已保留缓存。" + readableError(failure)
                    return
                }
                guard !index.rules.isEmpty else { throw MediaError.message("仓库暂无可安装的规则") }
                let items = ids.map { selected in index.rules.filter { selected.contains($0.id) } } ?? index.rules
                let plan = CatalogPlan(.install, from: items, base: repository.base, installed: existing)
                guard !plan.items.isEmpty else {
                    message = ids == nil ? "规则已全部安装" : "没有待重试的规则"
                    return
                }
                let pending = Preview(plan: plan, repository: repository, invalidCount: index.invalidCount)
                if let preview { preview(pending) } else { await apply(pending, store: store) }
            } catch {
                canRetry = true
                message = Task.isCancelled ? "已取消安装" : readableError(error)
            }
        }
        task = work
        return work
    }

    func confirm(_ pending: Preview, store: RuleStore) {
        guard !busy, !catalog.busy, store.loadError == nil else { return }
        busy = true
        task = Task {
            defer { task = nil; busy = false }
            await apply(pending, store: store)
        }
    }

    private func apply(_ pending: Preview, store: RuleStore) async {
        guard let job = installer.run(pending.plan, repository: pending.repository, store: store) else { return }
        await job.value
        guard let result = installer.result else { return }
        let ids = result.retryIDs(in: pending.plan)
        canRetry = !ids.isEmpty
        retry = canRetry ? (pending.plan.origin, ids) : nil
        var summary = result.networkChanged ? "网络已更改，请重试。" : (result.remaining > 0 ? "已取消，" : "")
        summary += "已安装 \(result.installed) 条"
        if result.skipped > 0 { summary += "，保留 \(result.skipped) 条" }
        if !result.failed.isEmpty { summary += "，失败 \(result.failed.count) 条" }
        if !result.paused.isEmpty { summary += "，\(result.paused.count) 条未启用" }
        if pending.invalidCount > 0 { summary += "，跳过 \(pending.invalidCount) 条无效记录" }
        if !result.unsupportedPostIDs.isEmpty {
            summary += "，\(result.unsupportedPostIDs.count) 条不兼容。" + MediaError.unsupportedSearchPost.localizedDescription
        }
        message = summary
    }

    func cancel() {
        task?.cancel()
        installer.cancel()
    }
}

struct MacInstallRulesButton: View {
    @Environment(AppModel.self) private var app
    @AppStorage("ruleRepository") private var source = ""
    @State private var customSource: String?
    @State private var pending: MacRuleSetup.Preview?
    var compact = false

    var body: some View {
        let setup = app.ruleSetup
        let installer = setup.installer
        VStack(alignment: .leading, spacing: 8) {
            if setup.busy {
                HStack {
                    if let active = installer.active {
                        Text("安装中 \(installer.processed)/\(active.items.count)").monospacedDigit()
                    } else {
                        Text("读取规则索引…")
                    }
                    Spacer(minLength: 4)
                    Button("取消") { setup.cancel() }.buttonStyle(.borderless).disabled(installer.cancelling)
                }
                if let active = installer.active {
                    ProgressView(value: Double(installer.processed), total: Double(active.items.count))
                }
            } else {
                if let message = setup.message {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        ViewThatFits(in: .horizontal) {
                            Text(message).fixedSize()
                            Text(message.replacingOccurrences(of: "，", with: "\n"))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            setup.dismiss()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14)).foregroundStyle(.secondary)
                                .frame(width: 24, height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭安装结果").help("关闭安装结果")
                    }
                }
                if app.ruleStore.rules.isEmpty && (source.trimmed.isEmpty || source == RuleRepository.official) {
                    RuleSourceMenu(compact: true)
                        .font(.caption).disabled(setup.catalog.busy || pending != nil)
                        .help("只为默认公开规则仓库选路。安装前请确认索引来源。")
                    if !compact || setup.canRetry {
                        Text("可选 GitHub Raw、GitCode、jsDelivr、gh-proxy 或 ghfast。")
                            .foregroundStyle(.secondary).font(.caption)
                    }
                }
                if !compact || app.ruleStore.rules.isEmpty || (setup.message != nil && setup.canRetry) {
                    Button {
                        if source.trimmed.isEmpty || source == RuleRepository.official {
                            setup.install(source: "", store: app.ruleStore, preview: { pending = $0 })
                        } else {
                            customSource = source
                        }
                    } label: {
                        Label(
                            setup.message != nil && setup.canRetry ? "重试安装" : "一键安装规则",
                            systemImage: "arrow.down.circle"
                        )
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(app.ruleStore.loadError != nil || setup.catalog.busy)
                    .help("从当前仓库安装缺少的规则。保留已安装项，启用后匹配番名会访问相应站点。")
                    .accessibilityIdentifier("macInstallRules")
                }
            }
        }
        .onChange(of: app.network.ruleMode) { _, _ in pending = nil }
        .onChange(of: source) { _, _ in
            pending = nil
            customSource = nil
            setup.dismiss()
        }
        .alert(
            "确认仓库来源",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { request in
            Button("取消", role: .cancel) {}
            Button("确认安装") { setup.confirm(request, store: app.ruleStore) }
        } message: { request in
            Text(request.plan.preview(repository: "KazumiRules", mode: app.network.ruleMode))
        }
        .alert(
            "从自定义仓库安装？",
            isPresented: Binding(
                get: { customSource != nil }, set: { if !$0 { customSource = nil } }
            ), presenting: customSource
        ) { address in
            Button("取消", role: .cancel) {}
            Button("安装缺少的规则") {
                if address == source { setup.install(source: address, store: app.ruleStore) }
            }
        } message: { address in
            let bookmarks = app.ruleStore.bookmarks
            Text("来自“\(bookmarks.label(bookmarks.origin(for: address)))”。只添加缺少的规则，可用项会启用。请确认你信任此来源。")
        }
    }
}
