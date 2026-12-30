import Foundation

/// AVURLAsset and background downloads have no per-item guarantee that all
/// subrequests use the app's explicit proxy. Local files remain available.
public enum PlaybackNetwork {
    public static func allowsSystemPlayer(_ url: URL, route: CatalogRoute) -> Bool {
        url.isFileURL || route == .system
    }

    public static let downloadBoundary =
        "系统下载无法保证全程使用指定代理。已停用新下载并停止未完成的传输，已下载内容仍可播放。"

    public static func checkDownload(_ route: CatalogRoute) throws {
        guard route == .system else { throw MediaError.message(downloadBoundary) }
    }

    /// A direct file transfer can also reveal a playlist at its final URL or in its response headers.
    public static func isPlaylistDownload(_ url: URL, mimeType: String? = nil) -> Bool {
        if HLSGrant.hasPlaylistExtension(url) { return true }
        switch mimeType?.lowercased() {
        case "application/vnd.apple.mpegurl", "audio/mpegurl", "application/x-mpegurl", "audio/x-mpegurl":
            return true
        default: return false
        }
    }

    /// Zero delegates to AVFoundation when the path is unknown. Keep the
    /// silent preview and local playback independent of the streaming target.
    public static func forwardBuffer(
        _ path: NetworkPathFingerprint?, lowPower: Bool, thermal: ProcessInfo.ThermalState = .nominal
    ) -> TimeInterval {
        guard let path, path.status == .satisfied else { return 0 }
        if path.constrained || lowPower || thermal == .serious || thermal == .critical { return 4 }
        if path.metered { return 6 }
        if !path.interfaces.isDisjoint(with: [.wifi, .ethernet]) { return 16 }
        return 0
    }
}
