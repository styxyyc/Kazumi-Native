import Foundation
import Synchronization
import Testing
@testable import KazumiCore

@Suite struct MP4RangeReaderTests {
    private struct Part: Sendable {
        var span = "0-1"
        var length = 900_000
        var tag = #""first""#
        var status = 206
        var proxied = true
        var onReply: @Sendable () -> Void = {}
    }

    private final class Sample: Sendable {
        let requests = Mutex<[URLRequest]>([])
        let stopped = Mutex(false)
        let routing: CatalogRouting
        let token = PlaybackToken(showID: 7, episode: 2)

        init() throws {
            routing = CatalogRouting(.proxy(try CatalogProxy(kind: .http, host: "proxy.example.org", port: 8080)))
        }

        func open(_ replies: [Part], wrongPage: Bool = false) async throws -> MP4RangeReader {
            let raw = #"""
                {"name":"Movie","baseURL":"https://provider.example.org/","useWebview":true,
                "referer":"https://provider.example.org/detail?item=2","userAgent":"Movie-Test",
                "searchURL":"https://provider.example.org/search?q=@keyword","searchList":"//li",
                "searchName":"//a","searchResult":"//a","chapterRoads":"//ul","chapterResult":"//li/a"}
                """#
            let rule = try #require(SourceRule.importing(raw).first)
            let media = try WebAddress.checked("https://cdn.example.org/movie.mp4")
            let fixture = MP4Transport { [self] request, limit in
                let index = requests.withLock { log in
                    log.append(request)
                    return log.count - 1
                }
                let reply = try #require(replies.indices.contains(index) ? replies[index] : nil)
                let headers = ["Content-Range": "bytes \(reply.span)/\(reply.length)", "ETag": reply.tag]
                let http = try #require(HTTPURLResponse(
                    url: media, statusCode: reply.status, httpVersion: nil, headerFields: headers))
                reply.onReply()
                return .init(http: http, data: Data(repeating: UInt8(index), count: limit), proxied: reply.proxied)
            } stop: { [self] in
                stopped.withLock { $0 = true }
            }
            return try await MP4RangeReader.open(
                page: wrongPage ? media : rule.base, media: media, rule: rule,
                snapshot: routing.snapshot, token: token, routing: routing, transport: fixture)
        }
    }

    @Test func probesThenSeeksWithoutLoadingInterveningBytes() async throws {
        let sample = try Sample()
        let reader = try await sample.open([Part(), Part(span: "2-262145"), Part(span: "671744-671747")])
        #expect(reader.token == sample.token && reader.length == 900_000)
        #expect(try await reader.read(0..<2) == Data([0, 0]))
        let first = try await reader.read(2..<reader.length)
        #expect(first.count == 256 << 10 && first.first == 1)
        #expect(try await reader.read(671_744..<671_748) == Data([2, 2, 2, 2]))
        reader.stop()
        await #expect(throws: CancellationError.self) { try await reader.read(0..<2) }
        let sent = sample.requests.withLock { $0 }
        #expect(sent.map { $0.value(forHTTPHeaderField: "Range") } == [
            "bytes=0-1", "bytes=2-262145", "bytes=671744-671747",
        ])
        #expect(sent.map { $0.value(forHTTPHeaderField: "If-Range") } == [nil, Part().tag, Part().tag])
        for request in sent {
            #expect(request.value(forHTTPHeaderField: "Referer") == "https://provider.example.org/")
            #expect(request.value(forHTTPHeaderField: "User-Agent") == "Movie-Test")
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(request.value(forHTTPHeaderField: "Origin") == nil)
        }
    }

    @Test func refusesUnselectedOrUnverifiableSources() async throws {
        let denied = try Sample()
        await #expect(throws: PlaybackFailure.self) { try await denied.open([], wrongPage: true) }
        denied.routing.select(.system)
        await #expect(throws: PlaybackFailure.self) { try await denied.open([]) }
        #expect(denied.requests.withLock { $0.isEmpty })
        for bad in [Part(status: 200), Part(tag: #"W/"version""#), Part(proxied: false)] {
            let sample = try Sample()
            await #expect(throws: PlaybackFailure.self) { try await sample.open([bad]) }
            #expect(sample.stopped.withLock { $0 })
        }
    }

    @Test func inconsistentSeekOrLostProxyClosesTheItem() async throws {
        for bad in [
            Part(span: "4-5", status: 200), Part(span: "5-6"), Part(span: "4-5", length: 900_001),
            Part(span: "4-5", tag: #""other""#), Part(span: "4-5", proxied: false),
        ] {
            let sample = try Sample()
            let reader = try await sample.open([Part(), bad])
            do {
                _ = try await reader.read(4..<6)
                Issue.record("未核对的字节不应交给播放器")
            } catch let failure as PlaybackFailure {
                #expect(failure.stage == .segment)
                if !bad.proxied { #expect(failure.reason.kind == .policy && failure.reason.proxy) }
            }
            #expect(!reader.isActive && sample.stopped.withLock { $0 })
            await #expect(throws: CancellationError.self) { try await reader.read(4..<6) }
            #expect(sample.requests.withLock { $0.count } == 2)
        }
    }

    @Test func cancelledSeekCanResumeButHandoverDiscardsTheOldResponse() async throws {
        let sample = try Sample()
        let reader = try await sample.open([
            Part(), Part(span: "2-3", onReply: { withUnsafeCurrentTask { $0?.cancel() } }),
            Part(span: "6-7"), Part(span: "8-9", onReply: { sample.routing.resetHealth() }),
        ])
        let cancelled = Task { try await reader.read(2..<4) }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(reader.isActive)
        #expect(try await reader.read(6..<8) == Data([2, 2]))
        await #expect(throws: CancellationError.self) { try await reader.read(8..<10) }
        #expect(!reader.isActive)
    }
}
