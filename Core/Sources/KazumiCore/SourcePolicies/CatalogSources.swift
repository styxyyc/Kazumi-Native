import Foundation

/// Public Bangumi sources. An optional user-supplied prefix is local
/// configuration and is never sent to diagnostics or attached to account calls.
public struct PublicCatalogSources: Equatable, Sendable {
    #if canImport(KazumiECH)
    public static let supportsECH = true
    #else
    public static let supportsECH = false
    #endif

    public enum Mode: String, CaseIterable, Sendable {
        case automatic, original, preferMirror
        public var label: String {
            switch self {
            case .automatic: "自动（推荐）"
            case .original: "仅官方原站"
            case .preferMirror: "优先镜像"
            }
        }
    }
    public private(set) var mode: Mode
    public let mirror: URL?

    public var originalOnly: Self {
        var copy = self
        copy.mode = .original
        return copy
    }

    // The operator publishes separate API and Next hosts for client integration.
    // https://bangumi.tv/group/topic/462456
    func mirrorBase(for origin: URL) -> URL? {
        guard mode != .original else { return nil }
        if let mirror { return mirror }
        switch origin.host {
        case "api.bgm.tv": return URL(string: "https://api.agm.lat/")
        case "next.bgm.tv": return URL(string: "https://next.agm.lat/")
        default: return nil
        }
    }

    public init() {
        mode = .automatic
        mirror = nil
    }

    public init(mode: Mode, address: String) throws {
        self.mode = mode
        let input = address.trimmed
        if input.isEmpty {
            mirror = nil
            return
        }
        let invalid = MediaError.message("请填写公开 HTTPS 域名，可带路径，不能包含账号、参数或片段。")
        guard input.utf8.count <= 512, !input.contains("%"), !input.contains("\\"),
            let url = try? WebAddress.checked(input), url.query == nil, url.fragment == nil,
            url.port == nil || url.port == 443,
            let host = url.host?.lowercased(), ServerHost.normalized(host) == host,
            let last = host.split(separator: ".").last, last.utf8.allSatisfy({ (97...122).contains($0) }),
            !["api.bgm.tv", "next.bgm.tv", "api.kazumi.fyi"].contains(host)
        else { throw invalid }
        let path = url.path(percentEncoded: true)
        guard !path.contains("//"),
            path.split(separator: "/").allSatisfy({ part in
                part != "." && part != ".."
                    && part.utf8.allSatisfy {
                        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                            || [45, 46, 95, 126].contains($0)
                    }
            })
        else { throw invalid }
        mirror = url.hasDirectoryPath ? url : url.appendingPathComponent("", isDirectory: true)
    }
}
