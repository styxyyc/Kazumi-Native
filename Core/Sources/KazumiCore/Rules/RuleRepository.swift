import Foundation

public struct RuleRepository: Sendable {
    public static let official = "https://raw.githubusercontent.com/Predidit/KazumiRules/main/"
    public let base: URL
    private let isDefault: Bool
    private let endpoints: [RuleEndpoint]
    private let initialSelection: RuleSourceMode
    private let http: HTTPClient
    private let store: RuleSnapshotStore?
    private let publication: RulePublication
    private let refresh: Bool
    private let now: @Sendable () -> Date

    public init(
        _ address: String = Self.official, mode: RuleSourceMode? = nil,
        store: RuleSnapshotStore? = nil, refresh: Bool = false
    ) throws {
        try self.init(
            address, mode: mode, store: store, refresh: refresh,
            http: .shared, publication: .reviewed)
    }

    init(
        _ address: String = Self.official, mode: RuleSourceMode? = nil, store: RuleSnapshotStore? = nil,
        refresh: Bool = false, http: HTTPClient, publication: RulePublication,
        now: @escaping @Sendable () -> Date = { Date() }
    ) throws {
        let source = address.nonEmpty ?? Self.official
        let url = try WebAddress.checked(source)
        guard url.query == nil, url.fragment == nil else { throw MediaError.badAddress }
        base = url
        isDefault = source == Self.official
        // Use the active route's selection for regular requests. An explicit
        // source is used by one-off diagnostics and controlled clients.
        let selection = http.routing.snapshot.ruleMode
        initialSelection = selection
        endpoints = isDefault ? (mode ?? selection).endpoints : [.raw]
        self.store = isDefault ? store : nil
        self.refresh = refresh
        self.http = http
        self.publication = publication
        self.now = now
    }

    public func index() async throws -> [CatalogRule] { try await catalog().rules }

    private func parse(_ value: RuleSnapshot, cached: Bool = false) throws -> RuleCatalogIndex {
        let pinned = value.digest == publication.index
        var index = try RuleCatalogIndex(data: value.data)
        guard !index.rules.isEmpty, index.invalidCount == 0,
            !pinned || publication.files.count == index.rules.count
        else { throw NetworkFailure(.invalidData) }
        for i in index.rules.indices {
            index.rules[i].receipt = RuleReceipt(
                source: value.source, indexDigest: value.digest,
                fileDigest: pinned ? publication.files[i] : nil)
        }
        index.source = value.source.label
        index.fetchedAt = value.date
        index.cached = cached
        return index
    }

    public func catalog() async throws -> RuleCatalogIndex {
        try await catalog(pinnedTo: nil)
    }

    // Diagnostics describe one path. A user opening the default catalogue may
    // continue an interrupted read on the next online path under the same policy.
    func catalog(pinnedTo epoch: NetworkEpoch?) async throws -> RuleCatalogIndex {
        let budget = RequestBudget(.seconds(10))
        var snapshot = http.routing.snapshot
        if let epoch, epoch != snapshot.epoch { throw CancellationError() }
        guard !isDefault || snapshot.ruleMode == initialSelection else { throw CancellationError() }
        guard isDefault else {
            let data = try await custom("index.json", snapshot: snapshot, budget: budget)
            return try RuleCatalogIndex(data: data)
        }
        let date = now()
        let ticket = await store?.begin(at: date)
        try Task.checkCancellation()
        guard http.routing.snapshot.epoch == snapshot.epoch else { throw CancellationError() }
        let baseline = ticket?.baseline.flatMap { try? parse($0, cached: true) }
        let previous = ticket?.previous.map { endpoints.contains($0.source) } == true ? baseline : nil
        if !refresh, let previous, let fetched = previous.fetchedAt, date.timeIntervalSince(fetched) < 6 * 3600 {
            return previous
        }
        do {
            let original = try RuleEndpoint.raw.request("index.json")
            let candidates = try endpoints.map { source in
                let request = try source.request("index.json")
                return RequestCandidate<(RuleSnapshot, RuleCatalogIndex)>(host: source.host) { active, slice in
                    let response = try await http.fetch(
                        request, category: .ruleIndex, snapshot: active, budget: slice, limit: 1 << 20)
                    let value = RuleSnapshot(
                        data: response.data, source: source,
                        digest: RulePublication.digest(response.data), date: date,
                        validUntil: response.cacheExpiry(at: date))
                    let index = try parse(value)
                    if let baseline { try index.checkVersions(against: baseline) }
                    return ValidatedResponse(value: (value, index))
                }
            }
            var attempts = RequestExecutor.Attempts()
            func read(_ path: NetworkSnapshot) async throws -> (RuleSnapshot, RuleCatalogIndex) {
                try await http.executor.run(
                    candidates, original: original, category: .ruleIndex, service: .rules,
                    snapshot: path, budget: budget, attempts: &attempts, hedgeAfter: .milliseconds(700))
            }

            let (value, result): (RuleSnapshot, RuleCatalogIndex)
            do {
                (value, result) = try await read(snapshot)
            } catch is CancellationError {
                try Task.checkCancellation()
                let current = http.routing.snapshot
                guard epoch == nil, attempts.available, current.isOnlineHandover(from: snapshot)
                else { throw CancellationError() }
                snapshot = current
                (value, result) = try await read(current)
            }
            if let ticket {
                do {
                    try await store?.store(value, ticket: ticket, routing: http.routing, epoch: snapshot.epoch)
                } catch let failure as NetworkFailure {
                    throw failure
                } catch {
                    // A filesystem error must not discard a verified online response.
                }
            }
            try Task.checkCancellation()
            guard http.routing.snapshot.epoch == snapshot.epoch else { throw CancellationError() }
            return result
        } catch {
            try Task.checkCancellation()
            let failure = NetworkFailure.classify(error)
            guard failure.kind != .cancelled, http.routing.snapshot.epoch == snapshot.epoch else {
                throw CancellationError()
            }
            if let ticket, let latest = await store?.fallback(for: ticket, at: now()),
                endpoints.contains(latest.source), var saved = try? parse(latest, cached: true)
            {
                try Task.checkCancellation()
                guard http.routing.snapshot.epoch == snapshot.epoch else { throw CancellationError() }
                saved.refreshFailure = failure
                return saved
            }
            throw failure
        }
    }

