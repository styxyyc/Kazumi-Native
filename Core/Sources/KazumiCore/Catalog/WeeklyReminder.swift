import Foundation

/// Bangumi uses Monday = 1 and Sunday = 7. Calendar weekday components start at Sunday.
public struct WeeklyReminder: Identifiable, Hashable, Sendable {
    public let id: Int
    public let title: String
    public let weekday: Int
    public let hour: Int
    public let minute: Int
    public static let prefix = "kazumi.weekly."
    public static let days = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    public init?(show: Show, weekday: Int, hour: Int, minute: Int) {
        guard show.id > 0, let title = show.title.nonEmpty, (1...7).contains(weekday), (0..<24).contains(hour),
            (0..<60).contains(minute)
        else { return nil }
        self.id = show.id
        self.title = String(title.prefix(140))
        self.weekday = weekday
        self.hour = hour
        self.minute = minute
    }

    public init?(identifier: String, title: String, components: DateComponents) {
        guard identifier.hasPrefix(Self.prefix), let id = Int(identifier.dropFirst(Self.prefix.count)),
            let day = components.weekday, (1...7).contains(day), let hour = components.hour,
            let minute = components.minute
        else { return nil }
        self.init(show: Show(id: id, title: title), weekday: (day + 5) % 7 + 1, hour: hour, minute: minute)
        guard self.identifier == identifier else { return nil }
    }

    public var identifier: String { Self.prefix + String(id) }
    public var components: DateComponents { DateComponents(hour: hour, minute: minute, weekday: weekday % 7 + 1) }
    public var timeLabel: String { Self.days[weekday - 1] + " " + String(format: "%02d:%02d", hour, minute) }
    public var show: Show { Show(id: id, title: title, weekday: weekday) }
}
