import Testing
import Foundation
@testable import KazumiCore

// No sockets are opened. Malformed input is generated entirely in memory.
enum SyntheticEndpoint {
    static func withUserInfo(host: String = "example.invalid", scheme: String = "https") -> String {
        var url = URLComponents()
        url.scheme = scheme
        url.host = host
        url.user = "fixture"
        url.password = UUID().uuidString
        url.path = "/sample"
        return url.string!
    }

    // Exercise each private address class with fresh synthetic host bits.
    static func host(prefix: [UInt8]) -> String {
        precondition((1...3).contains(prefix.count))
        return (prefix + (prefix.count..<4).map { _ in UInt8.random(in: 1...254) })
            .map(String.init).joined(separator: ".")
    }
}
@Test func addressValidation() throws {
    for value in [
        "https://127.0.0.1/", SyntheticEndpoint.withUserInfo(), "https://\(SyntheticEndpoint.host(prefix: [10]))", "https://router.local", "file:///etc",
        "http://example.invalid",
    ] {
        #expect(throws: MediaError.self) { try WebAddress.checked(value) }
    }
    let url = try WebAddress.checked("https://example.com/a?x=5")
    #expect(try WebAddress.adding(["x": "a+b&c"], to: url).absoluteString == "https://example.com/a?x=a%2Bb%26c")
}

@Test func metadataFallback() throws {
    let show = try #require(
        Show(
            json: JSONValue(
                data: Data(
                    #"{"id":44,"name":"日本語","name_cn":"","images":{"large":"http://lain.bgm.tv/image.jpg"}}"#.utf8))
        ))
    #expect(show.title == "日本語")
    #expect(show.image?.scheme == "https")
    #expect(show.scoreLabel == nil)
    let winter = Season(year: 2027, quarter: 1)
    #expect(winter.shifted(-1).start == "2026-10-01")
    #expect(winter.shifted(-1).end == winter.start)
    #expect(SearchOptions("  海  ", tag: "TV", season: winter).body["keyword"].text == "海")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["KAZUMI_NETWORK_TESTS"] == "1"))
func publicCatalog() async throws {
    let api = Bangumi.shared
    let result = try await api.search(SearchOptions("葬送的芙莉莲"))
    #expect(result.items.contains(where: { $0.id == 400602 }))
    let show = try await api.detail(400602)
    #expect(show.title == "葬送的芙莉莲")
    #expect(try await api.episodes(400602).count == 28)
    #expect(try await api.calendar().count == 7)
    #expect(try await !api.trending().isEmpty)
    #expect(try await !api.credits(400602, staff: false).isEmpty)
    #expect(try await !api.credits(400602, staff: true).isEmpty)
    #expect(try await !api.related(400602).isEmpty)
    #expect(try await !api.search(SearchOptions(season: Season(), sort: .heat)).items.isEmpty)
}

@Test func redirectBoundaries() throws {
    var original = try URLRequest(url: WebAddress.checked("https://example.org/x"))
    original.setValue("text/html", forHTTPHeaderField: "Accept")
    original.setValue("https://example.org/", forHTTPHeaderField: "Referer")
    original.setValue("sensitive", forHTTPHeaderField: "Cookie")
    let www = try URLRequest(url: WebAddress.checked("https://www.example.org/x"))
    let external = try URLRequest(url: WebAddress.checked("https://example.net/x"))
    let safe = try #require(SafeRedirects.redirect(original, to: www))
    #expect(safe.value(forHTTPHeaderField: "Referer") == "https://example.org/")
    #expect(safe.value(forHTTPHeaderField: "Accept") == "text/html")
    #expect(safe.value(forHTTPHeaderField: "Cookie") == nil)
    #expect(SafeRedirects.redirect(original, to: external)?.value(forHTTPHeaderField: "Referer") == nil)
    original.setValue("Bearer test", forHTTPHeaderField: "Authorization")
    #expect(SafeRedirects.redirect(original, to: www) == nil)
    #expect(SafeRedirects.redirect(original, to: external) == nil)
}

@Test func normalEpisodesOnly() throws {
    let rows = try JSONValue(
        data: Data(
            #"""
            [{"type":3,"id":100,"sort":0,"name":"ED"},
             {"type":0,"id":103,"sort":3,"name":"C","duration":"00:23:40","desc":"a"},
             {"type":0,"id":101,"sort":1,"name_cn":"第一集"},
             {"type":0,"id":103,"sort":3,"name":"Duplicate"},
             {"type":0,"id":102,"sort":2,"duration_seconds":120},
             {"type":1,"id":104,"sort":4,"name":"SP"}]
            """#.utf8)
    ).items
    let result = Bangumi.mainEpisodes(rows)
    #expect(result.map(\.id) == [101, 102, 103])
    #expect(result[1].duration == 120)
    #expect(result.last?.duration == 1420)
    #expect(result.last?.synopsis == "a")
}
@Test func localReminderCalendarMapping() throws {
    let show = Show(id: 700, title: "回家")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 8 * 3600))
    let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 21)))
    for day in 1...7 {
        let item = try #require(WeeklyReminder(show: show, weekday: day, hour: 20, minute: 35))
        let next = try #require(
            calendar.nextDate(after: start, matching: item.components, matchingPolicy: .nextTime))
        #expect(BroadcastDay.today(next, calendar: calendar) == day)
        #expect(calendar.component(.hour, from: next) == 20)
        #expect(WeeklyReminder(identifier: item.identifier, title: item.title, components: item.components) == item)
        #expect(
            WeeklyReminder(identifier: "other.prefix.700", title: item.title, components: item.components) == nil)
    }
    #expect(WeeklyReminder(show: show, weekday: 0, hour: 8, minute: 0) == nil)
    #expect(WeeklyReminder(show: show, weekday: 1, hour: 24, minute: 0) == nil)
    #expect(WeeklyReminder(show: .personal(title: "片名"), weekday: 1, hour: 8, minute: 0) == nil)
}
@Test func screenshotSearchDoesNotUseResponseMedia() throws {
    let jpeg = Data([0xff, 0xd8, 0xff, 0x00])
    let request = try SceneLookup.request(jpeg)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.host == "api.trace.moe")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "image/jpeg")
    #expect(request.httpBody == jpeg)
    #expect(throws: MediaError.self) { try SceneLookup.request(Data([1, 2, 3])) }
    let rows = Data(
        #"""
        {"result":[
          {"anilist":{"id":42,"title":{"native":"風","english":"Wind"},"isAdult":false},"similarity":0.85},
          {"anilist":{"id":42,"title":{"native":"風","english":"Wind"},"isAdult":false},"episode_start":1,"episode_end":2,"at":38.07,"similarity":0.97,"video":"https://unused.example.org/file"},
          {"anilist":{"id":49,"title":{"romaji":"Sky"},"isAdult":false},"episode":4,"similarity":0.89},
          {"anilist":{"id":47,"title":{"native":"不显示"},"isAdult":true},"similarity":0.99},
          {"anilist":109,"similarity":0.99}
        ]}
        """#.utf8)
    let matches = try SceneLookup.parse(rows)
    #expect(matches.map(\.id) == [42, 49])
    #expect(matches[0].episode == "第 1–2 集")
    #expect(matches[0].seconds == 38.07)
    #expect(matches[1].episode == "第 4 集")
}