    private func custom(_ file: String, snapshot: NetworkSnapshot, budget: RequestBudget) async throws -> Data {
        let query = URLRequest(url: base.appendingPathComponent(file))
        // Keep a custom repository on the user's origin, including the one
        // retry formerly performed by HTTPClient for transient GET failures.
        let initial = budget.limited(to: budget.remaining * 2 / 3)
        do {
            return try await http.fetch(
                query, category: .customRepository, snapshot: snapshot, budget: initial, limit: 1 << 20
            ).data
        } catch {
            try Task.checkCancellation()
            let temporary =
                (error as? URLError).map { [.networkConnectionLost, .timedOut].contains($0.code) } ?? false
            let server = (error as? NetworkFailure)?.status.map { [502, 503, 504].contains($0) } ?? false
            guard temporary || server, budget.remaining > .milliseconds(400) else { throw error }
            try await budget.clock.sleep(budget.clock.now() + .milliseconds(400))
            return try await http.fetch(
                query, category: .customRepository, snapshot: snapshot, budget: budget, limit: 1 << 20
            ).data
        }
    }

    public func download(_ item: CatalogRule) async throws -> SourceRule {
        try await verifiedDownload(item).0
    }

    public func verifiedDownload(_ item: CatalogRule) async throws -> (SourceRule, RuleEndpoint?) {
        guard item.validEntry else { throw MediaError.badAddress }
        let file = item.name + ".json"
        let budget = RequestBudget(.seconds(10))
        let snapshot = http.routing.snapshot
        guard !isDefault || snapshot.ruleMode == initialSelection else { throw CancellationError() }
        if !isDefault {
            guard item.receipt == nil else { throw NetworkFailure(.ruleMismatch) }
            return (try decode(await custom(file, snapshot: snapshot, budget: budget), item: item), nil)
        }
        guard let receipt = item.receipt, let affinity = endpoints.firstIndex(of: receipt.source)
        else { throw NetworkFailure(.ruleMismatch) }
        let original = try RuleEndpoint.raw.request(file)
        var sources = endpoints
        sources.swapAt(affinity, 0)
        if !RequestCategory.ruleFile.allowsAlternates(for: original) {
            guard receipt.source == .raw else { throw NetworkFailure(.policy) }
            sources = [.raw]
        }
        typealias CheckedFile = Result<(SourceRule, RuleEndpoint?), MediaError>
        let candidates = try sources.map { source in
            let request = try source.request(file)
            return RequestCandidate<CheckedFile>(host: source.host) { active, slice in
                // Every alternate must reproduce the selected index before the rule is read.
                if source != receipt.source {
                    try await verifyIndex(source, receipt: receipt, snapshot: active, budget: slice)
                }
                let data = try await http.fetch(
                    request, category: .ruleFile, snapshot: active, budget: slice, limit: 1 << 20
                ).data
                if let digest = receipt.fileDigest {
                    guard RulePublication.digest(data) == digest else { throw NetworkFailure(.ruleMismatch) }
                }
                let rule = try decode(data, item: item)
                let issue = rule.executionIssue
                if let issue, issue != .unsupportedSearchPost { throw NetworkFailure(.invalidData) }
                if receipt.fileDigest == nil {
                    // A mutable publication must still match the exact index
                    // the user saw after this source delivered the rule.
                    try await verifyIndex(source, receipt: receipt, snapshot: active, budget: slice)
                }
                // A verified but incompatible publication is the same on every mirror.
                if let issue { return ValidatedResponse(value: .failure(issue)) }
                return ValidatedResponse(value: .success((rule, source)))
            }
        }
        return try await http.executor.run(
            candidates, original: original, category: .ruleFile, service: .rules,
            snapshot: snapshot, budget: budget, hedgeAfter: .milliseconds(700), preferFirst: true).get()
    }

    private func verifyIndex(
        _ source: RuleEndpoint, receipt: RuleReceipt, snapshot: NetworkSnapshot,
        budget: RequestBudget
    ) async throws {
        let data = try await http.fetch(
            source.request("index.json"), category: .ruleIndex, snapshot: snapshot, budget: budget,
            limit: 1 << 20
        ).data
        guard RulePublication.digest(data) == receipt.indexDigest else { throw NetworkFailure(.ruleMismatch) }
    }

    private func decode(_ data: Data, item: CatalogRule) throws -> SourceRule {
        let rule = try SourceRule(JSONValue(data: data))
        guard rule.id == item.id, rule.version == item.version else { throw NetworkFailure(.ruleMismatch) }
        return rule
    }
}
