import Foundation
import KazumiCore
import Observation

/// Only explicit selections change the address observed by the catalog and Mac quick install.
@MainActor @Observable
final class RuleBookmarks {
    struct Entry: Codable, Identifiable {
        let url: URL
        var name: String
        var id: RuleOrigin { RuleOrigin(repository: url) }
        static let official = Entry(url: URL(string: RuleRepository.official)!, name: "KazumiRules")
    }

    private let defaults: UserDefaults
    private static let key = "ruleRepositoryBookmarks"
    private let unreadable: Bool
    private(set) var entries: [Entry]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let stored = defaults.object(forKey: Self.key)
        let decoded = (stored as? Data).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) }
        unreadable = stored != nil && decoded == nil
        entries = decoded ?? []
    }

    func origin(for address: String) -> RuleOrigin? {
        if address.trimmed.isEmpty { return .official }
        return URL(string: address.trimmed).map { RuleOrigin(repository: $0) }
    }

    func label(_ origin: RuleOrigin?, endpoint: RuleEndpoint? = nil) -> String {
        switch origin {
        case .official: return "官方仓库 · " + (endpoint?.label ?? Entry.official.name)
        case .custom(let key):
            let saved = entries.first { $0.id == origin }
            let current = defaults.string(forKey: "ruleRepository")?.nonEmpty.flatMap { URL(string: $0) }
            let selected = current.flatMap { RuleOrigin(repository: $0) == origin ? $0 : nil }
            let mark = key.prefix(3).map { String(format: "%02X", $0) }.joined()
            guard let host = (saved?.url ?? selected)?.host()?.lowercased() else { return "自选仓库 · " + mark }
            let title = saved?.name.nonEmpty.map { $0 + " · " + host } ?? host
            let sharedHost = entries.contains { $0.url.host()?.lowercased() == host && $0.id != origin }
                || (selected == nil && current?.host()?.lowercased() == host)
            return sharedHost ? title + " · " + mark : title
        case .local: return "本地规则"
        case nil: return "来源待核对"
        }
    }

    func remember(_ address: String, name: String) throws {
        guard !address.trimmed.isEmpty else { throw MediaError.badAddress }
        let base = try RuleRepository(address).base
        let item = Entry(url: base, name: name.trimmed)
        guard RuleOrigin.indexKey(base) != RuleOrigin.indexKey(Entry.official.url) else {
            throw MediaError.message("官方仓库已在列表中。")
        }
        guard !entries.contains(where: { $0.id == item.id }) else {
            throw MediaError.message("这个仓库已在列表中，可直接选择或重命名。")
        }
        try save(entries + [item])
    }

    func rename(_ item: Entry, to name: String) throws {
        var next = entries
        guard let index = next.firstIndex(where: { $0.id == item.id }) else { return }
        next[index].name = name.trimmed
        try save(next)
    }

    func remove(_ item: Entry) throws {
        try save(entries.filter { $0.id != item.id })
    }

    func select(_ item: Entry) {
        defaults.set(item.id == .official ? "" : item.url.absoluteString, forKey: "ruleRepository")
    }

    private func save(_ next: [Entry]) throws {
        guard !unreadable else {
            throw MediaError.message("无法读取已有的仓库书签，已保留原数据，本次更改未保存。")
        }
        guard !next.contains(where: { $0.name.contains("://") }) else {
            throw MediaError.message("请使用简称，不要把仓库地址填进名称。")
        }
        defaults.set(try JSONEncoder().encode(next), forKey: Self.key)
        entries = next
    }
}
