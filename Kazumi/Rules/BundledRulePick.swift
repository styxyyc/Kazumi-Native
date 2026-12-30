import Foundation
import KazumiCore

/// Reviewed, opt-in definitions. Reading or installing them requires no requests.
/// The revision is used for attribution only. Visiting it is a separate user action.
struct BundledRulePick: Decodable, Identifiable, Sendable {
    static let sampleKeyword = "斗罗大陆"

    let upstream: String
    let revision: String
    let rule: SourceRule
    var id: String { rule.id }
    var origin: URL? {
        URL(string: "https://github.com/\(upstream)/blob/\(revision)/\(rule.name).json")
    }

    static func load(bundle: Bundle = .main) throws -> [Self] {
        guard let url = bundle.url(forResource: "MacRulePicks", withExtension: "json") else {
            throw MediaError.message("找不到随附规则，可切换至当前仓库。")
        }
        return try decode(Data(contentsOf: url))
    }

    static func decode(_ data: Data) throws -> [Self] {
        let entries = try JSONDecoder().decode([Self].self, from: data)
        var names = Set<String>()
        guard !entries.isEmpty, entries.count <= 12 else { throw MediaError.unexpectedData }
        for entry in entries {
            let rule = entry.rule
            guard names.insert(entry.id).inserted,
                ["violetACER/kazumirules", "JHeyzo/KazumiRules"].contains(entry.upstream),
                entry.revision.count == 40, entry.revision.allSatisfy(\.isHexDigit),
                rule.name.utf8.allSatisfy({
                    (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                }),
                rule.canExecute, !rule.deprecated, !rule.raw["antiCrawlerConfig"]["enabled"].flag,
                rule.base.scheme == "https", rule.targets == [rule.base.host() ?? ""],
                rule.raw["searchApiConfig"]["request"]["headers"].object.isEmpty,
                rule.raw["chapterApiConfig"]["request"]["headers"].object.isEmpty,
                rule.userAgent == nil, rule.referrer == nil,
                allowed(try rule.searchRequest(for: sampleKeyword), rule: rule),
                allowed(try rule.chapterRequest(for: "1"), rule: rule)
            else { throw MediaError.unexpectedData }
        }
        return entries
    }

    /// A result link is untrusted even when the selectors themselves are bundled.
    static func allowed(_ request: URLRequest, rule: SourceRule) -> Bool {
        guard request.httpMethod == "GET", let url = request.url, url.scheme == "https",
            WebAddress.allowed(url), url.host() == rule.base.host(), url.port == rule.base.port,
            !["m3u8", "m4s", "ts", "mp4", "mkv", "mp3", "flv", "webm"].contains(url.pathExtension.lowercased())
        else { return false }
        return true
    }
}

extension RuleStore {
    /// Check the live store at confirmation, including disabled and edited entries.
    @discardableResult
    func installPicks(_ chosen: [BundledRulePick]) throws -> Int {
        if let loadError { throw MediaError.message(loadError) }
        var existing = Set(rules.map(\.id))
        let missing = chosen.map(\.rule).filter { existing.insert($0.id).inserted }
        guard !missing.isEmpty else { return 0 }
        try install(missing)
        return missing.count
    }
}
