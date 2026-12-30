import Foundation
import KazumiCore
import Observation

protocol RuleCatalogProviding: Sendable {
    var base: URL { get }
    func catalog() async throws -> RuleCatalogIndex
    func download(_ item: CatalogRule) async throws -> SourceRule
    func verifiedDownload(_ item: CatalogRule) async throws -> (SourceRule, RuleEndpoint?)
}

extension RuleCatalogProviding {
    // Offline providers have no external source to attribute.
    func verifiedDownload(_ item: CatalogRule) async throws -> (SourceRule, RuleEndpoint?) {
        (try await download(item), nil)
    }
}
extension RuleRepository: RuleCatalogProviding {
    @MainActor static func configured(_ source: String, refresh: Bool = false) throws -> RuleRepository {
        try RuleRepository(source, store: LocalFiles.ruleIndex, refresh: refresh)
    }
}

extension CatalogRule {
    enum Action { case install, update, review, current }

    func action(for installed: InstalledRule.Revision?, from origin: RuleOrigin) -> Action {
        guard let installed else { return .install }
        guard installed.origin == origin else { return .review }
        return newer(than: installed.rule.version) ? .update : .current
    }

    func canReplace(_ installed: SourceRule, from origin: RuleOrigin) -> Bool {
        origin != .official || newer(than: installed.version)
    }
}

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
    let origin: RuleOrigin
    let items: [CatalogRule]
    let previous: [String: InstalledRule.Revision]
    let skipped: Int
    let reviewCount: Int
    let single: Bool

    func preview(repository: String, mode: RuleSourceMode) -> String {
        let source = items.first?.indexSource?.label ?? repository
        let names = items.prefix(3).map { "\($0.name) v\($0.version)" }.joined(separator: "、")
        let more = items.count > 3 ? "等 \(items.count) 条" : ""
        let alternate =
            mode == .automatic && items.first?.indexSource != nil
            ? "文件也可能来自索引一致的其他候选入口。可在“规则仓库加速”固定来源。" : ""
        let review = reviewCount > 0 ? "另有 \(reviewCount) 条同名规则需核对来源，本次跳过。" : ""
        return "索引来自 \(source)。将\(kind.rawValue)\(names)\(more)。\(alternate)\(review)\n\n新规则可用时会启用，更新若改变目标域名会暂停使用。请确认你信任来源。"
    }

    init(_ kind: Kind, from index: [CatalogRule], base: URL, installed: [InstalledRule], selectedIDs: Set<String>) {
        self.init(kind, from: index.filter { selectedIDs.contains($0.id) }, base: base, installed: installed)
    }

    init(_ kind: Kind, from index: [CatalogRule], base: URL, installed: [InstalledRule], single: Bool = false) {
        self.kind = kind
        self.base = base
        self.single = single
        let origin = RuleOrigin(repository: base)
        self.origin = origin
        let previous = Dictionary(uniqueKeysWithValues: installed.map { ($0.id, $0.revision) })
        self.previous = previous
        var ids = Set<String>()
        var review = 0
        let selected = index.filter { item in
            guard ids.insert(item.id).inserted else { return false }
            switch item.action(for: previous[item.id], from: origin) {
            case .install: return kind != .update
            case .update: return kind != .install
            case .current: return false
            case .review:
                review += 1
                return false
            }
        }
        reviewCount = review
        items = selected
        skipped = index.count - selected.count
    }
}

struct CatalogResult {
    var installed = 0
    var skipped = 0
    var failed: [String: String] = [:]
    var unsupportedPostIDs = Set<String>()
    var paused = Set<String>()
    var remaining = 0
    var networkChanged = false
    var single = false

    func retryIDs(in plan: CatalogPlan) -> Set<String> {
        Set(failed.keys).union(plan.items.suffix(remaining).map(\.id))
    }

