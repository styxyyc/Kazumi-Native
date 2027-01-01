import CryptoKit
import Foundation

extension NetworkSnapshot {
    public var ruleMode: RuleSourceMode { source(default: RuleSourceMode.automatic) }
}

extension CatalogRouting {
    public func setRuleMode(_ value: RuleSourceMode) {
        selectSource(value, default: RuleSourceMode.automatic)
    }
}

/// Known file digests add a content check for that publication. Newly published
/// indexes remain eligible, with index revalidation on the same source.
struct RulePublication: Sendable {
    let index: String
    let files: [String]

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // Predidit/KazumiRules c825b5b49d1628c4d56687f619da5ce740a17cae
    // SHA-256 of Git blobs in index order, without rule bodies or runtime data.
    static let reviewed = RulePublication(
        index: "1cf12262605fb903c83f5bd7a6ee6899a597feff6bfef3a906a7f03f15ecd969",
        files: [
            "43228a94fcae885185b7f29977a764d520bf6650d283f4abec428f8bc03344c3",
            "1a2083df42f9d0e72615410f7398ba04f9484f3b773c7f860b54702f9d4d60f8",
            "67d7a6e784d52f0aad11288d0c23d1fa9215720556fea477e3c428a29538caf1",
            "e89dfff73e057302a2d7b510c7335f0eacab9f0d4e31a1ad51fe27035ba87ace",
            "f154f8bf0e1b3fd019980e0a198d3baba3658f5a7992eb0039072d0703d17049",
            "dee6704d301247ef9609cad06089593ac19b4c37f69c65513f2422484e9e7e55",
            "453f35812fdd281c89c15fb980696b12566900716faf69349ff6d59aa6e6074b",
            "f8949d34f9b47a8d84db58513a740b82fc591e2e90530cd4c0a906429aa0aef3",
            "5906cd0fc5ca21cc8ab0e3e1a21955c74ec50cd41b2ee27c6f7653ae1a855274",
            "2b746f3f86adf76dbc2778869d72a2f6dc2b4b3b8c3ca51a1bd4ecec41b25944",
            "ad6e0086a7b17c10990a1fa05f42e756e0f17c8612c5fbd34b6b6346320768bf",
            "18117a625569169781ed9d0aa0c732f94a19248ed191ab840a5ab7b49f9bd7af",
            "f7f048c44a3bdb2d9f34a1ba10501abc76a83236a35d74da73f2688b59f9a771",
            "af4b0b985408433a3dd7b9659f67ad0bfcb2aed831bcde11911082af5b891dde",
        ])
}

/// Captured in each indexed item. An install from another window never changes
/// the origin or publication of an in-flight preview, batch or retry.
struct RuleReceipt: Sendable, Hashable {
    let source: RuleEndpoint
    let indexDigest: String
    let fileDigest: String?
}
