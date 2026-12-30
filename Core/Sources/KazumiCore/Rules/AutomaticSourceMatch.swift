import Foundation

/// Conservative matching for public catalog playback. The manual picker can
/// still confirm an alias, an offset, a special or a list without labels.
public enum AutomaticSourceMatch {
    public static func ordered(_ enabled: [SourceRule], lastSuccessful: String?) -> [SourceRule] {
        var rules = enabled.unique()
        if let index = rules.firstIndex(where: { $0.id == lastSuccessful }), index > 0 {
            let preferred = rules.remove(at: index)
            rules.insert(preferred, at: 0)
        }
        return rules
    }

    public static func uniqueHit(for show: Show, in hits: [RuleHit]) -> RuleHit? {
        titleMatches(for: show, in: hits).unique
    }

    public static func uniqueHit(matching titles: [String], in hits: [RuleHit]) -> RuleHit? {
        titleMatches(matching: titles, in: hits).unique
    }

    /// Keep every distinct exact result in source order for manual confirmation.
    public static func titleMatches(for show: Show, in hits: [RuleHit]) -> (exact: [RuleHit], unique: RuleHit?) {
        guard show.id > 0 else { return ([], nil) }
        return titleMatches(matching: [show.title, show.original], in: hits)
    }

    private static func titleMatches(
        matching titles: [String], in hits: [RuleHit]
    ) -> (exact: [RuleHit], unique: RuleHit?) {
        func key(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
                .filter { !$0.isWhitespace }
        }
        let names = Set(titles.map(key)).subtracting([""])
        let exact = hits.filter { names.contains(key($0.title)) }.unique()
        return (exact, exact.count == 1 ? exact.first : nil)
    }

    public static func binding(
        ruleID: String, hit: RuleHit, roads: [SourceRoad], episode: Int, catalog: [Episode] = []
    ) -> RuleBinding? {
        guard (1...100_000).contains(episode) else { return nil }
        for (index, road) in roads.enumerated() {
            let numbering = EpisodeNumbering(road.episodes, automaticCatalog: catalog)
            guard let position = numbering.uniqueLabels[episode],
                road.episodes[position].explicitlyNumbered
            else { continue }
            var binding = RuleBinding(ruleID: ruleID, source: hit.source, title: hit.title, road: index)
            binding.numbering = .labels
            binding.requiresExplicitNumbers = true
            return binding
        }
        return nil
    }
}
