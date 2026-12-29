/// Apply the same local filter to a weekday or a quarter without reordering its shows.
public enum ScheduleFilter: String, CaseIterable, Sendable {
    case all = "全部"
    case watching = "在看"
    case collected = "已收藏"

    public func apply(to shows: [Show], in library: MediaLibrary) -> [Show] {
        switch self {
        case .all: shows
        case .watching: shows.filter { library.entries[$0.id]?.shelf == .watching }
        case .collected: shows.filter { library.entries[$0.id]?.isCollected == true }
        }
    }
}

extension LibraryEntry {
    /// A broadcast date says nothing about which episodes a source has published.
    public var scheduleProgress: (text: String, resumeEpisode: Int?) {
        guard let mark = latest else { return ("暂无观看记录", nil) }
        let episode = "第 \(mark.episode) 集"
        let text = mark.completed ? "已看完" + episode : episode + " · " + MediaTime.string(mark.elapsed)
        return (text, hasContinuation ? nextEpisode : nil)
    }
}
