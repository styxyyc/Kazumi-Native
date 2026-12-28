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

    func dismiss() { message = nil }

    @discardableResult
    func install(source: String, store: RuleStore, provider: (any RuleCatalogProviding)? = nil) -> Task<Void, Never>? {
        guard !busy, !catalog.busy, store.loadError == nil else { return nil }
        let existing = store.rules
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
                    if CatalogFixture.active { repository = CatalogFixture() } else { repository = try RuleRepository(source) }
                    #else
                    repository = try RuleRepository(source)
                    #endif
                }
                let index = try await repository.catalog()
                try Task.checkCancellation()
                let plan = CatalogPlan(.install, from: index.rules, base: repository.base, installed: existing)
                guard !index.rules.isEmpty else { throw MediaError.message("仓库暂无可安装的规则") }
                guard !plan.items.isEmpty else {
                    message = "规则已全部安装"
                    return
                }
                guard let job = installer.run(plan, repository: repository, store: store) else { return }
                await job.value
                guard let result = installer.result else { return }
                canRetry = result.remaining > 0 || !result.failed.isEmpty
                var summary = result.remaining > 0 ? "已取消，" : ""
                summary += "已安装 \(result.installed) 条"
                if result.skipped > 0 { summary += "，保留 \(result.skipped) 条" }
                if !result.failed.isEmpty { summary += "，失败 \(result.failed.count) 条" }
                if !result.paused.isEmpty { summary += "，\(result.paused.count) 条未启用" }
                if index.invalidCount > 0 { summary += "，跳过 \(index.invalidCount) 条无效记录" }
                message = summary
            } catch {
                canRetry = true
                message = Task.isCancelled ? "已取消安装" : readableError(error)
            }
        }
        task = work
        return work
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
                        Button { setup.dismiss() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14)).foregroundStyle(.secondary)
                                .frame(width: 24, height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭安装结果").help("关闭安装结果")
                    }
                }
                if !compact || app.ruleStore.rules.isEmpty || (setup.message != nil && setup.canRetry) {
                    Button {
                        if source.trimmed.isEmpty || source == RuleRepository.official {
                            setup.install(source: "", store: app.ruleStore)
                        } else {
                            customSource = source
                        }
                    } label: {
                        Label(setup.message != nil && setup.canRetry ? "重试安装" : "一键安装规则",
                              systemImage: "arrow.down.circle")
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
        .alert("从自定义仓库安装？", isPresented: Binding(
            get: { customSource != nil }, set: { if !$0 { customSource = nil } }
        ), presenting: customSource) { address in
            Button("取消", role: .cancel) {}
            Button("安装缺少的规则") { setup.install(source: address, store: app.ruleStore) }
        } message: { address in
            Text("仓库地址 \(address)\n只添加缺少的规则，可用项会启用。请确认你信任此来源。")
        }
    }
}
