import Foundation
import Testing
@testable import KazumiCore

@Suite struct PlaybackNetworkTests {
    @Test func systemManagedMediaHasNoSilentFallback() throws {
        let local = URL(fileURLWithPath: "/test.movpkg")
        let video = try WebAddress.checked("https://provider.example.org/film.m3u8")
        let proxy = try CatalogProxy(kind: .http, host: "127.0.0.1", port: 12345)
        for route: CatalogRoute in [.proxy(proxy), .invalid] {
            #expect(PlaybackNetwork.allowsSystemPlayer(local, route: route))
            #expect(!PlaybackNetwork.allowsSystemPlayer(video, route: route))
            #expect(throws: MediaError.self) { try PlaybackNetwork.checkDownload(route) }
        }
        try PlaybackNetwork.checkDownload(.system)
        #expect(PlaybackNetwork.allowsSystemPlayer(video, route: .system))
    }

    @Test func downloadRecognizesExplicitPlaylistsBeforeSavingAFile() throws {
        let base = try WebAddress.checked("https://provider.example.org")
        let playlist = try WebAddress.checked("movie.M3U?episode=1", relativeTo: base)
        #expect(PlaybackNetwork.isPlaylistDownload(playlist))
        #expect(PlaybackNetwork.isPlaylistDownload(base.appending(path: "movie.m3u8")))
        let file = base.appending(path: "movie.mp4")
        #expect(PlaybackNetwork.isPlaylistDownload(file, mimeType: "application/vnd.apple.mpegURL"))
        #expect(PlaybackNetwork.isPlaylistDownload(base, mimeType: "audio/mpegurl"))
        #expect(!PlaybackNetwork.isPlaylistDownload(file, mimeType: "video/mp4"))
        #expect(!PlaybackNetwork.isPlaylistDownload(base))
    }

    @Test func lowDataAndPowerOverrideUnmeteredWiFi() {
        let wifi = NetworkPathFingerprint(status: .satisfied, interfaces: [.wifi])
        let mixed = NetworkPathFingerprint(status: .satisfied, interfaces: [.wifi, .cellular])
        let constrained = NetworkPathFingerprint(status: .satisfied, interfaces: [.ethernet], constrained: true)
        #expect(PlaybackNetwork.forwardBuffer(wifi, lowPower: false) == 16)
        #expect(PlaybackNetwork.forwardBuffer(mixed, lowPower: false) == 6)
        #expect(PlaybackNetwork.forwardBuffer(constrained, lowPower: false) == 4)
        #expect(PlaybackNetwork.forwardBuffer(wifi, lowPower: true) == 4)
        #expect(PlaybackNetwork.forwardBuffer(wifi, lowPower: false, thermal: .serious) == 4)
        #expect(PlaybackNetwork.forwardBuffer(mixed, lowPower: false, thermal: .critical) == 4)
        #expect(PlaybackNetwork.forwardBuffer(wifi, lowPower: false, thermal: .fair) == 16)
        #expect(PlaybackNetwork.forwardBuffer(nil, lowPower: false) == 0)
    }
}
