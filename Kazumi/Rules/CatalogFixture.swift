#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import Foundation
import KazumiCore

/// Opt-in, isolated local data for exercising the catalog without installing any live rules.
actor CatalogFixture: RuleCatalogProviding {
    static var active: Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-UITesting") && args.contains("-fixtureCatalog")
            && UserDefaults.standard.string(forKey: "TestRunId").flatMap(UUID.init(uuidString:)) != nil
    }

    let base = URL(string: "https://catalog.example.org/")!
    private let unsupportedPost: String?
    private var failed = false
    private let revised = ProcessInfo.processInfo.arguments.contains("-fixtureCatalog2")
    private let slow = ProcessInfo.processInfo.arguments.contains("-fixtureCatalogSlow")
    private let names =
        PlaybackFixture.active
        ? [PlaybackFixture.unavailable, PlaybackFixture.provider]
        : ["澄海", "映川", "流云", "蓝鲸", "微光", "海盐", "萤火", "帆影", "星河", "月湾", "湖岸", "日暮", "清溪", "夏木"]

    init(unsupportedPost: String? = nil) { self.unsupportedPost = unsupportedPost }

    func catalog() throws -> RuleCatalogIndex {
        var entries = names.enumerated().map { i, name -> [String: String] in
            ["name": name, "version": (revised && i < 2) ? "2.0" : "1.0"]
        }
        if let unsupportedPost { entries.append(["name": unsupportedPost, "version": "1.0"]) }
        return try RuleCatalogIndex(data: JSONEncoder().encode(entries))
    }

    func download(_ item: CatalogRule) async throws -> SourceRule {
        if item.name == unsupportedPost { throw MediaError.unsupportedSearchPost }
        try await Task.sleep(for: .milliseconds(slow ? 10_000 : 950))
        guard let i = names.firstIndex(of: item.name) else { throw MediaError.unexpectedData }
        if PlaybackFixture.active { return try PlaybackFixture.makeRule(item.name) }
        if i == 2 && !failed {
            failed = true
            throw MediaError.status(503)
        }
        let host = i == 0 && revised ? "revised.example.org" : "sample-\(i).example.org"
        let raw = RuleExample.json.replacingOccurrences(of: "本地练习", with: item.name)
            .replacingOccurrences(of: "video.example.invalid", with: host)
            .replacingOccurrences(of: "1.0", with: item.version)
        guard let rule = try SourceRule.importing(raw).first else { throw MediaError.unexpectedData }
        return rule
    }
}
#endif
