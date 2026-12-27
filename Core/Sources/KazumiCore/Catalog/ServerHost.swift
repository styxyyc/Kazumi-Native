import Foundation
import Network

/// Only for explicit user-entered server addresses. Web URLs use WebAddress instead.
enum ServerHost {
    static func normalized(_ text: String) -> String? {
        let value = text.trimmed.lowercased()
        guard !value.isEmpty, value.utf8.count <= 253, !value.contains("%") else { return nil }
        let host = value.hasPrefix("[") && value.hasSuffix("]") ? String(value.dropFirst().dropLast()) : value
        if let address = IPv6Address(host) {
            guard !address.isMulticast, !address.isLinkLocal, address != .any else { return nil }
            return String(describing: address)
        }
        if let address = IPv4Address(value) {
            // Some system parsers turn a bare decimal number or shorthand into an IPv4 address.
            guard String(describing: address) == value, address.rawValue.first != 0,
                !address.isMulticast, !address.isLinkLocal, address != .broadcast
            else { return nil }
            return value
        }
        let labels = value.split(separator: ".", omittingEmptySubsequences: false)
        guard value.utf8.contains(where: { (97...122).contains($0) }),
            labels.allSatisfy({ label in
                (1...63).contains(label.utf8.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
                    && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
            })
        else { return nil }
        return value
    }
}
