import Foundation

@MainActor enum PlaybackPresentation {
    static func loading(
        recovering: Bool, comparing: Bool, resolving: Bool, search: PlaybackLookup?, track: PlayTrack
    ) -> String {
        #if os(macOS)
        if recovering { return "缓冲较久，正在试播备用源" }
        #else
        if recovering { return "正在尝试备用源" }
        #endif
        if comparing { return "正在比较起播速度和下载带宽" }
        if !resolving { return "正在缓冲" }
        if let search, search.currentRule?.id != track.rule?.id {
            return "正在尝试 " + search.status
        }
        return "正在解析视频"
    }

    static func permitsDismissal(changed: Bool) -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        // After the menu closes, XCTest reads the new item's first displayed time from the pause button.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-UITesting"), arguments.contains("-observeEpisodeRestart"),
            changed
        {
            return false
        }
        #endif
        return true
    }

    static func installFixture(_ overlays: EpisodeText) {
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if ProcessInfo.processInfo.arguments.contains("-fixtureOverlays") {
            let captions =
                "1\n00:00:00,000 --> 00:00:11,000\n湖面映着最后一缕夕阳。\n\n"
                + "2\n00:00:11,000 --> 00:00:40,000\n远山渐渐隐入夜色。\nDistant hills fade into the night."
            let comments =
                #"[{"p":"0.1,5,16777215","m":"今天的湖面好安静"},{"p":"0.4,1,13628927","m":"晚风和归鸟"},{"p":"1.1,1,16777215","m":"喜欢这个颜色"},{"p":"15,1,16773292","m":"太阳落山了"}]"#
            overlays.diagnostic(captions, comments)
        }
        #endif
    }
}
