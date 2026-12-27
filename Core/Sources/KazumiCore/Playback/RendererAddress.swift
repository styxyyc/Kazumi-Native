import Foundation
import Network

/// Only an address explicitly entered by the viewer. No probing, subnet enumeration
/// or automatic discovery. Device description data cannot change the authority.
public struct RendererAddress: Sendable, Equatable {
    public let url: URL
    public var host: String { url.host(percentEncoded: false) ?? "" }

    public init(_ text: String) throws {
        let input = text.trimmed
        let address = input.contains("://") ? input : "http://" + input
        guard address.utf8.count <= 2048, !address.contains("\\"),
            let url = URL(string: address, encodingInvalidCharacters: false), Self.valid(url),
            let host = url.host(percentEncoded: false),
            Self.isLocalIP(host)
        else {
            throw MediaError.message("请填写局域网接收端的设备描述网址，主机需为局域网 IP 地址。")
        }
        self.url = url
    }

    private static func isLocalIP(_ host: String) -> Bool {
        guard let normalized = ServerHost.normalized(host) else { return false }
        if let address = IPv4Address(normalized) {
            let bytes = Array(address.rawValue)
            guard bytes.count == 4 else { return false }
            return bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1]))
                || (bytes[0] == 192 && bytes[1] == 168)
        }
        if let first = IPv6Address(normalized)?.rawValue.first { return (first & 0xFE) == 0xFC }
        return false
    }

    private static func valid(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            url.host() != nil, url.user == nil, url.password == nil, url.fragment == nil,
            url.query == nil, (1...65535).contains(url.port ?? 80),
            !url.absoluteString.contains("\\"), url.absoluteString.utf8.count <= 2048,
            let path = url.path(percentEncoded: true).removingPercentEncoding,
            !path.contains("\\"), !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return false }
        return true
    }

    private func port(_ value: URL) -> Int { value.port ?? (value.scheme?.lowercased() == "https" ? 443 : 80) }

    func resolve(_ reference: String, base: URL? = nil) throws -> URL {
        guard let text = reference.nonEmpty, !text.contains("\\"),
            let endpoint = URL(string: text, relativeTo: base ?? url)?.absoluteURL,
            Self.valid(endpoint), endpoint.scheme?.lowercased() == url.scheme?.lowercased(),
            endpoint.host(percentEncoded: false)?.lowercased() == host.lowercased(), port(url) == port(endpoint)
        else { throw MediaError.message("设备返回了不同来源或无效的控制地址，已停止连接。") }
        return endpoint
    }

    #if DEBUG && (targetEnvironment(simulator) || os(macOS))
    public static var testDevice: RendererAddress {
        RendererAddress(fixture: URL(string: "http://127.0.0.1:18374/renderer/device.xml")!)
    }
    private init(fixture: URL) { self.url = fixture }
    #endif
}

public struct NetworkRenderer: Equatable, Sendable {
    public let name: String
    public let address: RendererAddress
    public let service: String
    public let endpoint: URL
    public init(description: Data, address: RendererAddress) throws {
        let document = try RendererXML.parse(description)
        guard document.name == "root" else { throw MediaError.unexpectedData }
        let base: URL
        if let root = document["URLBase"]?.text.nonEmpty {
            base = try address.resolve(root)
        } else {
            base = address.url
        }
        for device in document.devices() {
            guard let type = device["deviceType"]?.text,
                Self.serviceType(type, kind: "device:MediaRenderer")
            else { continue }
            let description = device["friendlyName"]?.text ?? ""
            let available = device["serviceList"]?.children ?? []
            for capability in available where capability.name == "service" {
                guard let name = capability["serviceType"]?.text,
                    Self.serviceType(name, kind: "service:AVTransport"),
                    let path = capability["controlURL"]?.text.nonEmpty
                else { continue }
                let clean = description.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
                self.name = String(String(clean).prefix(96)).nonEmpty ?? address.host
                self.address = address
                self.service = name
                self.endpoint = try address.resolve(path, base: base)
                return
            }
        }
        throw MediaError.message("这台设备没有提供可用的 DLNA 播放控制服务。请检查设备描述网址。")
    }
    private static func serviceType(_ value: String, kind: String) -> Bool {
        (1...3).contains { value == "urn:schemas-upnp-org:" + kind + ":\($0)" }
    }
}

/// Parse only the bounded response from the chosen renderer. Never resolve a DTD,
/// external file, external entity, stylesheet or URL referenced by the document.
final class RendererXML: NSObject, XMLParserDelegate {
    final class Node {
        let name: String
        let namespace: String?
        var children: [Node] = []
        var value = ""
        init(_ name: String, _ namespace: String?) { self.name = name; self.namespace = namespace }
        subscript(_ name: String) -> Node? { children.first { $0.name == name } }
        var text: String { value.trimmed }
        func devices() -> [Node] {
            var found = [Node]()
            for node in children {
                if node.name == "device" { found.append(node) }
                if node.name == "device" || node.name == "deviceList" { found.append(contentsOf: node.devices()) }
            }
            return found
        }
    }

    static let limit = 512 * 1024
    private var stack = [Node("document", nil)]
    private var nodes = 0

    static func parse(_ data: Data) throws -> Node {
        guard data.count <= limit else { throw MediaError.tooLarge }
        guard let xml = String(data: data, encoding: .utf8),
            !xml.contains("\0"), !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY")
        else {
            throw MediaError.message("接收端返回的 XML 不受支持。")
        }
        let delegate = RendererXML()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), delegate.stack.count == 1, delegate.stack.first?.children.count == 1,
            let root = delegate.stack.first?.children.first
        else { throw MediaError.unexpectedData }
        return root
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String]
    ) {
        nodes += 1
        guard nodes <= 4096, stack.count < 32, name.count < 160 else { parser.abortParsing(); return }
        let node = Node(name, namespaceURI)
        stack.last?.children.append(node)
        stack.append(node)
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard stack.count > 1, stack.last?.name == name else { parser.abortParsing(); return }
        stack.removeLast()
    }
    func parser(_ parser: XMLParser, foundCharacters value: String) { stack.last?.value.append(value) }
    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        if let text = String(data: data, encoding: .utf8) { stack.last?.value.append(text) }
    }
}
