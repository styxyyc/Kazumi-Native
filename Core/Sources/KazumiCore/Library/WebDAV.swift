import Foundation

/// A user-selected HTTPS directory with fixed paths for the library and official history.
public struct WebDAVLogin: Codable, Sendable {
    public static let filename = "Kazumi-Library-v1.json"
    public let folder: URL
    public let username: String
    private let password: String

    public init(directory: String, username: String, password: String) throws {
        guard let address = URL(string: directory.trimmed), address.scheme?.lowercased() == "https",
            address.host?.nonEmpty != nil, address.user == nil, address.password == nil,
            address.fragment == nil, address.query == nil, !address.path.hasSuffix(".json"),
            !address.pathComponents.contains(".."), !directory.contains("\\")
        else {
            throw MediaError.message("请填写已存在的 HTTPS 文件夹地址，移除账号、查询参数和文件名。")
        }
        guard let username = username.nonEmpty, !username.contains(":"), !password.isEmpty,
            username.utf8.count <= 512, password.utf8.count <= 4096,
            (username + password).rangeOfCharacter(from: .controlCharacters) == nil
        else {
            throw MediaError.message("请核对 WebDAV 用户名和应用专用密码。")
        }
        self.folder = address
        self.username = username
        self.password = password
    }

    var endpoint: URL { folder.appendingPathComponent(Self.filename, isDirectory: false) }

    func request() throws -> URLRequest {
        _ = try Self(directory: folder.absoluteString, username: username, password: password)
        var result = URLRequest(
            url: endpoint, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 30)
        let value = Data((username + ":" + password).utf8).base64EncodedString()
        result.setValue("Basic " + value, forHTTPHeaderField: "Authorization")
        result.setValue(HTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        result.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        result.setValue("application/json", forHTTPHeaderField: "Accept")
        return result
    }
}

/// Never follow a redirect with a server password or forward a PUT body.
private final class NoDAVRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public struct WebDAVSnapshot: Sendable {
    public let library: MediaLibrary
    public let exists: Bool
    fileprivate let tag: String?
    fileprivate let endpoint: URL
    public var canWrite: Bool { !exists || tag != nil }
}

public struct WebDAVStore: Sendable {
    struct Response: Sendable {
        let code: Int
        let data: Data
        let tag: String?
    }

    private let login: WebDAVLogin
    private let fetch: @Sendable (URLRequest) async throws -> Response
    private static let limit = 32 << 20

    public init(login: WebDAVLogin) {
        self.login = login
        fetch = { request in
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.timeoutIntervalForResource = 75
            let session = URLSession(configuration: config, delegate: NoDAVRedirect(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            let (stream, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.url == request.url else {
                throw MediaError.unexpectedData
            }
            let tag = http.value(forHTTPHeaderField: "ETag")
            var body = Data()
            if request.httpMethod == "GET", http.statusCode == 200 {
                guard http.expectedContentLength <= Self.limit else { throw MediaError.tooLarge }
                body.reserveCapacity(64 << 10)
                for try await byte in stream {
                    guard body.count < Self.limit else { throw MediaError.tooLarge }
                    body.append(byte)
                }
            }
            return Response(code: http.statusCode, data: body, tag: tag)
        }
    }

    init(login: WebDAVLogin, fetch: @escaping @Sendable (URLRequest) async throws -> Response) {
        self.login = login
        self.fetch = fetch
    }

    private static func strongTag(_ text: String?) -> String? {
        guard let text, text.utf8.count >= 2, text.utf8.count <= 1024, text.first == "\"", text.last == "\"",
            text.utf8.dropFirst().dropLast().allSatisfy({ $0 == 33 || (35...126).contains($0) })
        else { return nil }
        return text
    }

    private static func failure(_ code: Int) -> MediaError {
        switch code {
        case 300...399: return .message("服务器重定向了请求，请直接填写最终的 WebDAV 文件夹地址。")
        case 401, 403: return .message("WebDAV 验证失败，请检查地址、应用专用密码和读写权限。")
        case 409: return .message("找不到可写入的文件夹，请检查 WebDAV 目录。")
        case 412: return .message("另一台设备已更改远端内容，请返回并重新对照。")
        case 423: return .message("文件正被锁定，请稍后重试。")
        case 507: return .message("远端空间不足，请释放空间后重试。")
        default: return .status(code)
        }
    }

    public func read() async throws -> WebDAVSnapshot {
        let response = try await fetch(login.request())
        try Task.checkCancellation()
        switch response.code {
        case 404:
            return WebDAVSnapshot(library: MediaLibrary(), exists: false, tag: nil, endpoint: login.endpoint)
        case 200:
            let data = try MediaLibrary.importBackup(response.data)
            guard !data.entries.keys.contains(where: { $0 < 0 }) else {
                throw MediaError.message("远端文件含个人视频项目。请先通过“文件”导入，并为 WebDAV 选择另一个目录。")
            }
            return WebDAVSnapshot(
                library: data, exists: true, tag: Self.strongTag(response.tag), endpoint: login.endpoint)
        default: throw Self.failure(response.code)
        }
    }

    public func readOfficialHistory() async throws -> OfficialHistorySnapshot {
        var request = try login.request()
        request.url = login.folder.appending(path: "kazumiSync/history/snapshot.json", directoryHint: .notDirectory)
        try Task.checkCancellation()
        let response = try await fetch(request)
        try Task.checkCancellation()
        switch response.code {
        case 200: return try OfficialHistorySnapshot(data: response.data)
        case 404: throw MediaError.message("当前 WebDAV 目录中未找到官方 Kazumi 历史快照。")
        default: throw Self.failure(response.code)
        }
    }

    public func write(_ library: MediaLibrary, replacing previous: WebDAVSnapshot) async throws {
        guard previous.endpoint == login.endpoint, previous.canWrite else {
            throw MediaError.message("服务器未提供可核对的文件版本，只允许读取。")
        }
        var request = try login.request()
        let data = try library.export(catalogOnly: true)
        guard data.count <= Self.limit else { throw MediaError.tooLarge }
        request.httpMethod = "PUT"
        request.httpBody = data
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let tag = previous.tag {
            request.setValue(tag, forHTTPHeaderField: "If-Match")
        } else {
            request.setValue("*", forHTTPHeaderField: "If-None-Match")
        }
        try Task.checkCancellation()
        let response = try await fetch(request)
        guard [200, 201, 204].contains(response.code) else { throw Self.failure(response.code) }
    }
}
