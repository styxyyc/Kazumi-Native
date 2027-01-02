import Foundation

public enum EmbyFailure: Error, Sendable {
    case address, authentication, denied, incompatible, network
}

public struct EmbyAccount: Codable, Sendable, Equatable {
    let root: URL
    let device: UUID
    let user: String
    let secret: String
    func authorize(_ request: inout URLRequest) throws {
        guard let url = request.url, EmbyEndpoint.matches(root, url) else { throw EmbyFailure.address }
        if !secret.isEmpty { request.setValue(secret, forHTTPHeaderField: "X-Emby-Token") }
    }

    public var server: String { root.host() ?? "Emby" }
}

public struct EmbyItem: Decodable, Sendable, Identifiable {
    public let Id: String
    public let Name: String
    public let `Type`: String?
    public let IsFolder: Bool?
    public let SeriesName: String?
    public let IndexNumber: Int?
    public let MediaSources: [EmbySource]?
    public let UserData: Progress?
    let Chapters: [EmbyChapter]?
    public struct Progress: Decodable, Sendable { let PlaybackPositionTicks: Int64? }
    public var id: String { Id }
    public var seconds: Double { Double(max(0, UserData?.PlaybackPositionTicks ?? 0)) / 10_000_000 }
    public var folder: Bool { IsFolder == true || ["Series","Season","CollectionFolder","Folder","BoxSet"].contains(Type ?? "") }
}

public struct EmbySource: Decodable, Sendable, Identifiable {
    public let Id: String
    public let Name: String?
    public let Container: String?
    public let DefaultAudioStreamIndex: Int?
    public let MediaStreams: [EmbyTrack]?
    let SupportsDirectPlay: Bool?
    let SupportsDirectStream: Bool?
    let TranscodingUrl: String?
    let TranscodingSubProtocol: String?
    public var id: String { Id }
}

public struct EmbyTrack: Decodable, Sendable, Identifiable {
    public let Index: Int
    public let `Type`: String
    public let DisplayTitle: String?
    let IsExternal: Bool?
    let Channels: Int?
    let IsDefault: Bool?
    public let Language: String?
    public let Codec: String?
    public var id: Int { Index }
    public var label: String { DisplayTitle ?? [Language, Codec, "#\(Index)"].compactMap { $0 }.joined(separator: " ") }
}

public struct EmbyClient: Sendable {
    let capabilities: PlaybackCapabilities
    let routing: CatalogRouting
    let send: @Sendable (URLRequest, NetworkSnapshot) async throws -> HLSResponse

    public init(routing: CatalogRouting = .shared, capabilities: PlaybackCapabilities = .baseline) {
        self.capabilities = capabilities
        self.routing = routing
        send = { request, snapshot in
            let client = try HLSHTTPClient(route: snapshot.route)
            defer { client.stop() }
            return try await client.send(request, limit: 8 << 20)
        }
    }

    init(routing: CatalogRouting, capabilities: PlaybackCapabilities = .baseline,
         send: @escaping @Sendable (URLRequest, NetworkSnapshot) async throws -> HLSResponse) {
        self.capabilities = capabilities
        self.routing = routing
        self.send = send
    }

