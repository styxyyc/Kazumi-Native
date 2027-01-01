#if os(macOS)
import KazumiCore
import SwiftUI

/// The sidebar, source picker and settings all observe the same operation.
/// Leaving any one of them doesn't interrupt a batch started in another.
@MainActor @Observable
final class RuleSetup {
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
    isolated deinit { task?.cancel() }
}
#endif
