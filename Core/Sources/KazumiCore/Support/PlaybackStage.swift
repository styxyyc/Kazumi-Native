import Foundation

public enum PlaybackStage: String, CaseIterable, Sendable {
    case matching = "作品与集号"
    case page = "视频页面"
    case preparing = "媒体准备"
    case manifest = "播放清单"
    case segment = "媒体数据"
    case decode = "媒体解码"
    case firstFrame = "首帧"
    case audio = "音频"
    case progress = "播放进度"
}
