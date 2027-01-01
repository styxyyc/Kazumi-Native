import Foundation
import Darwin

public enum WebAddress {
    public static func checked(_ input: String, relativeTo base: URL? = nil) throws -> URL {
        guard let url = URL(string: input.trimmed, relativeTo: base)?.absoluteURL, allowed(url),
            !input.trimmed.isEmpty
        else {
            throw MediaError.badAddress
        }
        return url
    }

    /// Rejects literal private hosts and credentials. This is a syntax check, not a DNS firewall.
    public static func allowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
            let host = url.host(percentEncoded: false)?.lowercased().trimmingCharacters(
                in: CharacterSet(charactersIn: ".")),
            host.contains("."), !host.contains(":"), !host.contains("%"), !host.contains("\\"),
            ![".local", ".localhost", ".internal", ".lan", ".home.arpa"].contains(where: host.hasSuffix)
        else { return false }
        var address = in_addr()
        if inet_aton(host, &address) != 0 {
            let ip = UInt32(bigEndian: address.s_addr)
            let first = ip >> 24, second = (ip >> 16) & 255
            if first == 10 || first == 127 || first == 0 || first >= 224 || (first == 169 && second == 254)
                || (first == 172 && (16...31).contains(second)) || (first == 192 && second == 168)
                || (first == 100 && (64...127).contains(second))
            {
                return false
            }
        }
        return true
    }

    public static func sameOrigin(_ first: URL, _ second: URL) -> Bool {
        allowed(first) && allowed(second)
            && first.host(percentEncoded: false)?.lowercased() == second.host(percentEncoded: false)?.lowercased()
            && (first.port ?? 443) == (second.port ?? 443)
    }

    public static func adding(_ query: [String: String], to url: URL) throws -> URL {
        try adding(query, to: url) { $0.queryEncoded }
    }

    static func adding(
        _ query: [String: String], to url: URL, escape: (String) throws -> String
    ) throws -> URL {
        guard !query.isEmpty else { return url }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            throw MediaError.badAddress
        }
        let old = (parts.percentEncodedQueryItems ?? []).filter {
            !query.keys.contains($0.name.removingPercentEncoding ?? $0.name)
        }
        let items = try query.sorted(by: { $0.key < $1.key }).map { key, value in
            URLQueryItem(name: try escape(key), value: try escape(value))
        }
        parts.percentEncodedQueryItems = old + items
        guard let result = parts.url else { throw MediaError.badAddress }
        return result
    }
}
