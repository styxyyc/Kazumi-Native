import Foundation
import KazumiCore
import SwiftUI

enum AppSheet: Identifiable {
    #if os(macOS)
    case folder(MovieFolder)
    case ruleBrowser
    #endif
    case incoming(IncomingBatch)
    case organize(Show)
    case reminder(Show)
    case reminderList
    case settings
    case open
    case sources(PlayRequest)
    case downloads(Playlist)
    case rules
    case backup
    var id: String {
        switch self {
        #if os(macOS)
        case .folder(let folder): "folder-" + folder.id.uuidString
        case .ruleBrowser: "rule-browser"
        #endif
        case .incoming(let batch): "incoming-" + batch.id.uuidString
        case .settings: "settings"
        case .organize(let show): "organize-\(show.id)"
        case .reminder(let show): "reminder-\(show.id)"
        case .reminderList: "reminder-list"
        case .open: "open"
        case .sources(let request): request.id.uuidString
        case .downloads(let queue): "downloads-" + queue.id.uuidString
        case .rules: "rules"
        case .backup: "backup"
        }
    }
}

enum MainTab: String { case home, library, schedule, search }
