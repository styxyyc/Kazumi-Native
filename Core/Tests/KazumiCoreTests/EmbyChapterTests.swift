import Foundation
import Testing
@testable import KazumiCore

@Test func embyChapterPreviewRespectsOriginAndMetering() async throws {
    let json = """
    {"Id":"v","Name":"demo","Chapters":[{"StartPositionTicks":0},
        {"StartPositionTicks":100000000,"ImageTag":"fixture"},{"StartPositionTicks":200000000}]}
    """
    let item = try JSONDecoder().decode(EmbyItem.self, from: Data(json.utf8))
    #expect(item.preview(at: .nan) == nil)
    #expect(item.preview(at: 9) == nil)
    #expect(item.preview(at: 20) == nil)
    let preview = try #require(item.preview(at: 10.5))
    #expect(preview.seconds == 10)
    let routing = CatalogRouting()
    routing.observe(.init(status: .satisfied, interfaces: [.wifi]))
    let client = EmbyClient(routing: routing) { request, _ in
        #expect(request.url?.path == "/proxy/emby/Items/v/Images/Chapter/1")
        #expect(request.url?.host() == "nas.local" && request.url?.port == 8920)
        #expect(request.value(forHTTPHeaderField: "X-Emby-Token") == "fixture")
        return HLSResponse(data: Data([1]), status: 200)
    }
    let account = EmbyAccount(root: try #require(URL(string:"https://nas.local:8920/proxy/emby")),
                              device: UUID(), user: "u", secret: "fixture")
    #expect(try await client.chapterImage(account, preview: preview) == Data([1]))
    routing.observe(.init(status: .satisfied, interfaces: [.cellular]))
    await #expect(throws: EmbyFailure.self) { try await client.chapterImage(account, preview: preview) }
}
