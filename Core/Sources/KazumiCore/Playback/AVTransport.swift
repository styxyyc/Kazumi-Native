import Foundation

public struct RendererPosition: Sendable, Equatable {
    public let position: Double?
    public let duration: Double?
    public let uri: String?

    public init(position: Double?, duration: Double?, uri: String?) {
        self.position = position.flatMap { (0..<3_600_000).contains($0) ? $0 : nil }
        self.duration = duration.flatMap { (0..<3_600_000).contains($0) ? $0 : nil }
        let value = uri?.nonEmpty
        self.uri = value == "NOT_IMPLEMENTED" ? nil : value
    }

    public func matches(_ url: URL) -> Bool { uri == url.absoluteString }
}

public enum RendererState: String, Equatable, Sendable {
    case playing = "PLAYING"
    case paused = "PAUSED_PLAYBACK"
    case stopped = "STOPPED"
    case changing = "TRANSITIONING"
    case empty = "NO_MEDIA_PRESENT"
    case unknown = "UNKNOWN"
}

public enum RendererCommand: Sendable, Equatable {
    case setMedia(URL)
    case play
    case pause
    case stop
    case seek(Double)
    case state
    case position

    var name: String {
        switch self {
        case .setMedia: "SetAVTransportURI"
        case .play: "Play"
        case .pause: "Pause"
        case .stop: "Stop"
        case .seek: "Seek"
        case .state: "GetTransportInfo"
        case .position: "GetPositionInfo"
        }
    }

    private static let soap = "http://schemas.xmlsoap.org/soap/envelope/"

    static func seconds(_ value: String?) -> Double? {
        guard let value else { return nil }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, let hours = Int(parts[0]), (0...999).contains(hours),
            let minutes = Int(parts[1]), (0...59).contains(minutes),
            let seconds = Double(parts[2]), seconds.isFinite, (0..<60).contains(seconds)
        else { return nil }
        return Double(hours * 3600 + minutes * 60) + seconds
    }

    private func parameters() throws -> String {
        switch self {
        case .play: return "<Speed>1</Speed>"
        case .seek(let time):
            guard time.isFinite, (0..<3_600_000).contains(time) else { throw MediaError.unexpectedData }
            let seconds = Int(time)
            let formatted = String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            return "<Unit>REL_TIME</Unit><Target>\(formatted)</Target>"
        case .setMedia(let url):
            guard WebAddress.allowed(url), url.fragment == nil, url.absoluteString.utf8.count < 16_384 else {
                throw MediaError.message("请选择接收设备能直接播放的公开 HTTPS 视频地址。")
            }
            let escaped = url.absoluteString.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
            return "<CurrentURI>\(escaped)</CurrentURI><CurrentURIMetaData></CurrentURIMetaData>"
        default: return ""
        }
    }

    func request(for device: NetworkRenderer) throws -> URLRequest {
        let xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <s:Envelope xmlns:s="\(Self.soap)" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
              <s:Body><u:\(name) xmlns:u="\(device.service)"><InstanceID>0</InstanceID>\(try parameters())</u:\(name)></s:Body>
            </s:Envelope>
            """
        var request = URLRequest(
            url: device.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(device.service)#\(name)\"", forHTTPHeaderField: "SOAPACTION")
        request.httpBody = Data(xml.utf8)
        return request
    }

    func decode(_ data: Data, device: NetworkRenderer) throws -> RendererReply {
        let envelope = try RendererXML.parse(data)
        guard envelope.name == "Envelope", envelope.namespace == Self.soap,
            let body = envelope["Body"], body.namespace == Self.soap, body.children.count == 1,
            let response = body.children.first
        else { throw MediaError.unexpectedData }
        if response.name == "Fault" {
            switch response["detail"]?["UPnPError"]?["errorCode"]?.text {
            case "701": throw MediaError.message("接收端当前无法执行此操作，请稍后重试。")
            case "710", "711": throw MediaError.message("接收端不支持这个跳转位置。")
            case "714": throw MediaError.message("接收端不支持当前视频格式。")
            case "716": throw MediaError.message("接收端无法读取此视频，请核对来源。")
            default: throw MediaError.message("接收端拒绝了操作，可能不支持这项播放控制。")
            }
        }
        guard response.name == name + "Response", response.namespace == device.service else {
            throw MediaError.unexpectedData
        }
        switch self {
        case .state:
            guard let value = response["CurrentTransportState"]?.text else { throw MediaError.unexpectedData }
            return .state(RendererState(rawValue: value) ?? .unknown)
        case .position:
            let time = Self.seconds(response["RelTime"]?.text)
            let length = Self.seconds(response["TrackDuration"]?.text)
            return .position(
                RendererPosition(
                    position: time, duration: length,
                    uri: response["TrackURI"]?.text.nonEmpty))
        default: return .ok
        }
    }
}

public enum RendererReply: Sendable, Equatable {
    case ok
    case position(RendererPosition)
    case state(RendererState)
}

public protocol RendererTransport: Sendable {
    func identify(_ address: RendererAddress) async throws -> NetworkRenderer
    func send(_ command: RendererCommand, to device: NetworkRenderer) async throws -> RendererReply
}

public final class RendererClient: RendererTransport, Sendable {
    private final class LocalOnly: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private let connection: URLSession
    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.allowsCellularAccess = false
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        config.httpMaximumConnectionsPerHost = 1
        connection = URLSession(configuration: config, delegate: LocalOnly(), delegateQueue: nil)
    }
    deinit { connection.invalidateAndCancel() }

    public func identify(_ address: RendererAddress) async throws -> NetworkRenderer {
        var request = URLRequest(url: address.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("text/xml, application/xml", forHTTPHeaderField: "Accept")
        return try await NetworkRenderer(description: read(request), address: address)
    }

    public func send(_ command: RendererCommand, to device: NetworkRenderer) async throws -> RendererReply {
        let data = try await read(command.request(for: device), acceptFault: true)
        return try command.decode(data, device: device)
    }

    private func read(_ request: URLRequest, acceptFault: Bool = false) async throws -> Data {
        try Task.checkCancellation()
        let (stream, reply) = try await connection.bytes(for: request)
        do {
            guard let response = reply as? HTTPURLResponse, response.url == request.url else {
                throw MediaError.message("接收端地址发生了变化。")
            }
            guard response.statusCode == 200 || (acceptFault && response.statusCode == 500) else {
                throw MediaError.message("接收端未接受请求（HTTP \(response.statusCode)）。")
            }
            guard response.expectedContentLength <= RendererXML.limit else { throw MediaError.tooLarge }
            var data = Data()
            for try await byte in stream {
                guard data.count < RendererXML.limit else { throw MediaError.tooLarge }
                data.append(byte)
            }
            try Task.checkCancellation()
            if response.statusCode == 500 {
                let error = try RendererXML.parse(data)
                guard error["Body"]?["Fault"] != nil else { throw MediaError.status(500) }
            }
            return data
        } catch {
            stream.task.cancel()
            throw error
        }
    }
}
