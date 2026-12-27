import Foundation

/// A local item keeps its negative identifier. Catalog artwork can be removed without moving files or marks.
public struct PersonalMatch: Codable, Sendable, Equatable {
    public let subjectID: Int
    public let originalTitle: String
    public let startingEpisode: Int
    public var isValid: Bool {
        subjectID > 0 && (1...100_000).contains(startingEpisode) && originalTitle.nonEmpty != nil
            && originalTitle.count <= 1000
    }
    public var webURL: URL? { URL(string: "https://bgm.tv/subject/\(subjectID)") }
}

public extension LibraryEntry {
    var localNumbers: [Int] {
        Set(files.keys).union(links.keys).union(progress.keys).sorted()
    }

    var appendNumber: Int { max(show.episodeCount ?? 0, localNumbers.last ?? 0) + 1 }

    mutating func rename(_ title: String) throws {
        guard show.isPersonal, let title = title.nonEmpty, title.count <= 300, !title.contains(where: \.isNewline)
        else {
            throw MediaError.message("请输入 1 至 300 字的本地名称。")
        }
        show.title = title
        if let link = match {
            match = PersonalMatch(
                subjectID: link.subjectID, originalTitle: title, startingEpisode: link.startingEpisode)
        }
        updated = Date()
    }

    mutating func associate(_ subject: Show, startingEpisode: Int) throws {
        let link = PersonalMatch(
            subjectID: subject.id, originalTitle: match?.originalTitle ?? show.title,
            startingEpisode: startingEpisode)
        guard show.isPersonal, link.isValid, subject.title.nonEmpty != nil else { throw MediaError.unexpectedData }
        let last = max(1, localNumbers.last ?? show.episodeCount ?? 1)
        guard last <= 100_000, startingEpisode + last - 1 <= 100_000 else { throw MediaError.unexpectedData }
        if let total = subject.episodeCount, total > 0, startingEpisode > total {
            throw MediaError.message("起始集数超过所选条目的集数。")
        }
        show = Show(
            id: id, title: subject.title, original: subject.original, image: subject.image,
            thumbnail: subject.thumbnail,
            summary: subject.summary, score: subject.score, votes: subject.votes, rank: subject.rank,
            date: subject.date,
            format: subject.format, tags: subject.tags, episodeCount: show.episodeCount, studio: subject.studio,
            weekday: subject.weekday)
        match = link
        updated = Date()
    }

    mutating func clearMatch() {
        guard show.isPersonal, let match else { return }
        show = Show(id: id, title: match.originalTitle, episodeCount: show.episodeCount)
        self.match = nil
        updated = Date()
    }

    func localEpisodes(catalog: [Episode] = []) -> [Episode] {
        let index = Dictionary(catalog.map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        let start = match?.startingEpisode ?? 1
        return localNumbers.map { number in
            let remote = match == nil ? nil : index[start + number - 1]
            return Episode(
                id: number, number: number,
                title: remote?.title.nonEmpty ?? files[number]?.episodeTitle(for: number) ?? show.title,
                date: remote?.date ?? "", duration: remote?.duration, synopsis: remote?.synopsis ?? "")
        }
    }
}
