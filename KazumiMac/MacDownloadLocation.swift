import Foundation
import KazumiCore

enum MacDownloadLocation {
    /// nsurlsessiond can report an alternate mount prefix for the app's own
    /// container. Keep only a package immediately inside this bundle's cache.
    static func path(_ url: URL, home: URL, bundle: String? = Bundle.main.bundleIdentifier) -> String? {
        if let local = AssetPath.managed(url, home: home) { return local }
        guard url.isFileURL, let bundle, !bundle.isEmpty, !bundle.contains("/"),
            url.pathExtension.lowercased() == "movpkg"
        else { return nil }
        let path = ["Library", "Caches", "com.apple.nsurlsessiond", "Downloads", bundle]
        let parent = url.standardizedFileURL.deletingLastPathComponent()
        guard Array(parent.pathComponents.suffix(path.count)) == path else { return nil }
        let relative = (path + [url.lastPathComponent]).joined(separator: "/")
        guard let local = AssetPath.absolute(relative, home: home),
            FileManager.default.fileExists(atPath: local.deletingLastPathComponent().path)
        else { return nil }
        return relative
    }
}
