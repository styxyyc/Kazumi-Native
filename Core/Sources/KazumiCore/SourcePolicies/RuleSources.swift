import Foundation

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

    static let officialRoot = "https://raw.githubusercontent.com/Predidit/KazumiRules/main/"

    var root: String {
        switch self {
        case .raw: return RuleEndpoint.officialRoot
        case .ghProxy: return "https://gh-proxy.org/" + RuleEndpoint.officialRoot
        case .ghFast: return "https://ghfast.top/" + RuleEndpoint.officialRoot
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
