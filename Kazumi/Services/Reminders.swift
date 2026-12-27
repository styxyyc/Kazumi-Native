import Foundation
import KazumiCore
import Observation
import UserNotifications

@MainActor @Observable
final class ReminderStore {
    static let shared = ReminderStore()
    private(set) var items: [WeeklyReminder] = []
    private(set) var denied = false
    private(set) var loaded = false
    var opened: Show?
    private var revision = 0

    private init() {}

    private var center: UNUserNotificationCenter { .current() }

    func reminder(_ id: Int) -> WeeklyReminder? { items.first { $0.id == id } }

    func refresh() async {
        revision += 1
        let number = revision
        let settings = await center.notificationSettings()
        let requests = await center.pendingNotificationRequests()
        guard number == revision else { return }
        denied = settings.authorizationStatus == .denied
        items = requests.compactMap(ReminderDelegate.parse).sorted {
            ($0.weekday, $0.hour, $0.minute, $0.id) < ($1.weekday, $1.hour, $1.minute, $1.id)
        }
        loaded = true
    }

    func save(_ item: WeeklyReminder) async throws {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                denied = true
                throw MediaError.message("未获得通知权限。可在系统设置里允许通知后重试。")
            }
        case .denied:
            denied = true
            throw MediaError.message("通知已关闭，请在系统设置中允许通知。")
        default: break
        }
        try Task.checkCancellation()
        let request = ReminderDelegate.request(item)
        try await center.add(request)
        await refresh()
        guard reminder(item.id) == item else { throw MediaError.message("系统没有保留本条提醒，请稍后重试。") }
    }

    func remove(_ item: WeeklyReminder) {
        revision += 1
        center.removePendingNotificationRequests(withIdentifiers: [item.identifier])
        center.removeDeliveredNotifications(withIdentifiers: [item.identifier])
        items.removeAll { $0.id == item.id }
    }
}

/// Install at launch to capture both cold-start and warm-start notification actions.
final class ReminderDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = ReminderDelegate()

    static func request(_ item: WeeklyReminder) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = "到了每周放送提醒时间，点按查看剧集。"
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: item.components, repeats: true)
        return UNNotificationRequest(identifier: item.identifier, content: content, trigger: trigger)
    }

    static func parse(_ request: UNNotificationRequest) -> WeeklyReminder? {
        guard let trigger = request.trigger as? UNCalendarNotificationTrigger, trigger.repeats else { return nil }
        return WeeklyReminder(
            identifier: request.identifier, title: request.content.title, components: trigger.dateComponents)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async
        -> UNNotificationPresentationOptions
    {
        [.banner, .list]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
            let item = Self.parse(response.notification.request)
        else { return }
        await MainActor.run { ReminderStore.shared.opened = item.show }
    }
}