    var displaySummary: Bool {
        !single || !paused.isEmpty || remaining > 0 || skipped > 0 || !failed.isEmpty || !unsupportedPostIDs.isEmpty
    }
    var summary: String {
        var parts = ["成功 \(installed)", "跳过 \(skipped)", "失败 \(failed.count)"]
        if !unsupportedPostIDs.isEmpty { parts.append("不兼容 \(unsupportedPostIDs.count)") }
        if remaining > 0 { parts.append("未处理 \(remaining)") }
        if networkChanged { parts.append("网络已更改，请重试未处理的规则") }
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

    private let routing: CatalogRouting
    init(routing: CatalogRouting = .shared) { self.routing = routing }
    var busy: Bool { active != nil }

    func clearResult() {
        if !busy { result = nil }
    }

    @discardableResult
    func run(_ plan: CatalogPlan, repository: any RuleCatalogProviding, store: RuleStore) -> Task<Void, Never>? {
        guard !busy, !plan.items.isEmpty, plan.base == repository.base else { return nil }
        // Confirmation can stay open across a handover. Only downloads belong
        // to an epoch, not the frozen list of rules the user selected.
        let epoch = routing.snapshot.epoch
        active = plan
        processed = 0
        result = nil
        cancelling = false
        let task = Task { [weak self] in
            guard let self else { return }
            await self.process(plan, repository: repository, store: store, epoch: epoch)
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

    /// Install the exact bytes already shown in the details view. Do not
    /// refetch a moving rule after the user has reviewed its domains.
    static func installPreview(
        _ rule: SourceRule, source: RuleEndpoint?, item: CatalogRule, origin: RuleOrigin,
        expected: InstalledRule.Revision?, store: RuleStore
    ) throws {
        guard rule.id == item.id, rule.version == item.version,
            store.rules.first(where: { $0.id == rule.id })?.revision == expected
        else {
            throw MediaError.message("本地规则或仓库内容已变化，请重新核对。")
        }
        if let expected, !item.canReplace(expected.rule, from: origin) {
            throw MediaError.message("本地版本相同或更新，已保留本地规则。")
        }
        guard !rule.searchPostRequiresSameOrigin else { throw MediaError.unsupportedSearchPost }
        try store.install([rule], sources: source.map { [rule.id: $0] } ?? [:], origin: origin)
    }

    private struct Download: Sendable {
        let id: String
        let value: Result<(SourceRule, RuleEndpoint?), MediaError>
    }

    private func process(
        _ plan: CatalogPlan, repository: any RuleCatalogProviding, store: RuleStore, epoch: NetworkEpoch
    ) async {
        var report = CatalogResult(skipped: plan.skipped, single: plan.single)
        var saved = 0
        var remaining = plan.items[...]
        while !remaining.isEmpty && !Task.isCancelled && epoch == routing.snapshot.epoch {
            let batch = remaining.prefix(3)
            remaining = remaining.dropFirst(batch.count)
            downloading = Set(batch.map(\.id))
            var verified: [String: SourceRule] = [:]
            var sources: [String: RuleEndpoint] = [:]
            await withTaskGroup(of: Download.self) { group in
                for item in batch {
                    group.addTask {
                        do {
                            try Task.checkCancellation()
                            let (value, source) = try await repository.verifiedDownload(item)
                            try Task.checkCancellation()
                            guard value.id == item.id && value.version == item.version else {
                                throw MediaError.message("规则名称或版本与索引不一致，请刷新仓库。")
                            }
                            // Custom catalogs can still return the rule for offline review.
                            guard !value.searchPostRequiresSameOrigin else { throw MediaError.unsupportedSearchPost }
                            return Download(id: item.id, value: .success((value, source)))
                        } catch {
                            let issue = error as? MediaError ?? .message(readableError(error))
                            return Download(id: item.id, value: .failure(issue))
                        }
                    }
                }
                for await response in group {
                    guard !Task.isCancelled else { group.cancelAll(); break }
                    processed += 1
                    switch response.value {
                    case .success(let (rule, source)):
                        verified[response.id] = rule
                        sources[response.id] = source
                    case .failure(.unsupportedSearchPost): report.unsupportedPostIDs.insert(response.id)
                    case .failure(let error): report.failed[response.id] = readableError(error)
                    }
                }
            }
            // Persist completed groups atomically, preserving catalog order and existing priorities.
            guard !Task.isCancelled, epoch == routing.snapshot.epoch else {
                for entry in batch {
                    report.failed[entry.id] = nil
                    report.unsupportedPostIDs.remove(entry.id)
                }
                break
            }
            var accepted: [SourceRule] = []
            for item in batch {
                guard let rule = verified[item.id] else { continue }
                let current = store.rules.first { $0.id == item.id }
                guard current?.revision == plan.previous[item.id] else {
                    report.skipped += 1
                    continue
                }
                accepted.append(rule)
            }
            if !accepted.isEmpty {
                do {
                    try store.install(accepted, sources: sources, origin: plan.origin)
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
        report.networkChanged = report.remaining > 0 && epoch != routing.snapshot.epoch
        result = report
    }
}
