import Foundation

/// An episode number is trustworthy only when it occurs once. Unlabelled lists can use their
/// natural order. Mixing the two interpretations between lookup and playback shifts the episode.
struct EpisodeNumbering {
    let numbers: [Int?]
    let hasLabels: Bool
    let uniqueLabels: [Int: Int]
    let ambiguous: Set<Int>

    init(_ episodes: [SourceEpisode], automaticCatalog: [Episode] = []) {
        numbers = episodes.map(\.number)
        var seen: [Int: Int] = [:]
        var ambiguous = Set<Int>()
        for (index, number) in numbers.enumerated() {
            guard let number else { continue }
            if seen.updateValue(index, forKey: number) != nil { ambiguous.insert(number) }
        }
        hasLabels = !seen.isEmpty
        // When the season starts at catalog 13, EP13 alone cannot prove its 13th episode.
        // If EP1 is also present, choosing between them still needs a tap.
        for entry in automaticCatalog {
            guard let ordinal = Int(entry.ordinal), (1...100_000).contains(ordinal),
                ordinal != entry.number, seen[ordinal] != nil
            else { continue }
            ambiguous.insert(ordinal)
            ambiguous.insert(entry.number)
        }
        for number in ambiguous { seen[number] = nil }
        self.ambiguous = ambiguous
        uniqueLabels = seen
    }

    func index(for number: Int) -> Int? {
        if hasLabels { return uniqueLabels[number] }
        guard number > 0, number <= numbers.count else { return nil }
        return number - 1
    }
}

extension SourceLineup {
    /// A suggestion still requires a tap. Never infer a season offset from row order.
    public static func suggestion(
        for number: Int, catalog: [Episode], roads: [SourceRoad], candidate: RuleBinding, saved: RuleBinding? = nil
    ) -> (index: Int, saved: RuleBinding?)? {
        guard (1...100_000).contains(number), roads.indices.contains(candidate.road) else { return nil }
        let road = roads[candidate.road]
        if let saved, saved.requiresExplicitNumbers != true,
            saved.ruleID == candidate.ruleID, saved.source == candidate.source,
            saved.roadName.map({ $0 == road.name }) ?? (saved.road == candidate.road)
        {
            guard let lineup = try? Self(roads: roads, binding: saved, episode: number),
                lineup.binding.road == candidate.road,
                let index = road.episodes.firstIndex(of: lineup.episodes[lineup.initial].source),
                road.episodes[index].explicitlyNumbered
            else { return nil }
            return (index, saved)
        }

        let entries = catalog.filter { $0.number == number }
        guard entries.count <= 1 else { return nil }
        let labels = EpisodeNumbering(road.episodes)
        var target = number
        if let entry = entries.first {
            guard let ordinal = Int(entry.ordinal), (1...100_000).contains(ordinal) else { return nil }
            if ordinal != number, labels.numbers.contains(ordinal) {
                // Even a duplicate season label is contrary evidence. It won't
                // appear in uniqueLabels, so check the original numbers here.
                guard !labels.numbers.contains(number) else { return nil }
                target = ordinal
            }
        }
        guard let index = labels.uniqueLabels[target], road.episodes[index].explicitlyNumbered,
            !catalog.contains(where: { $0.number != number && Int($0.ordinal) == target })
        else { return nil }
        return (index, nil)
    }
}

/// Joins one catalog episode to a selection in a provider's response. The resulting numbering
/// policy travels with the binding and is checked when the provider is queried again.
public struct SourceLineup: Sendable {
    public struct Entry: Sendable {
        public let number: Int
        public let source: SourceEpisode
    }
    public let binding: RuleBinding
    public let episodes: [Entry]
    public let initial: Int

