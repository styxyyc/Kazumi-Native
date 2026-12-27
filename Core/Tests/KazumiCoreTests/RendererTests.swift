import Foundation
import Testing
@testable import KazumiCore

private let transport = "urn:schemas-upnp-org:service:AVTransport:1"
private let testHost = SyntheticEndpoint.host(prefix: [192, 168])
private let otherHost = SyntheticEndpoint.host(prefix: [10])
private let location = "http://\(testHost):1400/description/device.xml"
private let service = """
    <device>
        <deviceType>urn:schemas-upnp-org:device:MediaRenderer:2</deviceType>
        <friendlyName>客厅 &amp; 电视</friendlyName>
        <serviceList><service>
            <serviceType>\(transport)</serviceType>
            <controlURL>../remote/av</controlURL>
        </service></serviceList>
    </device>
    """

private func renderer(_ inner: String = service, base: String = "") throws -> NetworkRenderer {
    let data = Data("<root xmlns=\"urn:schemas-upnp-org:device-1-0\">\(base)\(inner)</root>".utf8)
    return try NetworkRenderer(description: data, address: RendererAddress(location))
}

@Test func onlyManualPrivateRendererAddresses() throws {
    for text in [
        "\(testHost):8080/d.xml", "http://\(otherHost):12345/", "https://\(SyntheticEndpoint.host(prefix: [172, 16]))/x",
        "http://\(SyntheticEndpoint.host(prefix: [172, 31]))", "http://[fdac::a]:8124/root.xml",
    ] {
        #expect(try RendererAddress(text).url.scheme != nil)
    }
    for text in [
        "example.org/device", "localhost", "127.0.0.1:12", "169.254.55.4", "https://\(otherHost).example.invalid/",
        "172.15.12.5", "172.32.0.1", "https://\(testHost):0/", "http://[::1]/", "ftp://\(otherHost)",
        "http://224.123.1.2/", SyntheticEndpoint.withUserInfo(host: testHost, scheme: "http"), "http://\(testHost)/?token=test",
        "http://\(testHost)/%0A", "http://\(testHost)/#control", "http://\(testHost):70000/",
    ] {
        #expect(throws: MediaError.self) { try RendererAddress(text) }
    }
}

@Test func rendererServiceIsBoundToTheSelectedDevice() throws {
    let receiver = try renderer()
    #expect(receiver.name == "客厅 & 电视")
    #expect(receiver.service == transport)
    #expect(receiver.endpoint.absoluteString == "http://\(testHost):1400/remote/av")
    let nested = try renderer("<device><deviceList>\(service)</deviceList></device>")
    #expect(nested == receiver)
    for text in [
        "//\(otherHost):1400/path", "//\(testHost):8800/path", "https://\(testHost):1400/p",
        "http://example.org/control", "file:///device", "http://\(UUID().uuidString)@\(testHost):1400/path",
    ] {
        #expect(throws: MediaError.self) {
            try renderer(service.replacingOccurrences(of: "../remote/av", with: text))
        }
        #expect(throws: MediaError.self) { try renderer(base: "<URLBase>\(text)</URLBase>") }
    }
    #expect(throws: MediaError.self) {
        try renderer(service.replacingOccurrences(of: "MediaRenderer", with: "MediaServer"))
    }
    #expect(throws: MediaError.self) {
        try renderer(service.replacingOccurrences(of: "AVTransport:1", with: "AVTransport:9"))
    }
    #expect(throws: MediaError.self) { try RendererXML.parse(Data("<!DOCTYPE x><x/>".utf8)) }
    #expect(throws: MediaError.self) {
        try RendererXML.parse(
            Data((String(repeating: "<x>", count: 40) + String(repeating: "</x>", count: 40)).utf8))
    }
    #expect(throws: MediaError.tooLarge) { try RendererXML.parse(Data(count: RendererXML.limit + 1)) }
}

@Test func rendererControlRequestsContainOnlyOptedInData() throws {
    let receiver = try renderer()
    let video = try WebAddress.checked("https://cdn.example.org/clip.mp4?format=720p&lang=zh")
    let request = try RendererCommand.setMedia(video).request(for: receiver)
    #expect(request.url == receiver.endpoint)
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "SOAPACTION") == "\"\(transport)#SetAVTransportURI\"")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
    let payload = try #require(request.httpBody)
    #expect(String(decoding: payload, as: UTF8.self).contains("format=720p&amp;lang=zh"))
    let root = try RendererXML.parse(payload)
    let command = root["Body"]?["SetAVTransportURI"]
    #expect(command?["CurrentURI"]?.text == video.absoluteString)
    #expect(command?["InstanceID"]?.text == "0")
    #expect(command?["CurrentURIMetaData"]?.text == "")
    #expect(throws: MediaError.self) {
        try RendererCommand.setMedia(URL(filePath: "/clip.mp4")).request(for: receiver)
    }
    #expect(throws: MediaError.self) { try RendererCommand.seek(.nan).request(for: receiver) }
    let jump = try RendererCommand.seek(3723.95).request(for: receiver)
    #expect(String(decoding: jump.httpBody ?? Data(), as: UTF8.self).contains("<Target>01:02:03</Target>"))
    #expect(RendererCommand.seconds("01:02:03.50") == 3723.5)
    #expect(RendererCommand.seconds("2:60:01") == nil)
    #expect(RendererCommand.seconds("NOT_IMPLEMENTED") == nil)
}

@Test func rendererResponsesAndChangedQueue() throws {
    let receiver = try renderer()
    func soap(_ body: String) -> Data {
        Data(
            "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\"><s:Body>\(body)</s:Body></s:Envelope>"
                .utf8)
    }
    let response = soap(
        """
        <u:GetPositionInfoResponse xmlns:u="\(transport)">
            <TrackDuration>0:26:03</TrackDuration>
            <TrackURI>https://cdn.example.org/clip.mp4?format=720p&amp;lang=zh</TrackURI>
            <RelTime>00:03:42.900</RelTime>
        </u:GetPositionInfoResponse>
        """)
    guard case .position(let result) = try RendererCommand.position.decode(response, device: receiver) else {
        Issue.record("未解析出时间轴")
        return
    }
    #expect(result.position == 222.9 && result.duration == 1563)
    #expect(try result.matches(WebAddress.checked("https://cdn.example.org/clip.mp4?format=720p&lang=zh")))
    #expect(try !result.matches(WebAddress.checked("https://cdn.example.org/other.mp4")))
    let absent = RendererPosition(position: .infinity, duration: -1, uri: "NOT_IMPLEMENTED")
    #expect(absent.position == nil && absent.duration == nil && absent.uri == nil)
    #expect(try !absent.matches(WebAddress.checked("https://cdn.example.org/other.mp4")))
    #expect(throws: MediaError.self) { try RendererCommand.play.decode(response, device: receiver) }
    let state = soap(
        "<u:GetTransportInfoResponse xmlns:u=\"\(transport)\"><CurrentTransportState>PAUSED_PLAYBACK</CurrentTransportState></u:GetTransportInfoResponse>"
    )
    #expect(try RendererCommand.state.decode(state, device: receiver) == .state(.paused))
    let error = soap("<s:Fault><detail><UPnPError><errorCode>710</errorCode></UPnPError></detail></s:Fault>")
    #expect(throws: MediaError.message("接收端不支持这个跳转位置。")) {
        try RendererCommand.seek(20).decode(error, device: receiver)
    }
}
