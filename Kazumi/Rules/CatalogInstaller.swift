import Foundation
import KazumiCore
import Observation

protocol RuleCatalogProviding: Sendable {
    var base: URL { get }
    func catalog() async throws -> RuleCatalogIndex
    func download(_ item: CatalogRule) async throws -> SourceRule
}
extension RuleRepository: RuleCatalogProviding {}

/// Freeze the candidates and the exact local versions seen when the user chose this action.
/// A later edit to a local rule must win over an in-flight download from an older screen.
struct CatalogPlan: Identifiable, Sendable {
    enum Kind: String, Sendable {
        case install = "安装"
        case update = "更新"
        case retry = "重试"
    }
    let id = UUID()
    let kind: Kind
    let base: URL
    let items: [CatalogRule]
    let previous: [String: SourceRule]
    let skipped: Int
    let single: Bool

    init(_ kind: Kind, from index: [CatalogRule], base: URL, installed: [InstalledRule], single: Bool = false) {
        self.kind = kind
        self.base = base
        self.single = single
        let previous = Dictionary(uniqueKeysWithValues: installed.map { ($0.id, $0.rule) })
        self.previous = previous
        var ids = Set<String>()
        let selected = index.filter { item in
            guard ids.insert(item.id).inserted else { return false }
            if let local = previous[item.id] {
                return kind != .install && item.newer(than: local.version)
            }
            return kind != .update
        }
        items = selected
        skipped = index.count - selected.count
    }
}

struct CatalogResult {
    var installed = 0
    var skipped = 0
    var failed: [String: String] = [:]
    var paused = Set<String>()
    var remaining = 0
    var single = false
    var displaySummary: Bool {
        !single || !paused.isEmpty || remaining > 0 || skipped > 0 || !failed.isEmpty
    }
    var summary: String {
        var parts = ["成功 \(installed)", "跳过 \(skipped)", "失败 \(failed.count)"]
        if remaining > 0 { parts.append("未处理 \(remaining)") }
        return parts.joined(separator: " · ")
    }
}

@MainActor @Observable
final class CatalogInstaller {
    private(set) var active: CatalogPlan?
    private(set) var downloading = Set<String>()
    private(set) var processed = 0
    private(set) var result: CatalogResult?
    private(set) var cancelling = false
    @ObservationIgnored private var work: Task<Void, Never>?

    var busy: Bool { active != nil }

    func clearResult() {
        if !busy { result = nil }
    }

    @discardableResult
    func run(_ plan: CatalogPlan, repository: any RuleCatalogProviding, store: RuleStore) -> Task<Void, Never>? {
        guard !busy, !plan.items.isEmpty, plan.base == repository.base else { return nil }
        active = plan
        processed = 0
        result = nil
        cancelling = false
        let task = Task { [weak self] in
            guard let self else { return }
            await self.process(plan, repository: repository, store: store)
            self.downloading.removeAll()
            self.active = nil
            self.cancelling = false
            self.work = nil
        }
        work = task
        return task
    }

    func cancel() {
        guard busy else { return }
        cancelling = true
        work?.cancel()
    }

    private struct Download: Sendable {
        let id: String
        let value: Result<SourceRule, MediaError>
    }

    private func process(_ plan: CatalogPlan, repository: any RuleCatalogProviding, store: RuleStore) async {
        var report = CatalogResult(skipped: plan.skipped, single: plan.single)
        var saved = 0
        var remaining = plan.items[...]
        while !remaining.isEmpty && !Task.isCancelled {
            let batch = remaining.prefix(3)
            remaining = remaining.dropFirst(batch.count)
            downloading = Set(batch.map(\.id))
            var verified: [String: SourceRule] = [:]
            await withTaskGroup(of: Download.self) { group in
                for item in batch {
                    group.addTask {
                        do {
                            try Task.checkCancellation()
                            let value = try await repository.download(item)
                            try Task.checkCancellation()
                            guard value.id == item.id && value.version == item.version else {
                                throw MediaError.message("规则名称或版本与索引不一致，请刷新仓库。")
                            }
                            return Download(id: item.id, value: .success(value))
                        } catch {
                            return Download(id: item.id, value: .failure(.message(readableError(error))))
                        }
                    }
                }
                for await response in group {
                    guard !Task.isCancelled else { group.cancelAll(); break }
                    processed += 1
                    switch response.value {
                    case .success(let rule): verified[response.id] = rule
                    case .failure(let error): report.failed[response.id] = readableError(error)
                    }
                }
            }
            // Persist completed groups atomically, preserving catalog order and existing priorities.
            guard !Task.isCancelled else {
                for entry in batch { report.failed[entry.id] = nil }
                break
            }
            var accepted: [SourceRule] = []
            for item in batch {
                guard let rule = verified[item.id] else { continue }
                let current = store.rules.first { $0.id == item.id }
                guard current?.rule == plan.previous[item.id] else {
                    report.skipped += 1
                    continue
                }
                accepted.append(rule)
            }
            if !accepted.isEmpty {
                do {
                    try store.install(accepted)
                    report.installed += accepted.count
                    for rule in accepted where store.rules.first(where: { $0.id == rule.id })?.enabled == false {
                        report.paused.insert(rule.id)
                    }
                } catch {
                    for rule in accepted { report.failed[rule.id] = readableError(error) }
                }
            }
            saved += batch.count
            await Task.yield()
        }
        report.remaining = plan.items.count - saved
        result = report
    }
}