    /// Keep the same chapter response available for a later, explicit play action.
    /// A requested target with conflicting labels must not look like a missing episode.
    public static func listedEpisodes(
        showID: Int, binding: RuleBinding, catalog: [Episode] = [], checking target: Int? = nil,
        enabled: [SourceRule], using transport: any RuleTransport
    ) async throws -> (road: Int, numbers: [Int], roads: [SourceRoad]) {
        let uncertain = MediaError.message(
            target == nil ? "无法确认上次来源的分集编号，请手动核对。" : "无法确认待看集的编号，请打开详情核对。")
        guard showID > 0, binding.source.nonEmpty != nil,
            target.map({ (1...100_000).contains($0) }) ?? true,
            let rule = enabled.first(where: { $0.id == binding.ruleID }),
            binding.numbering == nil || binding.numbering == .labels,
            (-100_000...100_000).contains(binding.offset)
        else { throw uncertain }
        let roads = try await rule.roads(source: binding.source, using: transport)
        let index = try roadIndex(in: roads, for: binding)
        let road = roads[index]
        guard roads.lazy.filter({ $0.name == road.name }).prefix(2).count == 1 else { throw uncertain }
        let info = EpisodeNumbering(
            road.episodes, automaticCatalog: binding.requiresExplicitNumbers == true ? catalog : [])
        let numbers = info.uniqueLabels.compactMap { label, row -> Int? in
            let position = label - binding.offset
            guard (1...100_000).contains(position), road.episodes[row].explicitlyNumbered else { return nil }
            return position
        }.sorted()
        guard !numbers.isEmpty else { throw uncertain }
        // Other clear labels can survive even when the requested episode was filtered out.
        if let target, !numbers.contains(target) {
            let label = target + binding.offset
            if info.ambiguous.contains(label) || info.uniqueLabels[label] != nil { throw uncertain }
        }
        return (index, numbers, roads)
    }

    private static func roadIndex(in roads: [SourceRoad], for previous: RuleBinding) throws -> Int {
        if let name = previous.roadName,
            !roads.indices.contains(previous.road) || roads[previous.road].name != name
        {
            let positions = roads.indices.filter { roads[$0].name == name }
            guard positions.count == 1, let found = positions.first else {
                throw MediaError.message("上次的线路已经变更，请重新选择。")
            }
            return found
        }
        guard roads.indices.contains(previous.road) else {
            throw MediaError.message("上次的线路已失效，请重新选择。")
        }
        return previous.road
    }

    public init(
        roads: [SourceRoad], binding previous: RuleBinding, episode: Int, catalog: [Episode] = [],
        selecting explicit: Int? = nil
    ) throws {
        let mismatch = MediaError.message("没有找到可确认的第 \(episode) 集，请重新核对视频源的分集编号。")
        guard (1...100_000).contains(episode), (-100_000...100_000).contains(previous.offset) else {
            throw mismatch
        }
        var updated = previous
        updated.road = try Self.roadIndex(in: roads, for: previous)
        let road = roads[updated.road]
        guard !road.episodes.isEmpty, road.episodes.count <= 100_000 else { throw mismatch }
        updated.roadName = road.name
        let automatic = previous.requiresExplicitNumbers == true && explicit == nil
        let info = EpisodeNumbering(road.episodes, automaticCatalog: automatic ? catalog : [])
        var mapping: [Int: Int] = [:]
        if let explicit {
            guard road.episodes.indices.contains(explicit) else { throw mismatch }
            updated.requiresExplicitNumbers = nil
            if !info.hasLabels {
                updated.numbering = .order
                updated.offset = explicit + 1 - episode
            } else if let number = info.numbers[explicit], info.uniqueLabels[number] == explicit {
                updated.numbering = .labels
                updated.offset = number - episode
            } else {
                updated.offset = 0
                updated.numbering = .single(number: episode, index: explicit, title: road.episodes[explicit].name)
            }
        }

        let mode = updated.numbering ?? (info.hasLabels ? .labels : .order)
        switch mode {
        case .labels:
            guard info.hasLabels else { throw mismatch }
            for (label, index) in info.uniqueLabels {
                if updated.requiresExplicitNumbers == true, !road.episodes[index].explicitlyNumbered { continue }
                mapping[label - updated.offset] = index
            }
        case .order:
            guard !info.hasLabels else { throw mismatch }
            for index in road.episodes.indices { mapping[index + 1 - updated.offset] = index }
        case .single(let number, let index, let title):
            // A special or ambiguous entry is associated with only the episode that was confirmed.
            guard number == episode, road.episodes.indices.contains(index), road.episodes[index].name == title
            else {
                throw mismatch
            }
            if explicit == nil, road.episodes.lazy.filter({ $0.name == title }).prefix(2).count != 1 {
                throw mismatch
            }
            mapping[episode] = index
        }
        updated.numbering = mode
        let result = mapping.compactMap { number, index -> Entry? in
            guard (1...100_000).contains(number) else { return nil }
            return Entry(number: number, source: road.episodes[index])
        }.sorted { $0.number < $1.number }
        guard let start = result.firstIndex(where: { $0.number == episode }) else { throw mismatch }
        episodes = result
        initial = start
        binding = updated
    }
}
