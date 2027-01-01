import Foundation
import KazumiCore
import Observation
import Security

actor CredentialVault {
    enum Key: String, Sendable { case bangumi, tmdb, webDAV, dandanPlay, emby }
    private let service: String

    init(service: String) { self.service = service }

    private func query(_ key: Key) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
            kSecAttrSynchronizable as String: false,
        ]
    }

    private func verify(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw MediaError.message("无法访问本机钥匙串（\(status)），请解锁后重试。")
        }
    }

    func read<T: Decodable & Sendable>(_ type: T.Type, for key: Key) throws -> T? {
        var request = query(key)
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try verify(status)
        guard let data = result as? Data else { throw MediaError.unexpectedData }
        return try JSONDecoder().decode(type, from: data)
    }

    func save<T: Encodable & Sendable>(_ value: T, for key: Key) throws {
        let record = query(key)
        let fields: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: try JSONEncoder().encode(value),
        ]
        let status = SecItemUpdate(record as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            try verify(SecItemAdd(record.merging(fields) { _, new in new } as CFDictionary, nil))
        } else {
            try verify(status)
        }
    }

    func remove(_ key: Key) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        if status != errSecItemNotFound { try verify(status) }
    }
}

private struct SignedInAccount: Codable, Sendable {
    let profile: BangumiProfile
    let token: String
}

@MainActor @Observable
final class Integrations {
    private let vault: CredentialVault
    private let mappingKey: String
    private(set) var profile: BangumiProfile?
    @ObservationIgnored private(set) var account: BangumiAccount?
    @ObservationIgnored var accountChanged: (((any BangumiTracking)?, BangumiProfile?) -> Void)?
    @ObservationIgnored private var identityRevision = 0
    private(set) var artwork: TMDBArtwork?
    private(set) var comments: DandanPlay?
    private var dav: (id: UUID, folder: URL, store: WebDAVStore)?
    var davFolder: URL? { dav?.folder }
    var webDAV: WebDAVStore? { dav?.store }
    var davConnectionID: UUID? { dav?.id }
    private let unreadableLinks: Bool
    private(set) var links: [Int: TMDBSeason]
    private(set) var restoring = false
    private(set) var issue: String?
    private var restored = false

    init(vault: CredentialVault? = nil, mappingKey: String? = nil) {
        var service = (Bundle.main.bundleIdentifier ?? "app.kazuminative.viewer") + ".credentials"
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if ProcessInfo.processInfo.arguments.contains("-UITesting") || LocalFiles.hostsUnitTests {
            service += ".tests." + LocalFiles.root.lastPathComponent
        }
        #endif
        self.vault = vault ?? CredentialVault(service: service)
        self.mappingKey = mappingKey ?? service + ".series"
        let stored = UserDefaults.standard.object(forKey: self.mappingKey)
        let saved = (stored as? Data).flatMap { try? JSONDecoder().decode([Int: TMDBSeason].self, from: $0) }
        unreadableLinks = stored != nil && saved == nil
        links = saved ?? [:]
    }

    func restore() async {
        guard !restored, !restoring else { return }
        restoring = true
        defer { restoring = false }
        issue = nil
        do {
            let revision = identityRevision
            if let saved = try await vault.read(SignedInAccount.self, for: .bangumi),
                revision == identityRevision, account == nil
            {
                account = BangumiAccount(token: saved.token)
                profile = saved.profile
                accountChanged?(account, profile)
            }
        } catch { issue = readableError(error) }
        do {
            if let token = try await vault.read(String.self, for: .tmdb) {
                artwork = TMDBArtwork(token: token)
            }
        } catch { issue = readableError(error) }
        do {
            if let access = try await vault.read(DanmakuAccess.self, for: .dandanPlay) {
                comments = DandanPlay(access: access)
            }
        } catch { issue = readableError(error) }
        do {
            // Retrying another service must not invalidate a live WebDAV preview.
            if dav == nil, let login = try await vault.read(WebDAVLogin.self, for: .webDAV), dav == nil {
                attachDAV(WebDAVStore(login: login), folder: login.folder)
            }
        } catch { issue = readableError(error) }
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if CommentFixture.active { comments = try? CommentFixture.service() }
        #endif
        restored = issue == nil
    }

    func connectBangumi(_ input: String) async throws {
        let token = input.trimmed
        let client = BangumiAccount(token: token)
        let user = try await client.profile()
        try Task.checkCancellation()
        try await vault.save(SignedInAccount(profile: user, token: token), for: .bangumi)
        identityRevision &+= 1
        account = client
        profile = user
        accountChanged?(client, user)
    }

    func connectArtwork(_ input: String) async throws {
        let token = input.trimmed
        let client = TMDBArtwork(token: token)
        try await client.verify()
        try Task.checkCancellation()
        try await vault.save(token, for: .tmdb)
        artwork = client
    }

    func removeBangumi() async throws {
        try await vault.remove(.bangumi)
        identityRevision &+= 1
        profile = nil
        account = nil
        accountChanged?(nil, nil)
    }

    func removeArtwork() async throws {
        try await vault.remove(.tmdb)
        artwork = nil
    }

    func connectComments(appID: String, secret: String) async throws {
        let access = try DanmakuAccess(appID: appID, secret: secret)
        let client = DandanPlay(access: access)
        try await client.verify()
        try Task.checkCancellation()
        try await vault.save(access, for: .dandanPlay)
        let previous = comments
        comments = client
        await previous?.clear()
    }

    func removeComments() async throws {
        try await vault.remove(.dandanPlay)
        let previous = comments
        comments = nil
        await previous?.clear()
    }

    func connectDAV(_ login: WebDAVLogin) async throws -> WebDAVSnapshot {
        let client = WebDAVStore(login: login)
        let result = try await client.read()
        try Task.checkCancellation()
        try await vault.save(login, for: .webDAV)
        attachDAV(client, folder: login.folder)
        return result
    }

    // Two accounts can use the same folder. A preview belongs to one connection.
    func attachDAV(_ store: WebDAVStore, folder: URL) {
        dav = (UUID(), folder, store)
    }

    func removeDAV() async throws {
        try await vault.remove(.webDAV)
        dav = nil
    }

    func setSeries(_ season: TMDBSeason?, for id: Int) throws {
        guard !unreadableLinks else {
            throw MediaError.message("无法读取已有的 TMDB 季度关联，已保留原数据，本次更改未保存。")
        }
        var next = links
        next[id] = season
        UserDefaults.standard.set(try JSONEncoder().encode(next), forKey: mappingKey)
        links = next
    }
}
