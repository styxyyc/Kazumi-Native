import Foundation

public struct HomeHighlight: Sendable, Equatable, Identifiable {
    public let show: Show
    public let caption: String
    public var id: Int { show.id }
}

extension MediaLibrary {
    /// No personalized network requests. Rank only the supplied public discovery catalog.
    public func suggestions(in catalog: [Show], limit: Int = 18) -> [HomeHighlight] {
        guard limit > 0 else { return [] }
        let common: Set<String> = [
            "tv", "ova", "ona", "web", "日本", "动画", "动画片", "日本动画", "日本动漫",
            "剧场版", "tv动画", "短片", "动漫", "电影", "连载中", "系列", "中国", "国创",
        ]
        func key(_ text: String) -> String {
            text.trimmed.folding(options: [.widthInsensitive, .caseInsensitive], locale: nil).lowercased()
        }
        func meaningful(_ value: String) -> Bool {
            value.count >= 2 && !common.contains(value) && !value.contains(where: \.isNumber)
        }
        var blocked = Set(entries.keys)
        var studios: [String: Int] = [:]
        var interests: [String: Int] = [:]
        for entry in entries.values {
            if let matched = entry.match?.subjectID { blocked.insert(matched) }
            guard entry.favorite, !entry.show.isPersonal, entry.shelf != .dropped else { continue }
            if let name = entry.show.studio?.nonEmpty { studios[key(name), default: 0] += 1 }
            for tag in Set(entry.show.tags.map(key)).filter(meaningful) { interests[tag, default: 0] += 1 }
        }
        if studios.isEmpty && interests.isEmpty { return [] }
        var scored: [(value: HomeHighlight, priority: Int)] = []
        for show in catalog.unique() where show.id > 0 && !blocked.contains(show.id) {
            let studio = show.studio.flatMap { studios[key($0)] } ?? 0
            var seen = Set<String>()
            let tags = show.tags.compactMap { tag -> (String, Int)? in
                let normalized = key(tag)
                guard let frequency = interests[normalized], seen.insert(normalized).inserted else { return nil }
                return (tag, frequency)
            }.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
            guard studio > 0 || !tags.isEmpty else { continue }
            let points = tags.prefix(4).reduce(0) { $0 + 3 + min($1.1, 4) } + (studio > 0 ? 6 + min(studio, 3) : 0)
            let description =
                studio > 0 ? (show.studio ?? "") + " 制作" : tags.prefix(2).map(\.0).joined(separator: " · ")
            scored.append((HomeHighlight(show: show, caption: description), points))
        }
        return scored.sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            let a = $0.value.show.score ?? 0, b = $1.value.show.score ?? 0
            if a != b { return a > b }
            return $0.value.id < $1.value.id
        }.prefix(limit).map(\.value)
    }

    /// Dates in the public catalog are broadcast dates. A broadcast is never a promise that
    /// a playable source exists. Exclude future, invalid, old and already completed episodes.
    public func recentBroadcasts(
        episodes: [Int: [Episode]], today: Date = Date(), zone: TimeZone = .current
    ) -> [HomeHighlight] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let end = calendar.startOfDay(for: today)
        guard let begin = calendar.date(byAdding: .day, value: -13, to: end) else { return [] }
        var rows: [(HomeHighlight, Date)] = []
        for (id, list) in episodes {
            guard let entry = entries[id], id > 0, entry.shelf == .watching else { continue }
            var recent: (day: Date, episode: Episode)?
            for episode in list where episode.number > 0 && entry.progress[episode.number]?.completed != true {
                let values = episode.date.split(separator: "-", omittingEmptySubsequences: false)
                guard episode.date.utf8.count == 10, values.count == 3, values[0].count == 4,
                    values[1].count == 2, values[2].count == 2,
                    values.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
                    let year = Int(values[0]), let month = Int(values[1]), let day = Int(values[2]),
                    (1...12).contains(month), (1...31).contains(day),
                    let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                    calendar.component(.day, from: date) == day,
                    date >= begin, date <= end
                else { continue }
                if let best = recent, (best.day, best.episode.number) >= (date, episode.number) { continue }
                recent = (date, episode)
            }
            if let recent {
                let day = calendar.component(.day, from: recent.day)
                let month = calendar.component(.month, from: recent.day)
                let stamp = recent.day == end ? "今日" : "\(month)月\(day)日"
                rows.append(
                    (HomeHighlight(show: entry.show, caption: stamp + " · " + recent.episode.label), recent.day))
            }
        }
        return rows.sorted { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 > $1.1 }.map(\.0)
    }
}
