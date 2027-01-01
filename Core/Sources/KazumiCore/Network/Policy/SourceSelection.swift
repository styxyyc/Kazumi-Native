import Foundation

struct SourceSelection: Equatable, Sendable {
    var catalog = PublicCatalogSources()
    var rules = RuleSourceMode.automatic
}

/// A user-provided public Bangumi-compatible endpoint. The prefix is local
/// configuration and is never sent to diagnostics or attached to account calls.
public struct PublicCatalogSources: Equatable, Sendable {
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
    public let mode: Mode
    public let mirror: URL?

    public init() {
        mode = .automatic
        mirror = nil
    }

    public init(mode: Mode, address: String) throws {
        self.mode = mode
        let input = address.trimmed
        if input.isEmpty {
            guard mode != .preferMirror else { throw MediaError.message("请先填写公开镜像地址。") }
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

/// Only the public default repository can use these five distributions.
/// Prefix services receive a fixed GitHub root, never a custom repository.
public enum RuleSourceMode: String, CaseIterable, Sendable {
    case automatic, raw, gitCode, ghProxy, ghFast, jsDelivr

    var endpoints: [RuleEndpoint] {
        switch self {
        case .automatic: [.raw, .gitCode, .jsDelivr, .ghProxy, .ghFast]
        case .raw: [.raw]
        case .gitCode: [.gitCode]
        case .ghProxy: [.ghProxy]
        case .ghFast: [.ghFast]
        case .jsDelivr: [.jsDelivr]
        }
    }

    public var label: String {
        switch self {
        case .automatic: "自动（推荐）"
        case .raw: "仅 GitHub 原站"
        default: endpoints[0].label
        }
    }
}

public enum RuleEndpoint: String, Codable, Sendable, CaseIterable {
    case raw, gitCode, jsDelivr, ghProxy, ghFast

    var root: String {
        switch self {
        case .raw: return PublicResourcePolicy.ruleRoot
        case .ghProxy: return "https://gh-proxy.org/" + PublicResourcePolicy.ruleRoot
        case .ghFast: return "https://ghfast.top/" + PublicResourcePolicy.ruleRoot
        case .gitCode: return "https://raw.gitcode.com/gh_mirrors/ka/KazumiRules/raw/main/"
        case .jsDelivr: return "https://cdn.jsdelivr.net/gh/Predidit/KazumiRules@main/"
        }
    }

    var host: String { URL(string: root)?.host ?? "" }
    public var label: String {
        switch self {
        case .raw: return "GitHub Raw"
        case .ghProxy: return "gh-proxy"
        case .ghFast: return "ghfast"
        case .gitCode: return "GitCode"
        case .jsDelivr: return "jsDelivr"
        }
    }

    func request(_ file: String) throws -> URLRequest {
        URLRequest(url: try WebAddress.checked(root).appendingPathComponent(file))
    }
}