    static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 256 && value.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
        }
    }

    public func login(server: String, username: String, password: String) async throws -> EmbyAccount {
        struct Login: Decodable {
            struct UserInfo: Decodable { let Id: String }
            let User: UserInfo
            let AccessToken: String
        }
        guard var root = URL(string: server.trimmed, encodingInvalidCharacters: false),
            EmbyEndpoint.accepts(root), root.query == nil, root.fragment == nil,
            !root.path(percentEncoded: false).split(separator: "/").contains(".."), !username.trimmed.isEmpty
        else { throw EmbyFailure.address }
        if root.lastPathComponent.lowercased() != "emby" { root.appendPathComponent("emby") }
        let device = UUID()
        let provisional = EmbyAccount(root: root, device: device, user: "", secret: "")
        let data = try await request(provisional, "Users/AuthenticateByName",
            body: ["Username": username.trimmed, "Pw": password])
        let login = try JSONDecoder().decode(Login.self, from: data)
        guard Self.validID(login.User.Id), !login.AccessToken.isEmpty,
            login.AccessToken.utf8.allSatisfy({ (33...126).contains($0) }) else { throw EmbyFailure.authentication }
        return EmbyAccount(root: root, device: device, user: login.User.Id, secret: login.AccessToken)
    }

    @discardableResult
    func request(_ account: EmbyAccount, _ path: String, query: [String:String] = [:],
                 body: [String:Any]? = nil) async throws -> Data {
        let snapshot = routing.snapshot
        guard snapshot.route != .invalid, EmbyEndpoint.accepts(account.root) else { throw EmbyFailure.network }
        let url = try WebAddress.adding(query, to: account.root.appendingPathComponent(path))
        var request = URLRequest(url: url)
        request.setValue("Emby Client=\"Kazumi\", Device=\"Apple\", DeviceId=\"\(account.device)\", Version=\"1.0\"",
                         forHTTPHeaderField: "Authorization")
        try account.authorize(&request)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        try Task.checkCancellation()
        let result = try await send(request, snapshot)
        try Task.checkCancellation()
        guard routing.snapshot.transportEpoch == snapshot.transportEpoch,
            snapshot.route == .system || result.proxyObserved else { throw EmbyFailure.network }
        switch result.status {
        case 200, 204: return result.data
        case 401: throw EmbyFailure.authentication
        case 403: throw EmbyFailure.denied
        default: throw EmbyFailure.network
        }
    }

    public func logout(_ account: EmbyAccount) async throws {
        try await request(account, "Sessions/Logout", body: [:])
    }

    public struct Page: Sendable {
        public let items: [EmbyItem]
        public let nextOffset: Int?

        public func merging(into previous: [EmbyItem]) -> [EmbyItem] {
            var known = Set(previous.map(\.id))
            return previous + items.filter { known.insert($0.id).inserted }
        }
    }

    public func list(_ account: EmbyAccount, parent: String? = nil, resume: Bool = false,
                     offset: Int = 0, search: String? = nil) async throws -> Page {
        struct Rows: Decodable {
            let Items: [EmbyItem]
            let TotalRecordCount: Int?
        }
        let limit = 50
        let term = search?.trimmed
        guard term?.isEmpty != true, !(resume && term != nil) else { throw EmbyFailure.incompatible }
        let endpoint = resume ? "Items/Resume" : (parent == nil && term == nil ? "Views" : "Items")
        var query = ["StartIndex": String(offset), "Limit":String(limit), "Fields":"UserData"]
        query["ParentId"] = parent
        if resume { query["MediaTypes"] = "Video" }
        if let term {
            query["SearchTerm"] = term
            query["Recursive"] = "true"
            query["IncludeItemTypes"] = "Movie,Series"
        }
        let data = try await request(account, "Users/\(account.user)/" + endpoint, query: query)
        let rows = try JSONDecoder().decode(Rows.self, from: data)
        let end = offset + rows.Items.count
        let more = rows.TotalRecordCount.map { end < $0 } ?? (rows.Items.count == limit)
        let visible = rows.Items.filter { item in
            if term != nil { return item.Type == "Movie" || item.Type == "Series" }
            return !resume || item.seconds > 0
        }
        return Page(items: visible, nextOffset: more && !rows.Items.isEmpty ? end : nil)
    }

    public func detail(_ account: EmbyAccount, id: String) async throws -> EmbyItem {
        guard Self.validID(id) else { throw EmbyFailure.incompatible }
        let data = try await request(account, "Users/\(account.user)/Items/" + id, query: ["Fields":"Chapters,MediaSources,MediaStreams,UserData"])
        return try JSONDecoder().decode(EmbyItem.self, from: data)
    }
}
