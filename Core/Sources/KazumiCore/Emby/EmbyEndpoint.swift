import Darwin
import Foundation

/// Only the user-entered server can grant private-network access.
enum EmbyEndpoint {
    static func accepts(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
            url.fragment == nil, (1...65535).contains(url.port ?? 443),
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
            let host = parts.percentEncodedHost?.lowercased(), !host.isEmpty, !host.contains("%"),
            url.absoluteString.dropFirst("https://".count).prefix(while: { !"/?#".contains($0) }).lowercased()
                == host + (url.port.map { ":\($0)" } ?? "")
        else { return false }
        if host.hasPrefix("[") && host.hasSuffix("]") {
            var ip = in6_addr()
            return inet_pton(AF_INET6, String(host.dropFirst().dropLast()), &ip) == 1
                && withUnsafeBytes(of: ip) { $0[0] & 0xfe == 0xfc }
        }
        var ip = in_addr()
        if inet_aton(host, &ip) != 0 {
            guard inet_pton(AF_INET, host, &ip) == 1 else { return false }
            let value = UInt32(bigEndian: ip.s_addr)
            return value >> 24 == 10 || value >> 20 == 0xac1 || value >> 16 == 0xc0a8 || WebAddress.allowed(url)
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 1, host.utf8.count <= 253, labels.allSatisfy({ label in
            (1...63).contains(label.count) && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }) else { return false }
        return labels.last == "local" || WebAddress.allowed(url)
    }

    static func matches(_ root: URL, _ url: URL) -> Bool {
        accepts(root) && accepts(url) && root.host()?.lowercased() == url.host()?.lowercased()
            && (root.port ?? 443) == (url.port ?? 443)
    }
}
