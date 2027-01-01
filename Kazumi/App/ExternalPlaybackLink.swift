import Foundation
import KazumiCore
import SwiftUI

@MainActor final class ExternalPlaybackLink {
    private var ticket: (InfuseTicket, Show, Int)?

    static func open(_ url: URL) async -> Bool {
        #if os(iOS)
        await UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }

    func launchInfuse(_ info: InfuseTicket, for show: Show, episode: Int, openExternalURL: (URL) async -> Bool) async -> Bool {
        ticket = (info, show, episode)
        if await openExternalURL(info.link) { return true }
        if ticket?.0.id == info.id { ticket = nil }
        return false
    }

    func receive(
        _ url: URL, library: MediaLibrary,
        edit: (Show, (inout LibraryEntry) -> Void) -> Void, report: (String) -> Void
    ) {
        guard let (token, show, episode) = ticket, let result = token.callback(url) else { return }
        ticket = nil
        switch result {
        case .closed(let seconds):
            let previous = library.entries[show.id]?.progress[episode]
            edit(show) {
                $0.record(.init(episode: episode, elapsed: Double(seconds), duration: previous?.duration ?? 0))
            }
        case .failed: report("Infuse 没有成功播放。可以用内置播放器重试。")
        }
    }
}
