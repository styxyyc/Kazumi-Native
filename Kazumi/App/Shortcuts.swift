import AppIntents
import Foundation
import Observation

/// Keeps an intent submitted during cold launch until the SwiftUI scene can handle it.
/// No library names, URLs or playback history are indexed as system entities.
@MainActor @Observable
final class ShortcutRequests {
    enum Action: String { case resume, local, schedule, todayWatching }
    struct Request: Identifiable {
        let id = UUID()
        let action: Action
    }

    static let shared = ShortcutRequests()
    var pending: Request?
    func send(_ action: Action) { pending = Request(action: action) }
}

struct ResumeViewingIntent: AppIntent {
    static let title: LocalizedStringResource = "继续观看"
    static let description = IntentDescription("继续当前播放，或接着播放最近一部未看完的作品。")
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor
    func perform() async throws -> some IntentResult {
        ShortcutRequests.shared.send(.resume)
        return .result()
    }
}

struct LocalMediaIntent: AppIntent {
    static let title: LocalizedStringResource = "查看本地媒体"
    static let description = IntentDescription("打开导入文件和下载列表。")
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor
    func perform() async throws -> some IntentResult {
        ShortcutRequests.shared.send(.local)
        return .result()
    }
}

struct TodaysAnimeIntent: AppIntent {
    static let title: LocalizedStringResource = "查看今日放送"
    static let description = IntentDescription("回到时间表，显示今天放送的全部动画。")
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor
    func perform() async throws -> some IntentResult {
        ShortcutRequests.shared.send(.schedule)
        return .result()
    }
}

struct TodaysWatchingIntent: AppIntent {
    static let title: LocalizedStringResource = "查看今日在看"
    static let description = IntentDescription("打开今天的时间表，只显示标为“在看”的作品。")
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor
    func perform() async throws -> some IntentResult {
        ShortcutRequests.shared.send(.todayWatching)
        return .result()
    }
}

struct KazumiShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor { .teal }
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ResumeViewingIntent(),
            phrases: [
                "在\(.applicationName)继续观看", "用\(.applicationName)接着看",
            ], shortTitle: "继续观看", systemImageName: "play.fill")
        AppShortcut(
            intent: LocalMediaIntent(),
            phrases: [
                "查看\(.applicationName)本地媒体", "打开\(.applicationName)下载列表",
            ], shortTitle: "本地媒体", systemImageName: "arrow.down.circle")
        AppShortcut(
            intent: TodaysAnimeIntent(),
            phrases: [
                "打开\(.applicationName)时间表", "查看\(.applicationName)今日放送",
            ], shortTitle: "今日放送", systemImageName: "calendar")
        AppShortcut(
            intent: TodaysWatchingIntent(),
            phrases: [
                "查看\(.applicationName)今日在看", "用\(.applicationName)查看今天在追的动画",
            ], shortTitle: "今日在看", systemImageName: "calendar.badge.checkmark")
    }
}
