import Foundation
import KazumiCore

struct EmbyCredentials: Sendable {
    static let shared: Self = {
        let process = ProcessInfo.processInfo
        let bundle = Bundle.main.bundleIdentifier
        let isolated = bundle == nil || Bundle.main.bundleURL.pathExtension != "app"
            || process.arguments.contains("-UITesting") || process.environment["XCTestConfigurationFilePath"] != nil
            || process.environment["XCTestBundlePath"] != nil || NSClassFromString("XCTestCase") != nil
        let prefix = (bundle ?? "Kazumi") + ".credentials.Emby"
        let service = isolated ? prefix + ".tests." + UUID().uuidString : prefix
        return Self(current: CredentialVault(service: service),
                    legacy: isolated ? nil : CredentialVault(service: "Kazumi.Emby"),
                    migrationKey: isolated ? nil : prefix + ".legacyHandled")
    }()

    let current: CredentialVault
    let legacy: CredentialVault?
    let migrationKey: String?

    @MainActor func restore() async throws -> EmbyAccount? {
        if let saved = try await current.read(EmbyAccount.self, for: .emby) { return saved }
        try Task.checkCancellation()
        guard let legacy, let migrationKey, !UserDefaults.kazumi.bool(forKey: migrationKey),
              let old = try await legacy.read(EmbyAccount.self, for: .emby) else { return nil }
        guard !UserDefaults.kazumi.bool(forKey: migrationKey) else { return nil }
        let saved = try await current.installIfMissing(old)
        if saved == old {
            try await legacy.removeMatching(old)
            UserDefaults.kazumi.set(true, forKey: migrationKey)
        }
        return saved
    }

    @MainActor func clear(_ account: EmbyAccount) async throws {
        // An unrelated legacy login belongs to its original client. Leave it
        // intact but never import it on the next launch after explicit logout.
        if let migrationKey { UserDefaults.kazumi.set(true, forKey: migrationKey) }
        try await legacy?.removeMatching(account)
        try await current.removeMatching(account)
    }
}

extension CredentialVault {
    func installIfMissing(_ account: EmbyAccount) throws -> EmbyAccount {
        try Task.checkCancellation()
        if let existing = try read(EmbyAccount.self, for: .emby) { return existing }
        try save(account, for: .emby)
        guard try read(EmbyAccount.self, for: .emby) == account else { throw MediaError.unexpectedData }
        return account
    }

    func removeMatching(_ account: EmbyAccount) throws {
        if try read(EmbyAccount.self, for: .emby) == account { try remove(.emby) }
    }
}
