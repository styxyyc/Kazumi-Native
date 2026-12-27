import Foundation

public extension MediaLibrary {
    /// Local-only matching. Titles, file names and group names stay on the device.
    func matching(_ query: SearchOptions, includingFiles: Bool = true) -> [LibraryEntry] {
        let normalized = Self.fold(query.keyword)
        let tokens = normalized.split(whereSeparator: \.isWhitespace).map(String.init)
        let tag = query.tag?.nonEmpty.map(Self.fold)
        let year = query.year.map(String.init)
        var matches: [(score: Int, entry: LibraryEntry)] = []
        for item in entries.values {
            let show = item.show
            guard year == nil || year == show.year else { continue }
            if let tag, !(show.tags + [show.format]).contains(where: { Self.fold($0) == tag }) { continue }
            if tokens.isEmpty {
                matches.append((0, item))
                continue
            }
            let titles = [show.title, show.original, item.match?.originalTitle ?? ""].map(Self.fold)
            let title = titles.joined(separator: " ")
            var rank = 0
            if titles.contains(normalized) {
                rank = 4
            } else if titles.contains(where: { $0.hasPrefix(normalized) }) {
                rank = 3
            } else if tokens.allSatisfy({ title.contains($0) }) {
                rank = 2
            } else {
                let other = Self.fold(
                    ([show.studio, show.year].compactMap { $0 } + show.tags + item.groups).joined(separator: " "))
                let missing = tokens.filter { !other.contains($0) && !title.contains($0) }
                if missing.isEmpty {
                    rank = 1
                } else if includingFiles
                    && item.files.values.contains(where: { file in
                        let name = Self.fold(file.displayName)
                        return missing.allSatisfy { name.contains($0) }
                    })
                {
                    rank = 1
                }
            }
            if rank > 0 { matches.append((rank, item)) }
        }
        return matches.sorted { a, b in
            let left = a.entry, right = b.entry
            switch query.sort {
            case .match:
                if a.score != b.score { return a.score > b.score }
            case .heat:
                if (left.show.votes ?? 0) != (right.show.votes ?? 0) {
                    return (left.show.votes ?? 0) > (right.show.votes ?? 0)
                }
            case .score:
                if (left.show.score ?? 0) != (right.show.score ?? 0) {
                    return (left.show.score ?? 0) > (right.show.score ?? 0)
                }
            case .rank:
                let x = left.show.rank.flatMap { $0 > 0 ? $0 : nil } ?? .max
                let y = right.show.rank.flatMap { $0 > 0 ? $0 : nil } ?? .max
                if x != y { return x < y }
            }
            if left.updated != right.updated { return left.updated > right.updated }
            return left.id < right.id
        }.map(\.entry)
    }

    private static func fold(_ value: String) -> String {
        value.trimmed.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "zh_Hans"))
    }
}
