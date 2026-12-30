import Foundation

/// A read-only view of the online watch positions in an official Kazumi history snapshot.
public struct OfficialHistorySnapshot: Sendable {
    public struct Entry: Identifiable, Sendable {
        public let id: Int
        public let show: Show
        public let sourcePosition: Int
        public let sourceTitle: String
        public let sourceName: String
        public let elapsed: Double
        public let updated: Date

        /// The source list position can differ from the episode confirmed by the user.
        public func applying(to current: MediaLibrary, episode: Int) throws -> MediaLibrary {
            guard (1...100_000).contains(episode) else {
                throw MediaError.message("请输入有效的本季集号。")
            }
            let local = current.entries[show.id]
            if let total = local?.show.episodeCount, total > 0, episode > total {
                throw MediaError.message("本机记录本季共 \(total) 集，请核对集号。")
            }
            if let mark = local?.progress[episode] {
                guard !mark.completed else { throw MediaError.message("本机已看完这一集，已保留原记录。") }
                guard mark.updated < updated else {
                    throw MediaError.message("本机这集的观看时间相同或更晚，已保留原进度。")
                }
            }
            // A bookmark must not promote a wish to watching or change preference merge order.
            var result = current
            result.entries[show.id, default: LibraryEntry(show: show, updated: .distantPast)]
                .progress[episode] = PlaybackMark(episode: episode, elapsed: elapsed, updated: updated)
            return result
        }
    }

    public let entries: [Entry]
    public let skippedCount: Int

    public init(data: Data) throws {
        guard data.count <= 32 << 20 else { throw MediaError.tooLarge }
        guard let root = try? JSONValue(data: data), case .array(let rows) = root["histories"] else {
            throw MediaError.message("无法读取观看历史，请选择官方 Kazumi 的历史快照 snapshot.json。")
        }
        guard root["schemaVersion"] == .int(1) else {
            throw MediaError.message("暂不支持这个版本的官方 Kazumi 历史快照。")
        }
        func text(_ field: JSONValue) -> String {
            guard case .string(let value) = field else { return "" }
            return value.trimmed
        }
        let newest = Date().addingTimeInterval(7 * 24 * 3600)
        entries = rows.enumerated().compactMap { index, row -> Entry? in
            let item = row["bangumiItem"]
            let original = text(item["name"])
            // Version 1 defaults a missing entryKind to online.
            guard row["entryKind"] == .null || row["entryKind"] == .string("online"),
                item["type"] == .int(2), case .int(let id) = item["id"], id > 0,
                let title = text(item["nameCn"]).nonEmpty ?? original.nonEmpty,
                title.count <= 1000, original.count <= 1000,
                case .int(let position) = row["lastWatchEpisode"], (1...100_000).contains(position)
            else { return nil }

            let progress = row["progresses"][String(position)]
            guard progress["episode"] == .int(position), let ms = progress["progressMs"].number,
                ms > 0, ms < 1_000_000_000_000
            else { return nil }
            let stamp = progress["updatedAtMs"].number ?? 0
            let watched = stamp > 0 ? stamp : (row["lastWatchTime"].number ?? 0)
            let date = Date(timeIntervalSince1970: watched / 1000)
            guard watched > 0, date <= newest else { return nil }
            return Entry(
                id: index, show: Show(id: id, title: title, original: original), sourcePosition: position,
                sourceTitle: text(row["lastWatchEpisodeName"]), sourceName: text(row["adapterName"]),
                elapsed: ms / 1000, updated: date)
        }.sorted { $0.updated > $1.updated }
        skippedCount = rows.count - entries.count
    }
}
