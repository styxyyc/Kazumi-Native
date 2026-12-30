#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import Foundation
import KazumiCore

/// Test-only request adapter. Never installs into a normal library and never contacts a
/// provider. Only the owned clip and the controlled HLS test host can be selected by this driver.
struct PlaybackFixture: RuleTransport {
    static let host = "player.example.org"
    static let title = "暮色湖畔"
    static let unavailable = "回归 · 暂不可用"
    static let provider = "回归 · 本机样片"

    static var active: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-UITesting") && arguments.contains("-fixtureSources")
            && UserDefaults.standard.string(forKey: "TestRunId").flatMap(UUID.init(uuidString:)) != nil
    }

    private static var home: Bool {
        active && ProcessInfo.processInfo.arguments.contains("-fixtureHomeRotation")
    }

    static var usesCatalogPages: Bool { home }

    static let scheduledShow = Show(
        id: 63_126, title: title + " 第二季", image: URL(filePath: "/fixture/cover"),
        summary: "湖边小站重新开门。傍晚的列车带来一封写给旧友的信。", episodeCount: 80)

    static var scheduledEpisodes: [Episode] {
        let today = CatalogCursor(.daily).cutoff
        let next = CatalogCursor(.daily, now: Date(timeIntervalSinceNow: 7 * 86_400)).cutoff
        return (1...80).map { number in
            Episode(
                id: number, number: number, title: "湖边小站",
                date: (25...26).contains(number) ? today : number == 27 ? next : "",
                ordinal: number == 26 ? "37.5" : String(number + 12))
        }
    }

    static func page(_ cursor: CatalogCursor, refresh: Bool) async throws -> CatalogPage {
        let base = cursor.offset + ((CatalogFeed.allCases.firstIndex(of: cursor.feed) ?? 0) + 1) * 100_000
        let rows: [JSONValue] = (1...30).map { number in
            let show: JSONValue = .object([
                "id": .int(base + number), "name": .string("\(title) \(base + number)"),
                "date": .string(cursor.cutoff), "eps": .int(18),
                "rating": .object(["rank": .int(cursor.offset + number), "score": .double(8.9)]),
                "collection": .object(["doing": .int(500 - number)]),
            ])
            if cursor.feed == .popular { return .object(["subject": show, "count": .int(500 - number)]) }
            return show
        }
        if cursor.feed == .daily || cursor.feed == .weekly {
            return try cursor.page(
                .array([
                    .object([
                        "weekday": .object(["id": .int(cursor.weekday)]), "items": .array(rows),
                    ])
                ]))
        }
        guard String(format: "%04d-%02d", cursor.year, cursor.month) == String(cursor.cutoff.prefix(7)) else {
            return CatalogPage(entries: [], next: nil)
        }
        return try cursor.page(.object(["data": .array(rows), "total": .int(120)]))
    }

    @MainActor static func makeApp() -> AppModel {
        let discovery = home ? Discovery(cache: nil, observePath: false, fetch: homeFeed) : Discovery()
        return AppModel(transport: PlaybackFixture(), discovery: discovery)
    }

    private static func homeFeed(_ part: DiscoveryPart) async throws -> Discovery.Response {
        // A non-HTTP placeholder keeps this fixture entirely offline.
        let image = URL(filePath: "/fixture/cover")
        let base = (DiscoveryPart.allCases.firstIndex(of: part) ?? 0) * 100 + 71000
        let shows = (1...24).map { number in
            Show(id: base + number, title: "\(title) \(base + number)", image: image, episodeCount: 2)
        }
        if part == .calendar {
            return .days(
                (1...7).map { weekday in
                    BroadcastDay(
                        id: weekday,
                        shows: weekday == BroadcastDay.today() ? shows : Array(shows.prefix(weekday + 6)))
                })
        }
        return .shows(shows)
    }

    static func makeRule(_ name: String = provider) throws -> SourceRule {
        let text = RuleExample.json
            .replacingOccurrences(of: "本地练习", with: name)
            .replacingOccurrences(of: "video.example.invalid", with: host)
        guard let rule = try SourceRule.importing(text).first else { throw MediaError.unexpectedData }
        return rule
    }

    @MainActor static func prepare(_ app: AppModel) {
        guard active else { return }
        do {
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-fixtureSourceTitle") {
                try app.ruleStore.install(["甲", "乙", "丙", "丁"].map(makeRule))
                guard let file = Bundle.main.url(forResource: "Dusk", withExtension: "mp4") else {
                    throw MediaError.badAddress
                }
                app.resolveTrack = { _ in file }
                app.play(Show(id: -63_125, title: title, original: "Dusk", episodeCount: 7), episode: 7)
                return
            }
            if arguments.contains("-fixtureAdaptivePlayback") {
                try app.ruleStore.install([makeRule()])
                var firstProbe = true
                app.resolveTrack = { track in
                    let backup = track.url.path.hasPrefix("/b/")
                    if backup && firstProbe {
                        firstProbe = false
                        throw MediaError.status(503)
                    }
                    let path = backup ? "Dusk.mp4" : "Wait.m3u8"
                    guard let url = URL(string: "http://127.0.0.1:18374/" + path) else {
                        throw MediaError.badAddress
                    }
                    return url
                }
                app.play(Show(id: 63_124, title: title, episodeCount: 2), episode: 2)
                return
            }
            if home, arguments.contains("-fixtureEpisodeSchedule") {
                let saved = try makeRule()
                try app.ruleStore.install([makeRule(unavailable), saved])
                var binding = RuleBinding(
                    ruleID: saved.id, source: "/show/42", title: scheduledShow.title, road: 0, offset: 12)
                binding.numbering = .labels
                app.edit(scheduledShow) {
                    $0.binding = binding
                    $0.record(.init(episode: 3, elapsed: 14, duration: 40))
                }
                app.resolveTrack = { _ in throw MediaError.unexpectedData }
                app.homePath = [.show(scheduledShow)]
                return
            }
            if arguments.contains("-fixtureEpisodeList") {
                guard let url = Bundle.main.url(forResource: "Dusk", withExtension: "mp4") else {
                    throw MediaError.badAddress
                }
                let show = Show(id: -63_123, title: title, episodeCount: 12)
                let titles = [
                    "湖边小站", "风停了", "归鸟", "渡口", "日落之前", "背光的山", "一封信", "萤火虫", "乘车的人",
                    "末班车", "远方的灯", "月色如水",
                ]
                let tracks = titles.enumerated().map { offset, name in
                    PlayTrack(number: offset + 1, name: name, url: url, rule: nil, provider: provider)
                }
                app.edit(show) {
                    $0.intro = 6
                    for n in [1, 2] { $0.record(.init(episode: n, elapsed: 40, duration: 40, completed: true)) }
                    $0.record(.init(episode: 10, elapsed: 19, duration: 40))
                    $0.record(.init(episode: 3, elapsed: 15, duration: 40))
                }
                app.playback = Playlist(request: PlayRequest(show, number: 3), tracks: tracks, initial: 2)
                return
            }
            if arguments.contains("-fixtureStalledHLS") {
                guard let remote = URL(string: "http://127.0.0.1:18374/Wait.m3u8") else {
                    throw MediaError.badAddress
                }
                let show = Show(id: -63_122, title: title, episodeCount: 2)
                let track = PlayTrack(number: 1, name: "第 1 集", url: remote, rule: nil, provider: provider)
                app.resolveTrack = { _ in remote }
                app.playback = Playlist(request: PlayRequest(show), tracks: [track], initial: 0)
                return
            }
            if arguments.contains("-fixturePlaybackRecovery") {
                try recovery(in: app, slow: arguments.contains("-fixtureSlow"))
                return
            }
            if !CatalogFixture.active { try app.ruleStore.install([makeRule(unavailable), makeRule()]) }
            let selection =
                ProcessInfo.processInfo.arguments.contains("-fixtureSelection")
                && ProcessInfo.processInfo.arguments.contains("-fixtureDownloads")
            app.resolveTrack = { track in
                if selection, track.url.host() == host, track.rule?.name == provider,
                    (1...2).contains(track.number), track.url.path == "/a/\(track.number).mp4"
                {
                    let path = track.number == 1 ? "Dusk.mp4" : "Master.m3u8"
                    guard let local = URL(string: "http://127.0.0.1:18374/" + path) else {
                        throw MediaError.badAddress
                    }
                    return local
                }
                return try resolve(track)
            }
            if home { return }
            app.play(
                Show(id: -63_120, title: title, episodeCount: 2), episode: 1,
                action: selection ? .chooseDownloads : .play)
        } catch { app.notice = readableError(error) }
    }

    @MainActor private static func recovery(in app: AppModel, slow: Bool) throws {
        guard app.playback == nil else { return }
        let show = Show(id: -63_121, title: title, episodeCount: 2)
        let scene = try WebAddress.checked("https://player.example.org/a/1.mp4")
        let track = PlayTrack(number: 1, name: "第 1 集", url: scene, rule: try makeRule(), provider: provider)
        var attempts = slow ? 0 : 1
        app.resolveTrack = { track in
            attempts += 1
            switch attempts {
            case 1: try await Task.sleep(for: .seconds(60))
            case 2: throw MediaError.status(503)
            default: break
            }
            return try resolve(track)
        }
        app.edit(show) { $0.record(PlaybackMark(episode: 1, elapsed: 14, duration: 40)) }
        app.playback = Playlist(request: PlayRequest(show), tracks: [track], initial: 0)
    }

    func load(_ request: URLRequest, for rule: SourceRule) async throws -> Data {
        guard request.httpMethod == "GET", let url = request.url, url.host() == Self.host else {
            throw MediaError.badAddress
        }
        if Self.home, ProcessInfo.processInfo.arguments.contains("-fixtureEpisodeSchedule") {
            let saved = rule.name == Self.provider && url.path == "/show/42"
            NSLog("EpisodeScheduleFixture %@", saved ? "saved chapters" : "unexpected request")
            guard saved else { throw MediaError.badAddress }
            // Episode 15 is missing and 100 falls outside this season's catalog.
            let rows = [100, 61, 16, 14, 13].map { "<li><a href=\"/a/\($0).mp4\">第 \($0) 集</a></li>" }
            return Data("<html><body><ul>\(rows.joined())</ul></body></html>".utf8)
        }
        // Keep every lookup pending for the explicit cancel/manual UI scenario.
        // The second rule otherwise finishes just as the cancel control appears.
        if Self.home, ProcessInfo.processInfo.arguments.contains("-fixtureSlowLookup") {
            try await Task.sleep(for: .seconds(20))
        }
        if ProcessInfo.processInfo.arguments.contains("-fixtureSourceTitle") {
            if url.path == "/show/42" {
                return Data("""
                    <html><body><ul><li><a href="/a/6.mp4">第 6 集</a></li>
                    <li><a href="/a/7.mp4">第 7 集</a></li></ul></body></html>
                    """.utf8)
            }
            guard url.path == "/search" else { throw MediaError.badAddress }
            if rule.name == "丁" {
                // Leave one request in flight until the source page is dismissed.
                let pending = AsyncStream<Void>.makeStream()
                defer { pending.continuation.finish() }
                for await _ in pending.stream {}
                throw CancellationError()
            }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            let title = rule.name == "乙" ? "Dusk" : Self.title
            guard query?.first(where: { $0.name == "q" })?.value == title else {
                return Data("<html><body></body></html>".utf8)
            }
            let hit = "<article><a href=\"/show/42\">\(title) · \(rule.name)</a></article>"
            return Data("<html><body>\(hit)</body></html>".utf8)
        }
        if rule.name == Self.unavailable { throw MediaError.status(503) }
        guard rule.name == Self.provider else { throw MediaError.unexpectedData }
        switch url.path {
        case "/search":
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            let keyword = query?.first(where: { $0.name == "q" })?.value
            if Self.home, let keyword, keyword.hasPrefix(Self.title + " "),
                let number = Int(keyword.suffix(5)), (71001...71324).contains(number)
            {
                return Data(RuleExample.results.replacingOccurrences(of: Self.title, with: keyword).utf8)
            }
            guard keyword == Self.title else {
                throw MediaError.unexpectedData
            }
            return Data(RuleExample.results.utf8)
        case "/show/42":
            // The trailer is intentionally mixed with regular episodes. The second source
            // advertises them in reverse order so that switching cannot rely on array position.
            let html = """
                <html><body>
                  <ul>
                    <li><a href="/trailer.mp4">预告</a></li>
                    <li><a href="/a/1.mp4">第 1 集</a></li>
                    <li><a href="/a/2.mp4">第 2 集</a></li>
                  </ul>
                  <ul>
                    <li><a href="/b/2.m3u8">EP02</a></li>
                    <li><a href="/b/1.m3u8">EP01</a></li>
                  </ul>
                </body></html>
                """
            return Data(html.utf8)
        default: throw MediaError.status(404)
        }
    }

    static func resolve(_ track: PlayTrack) throws -> URL {
        guard track.rule?.name == provider, track.url.host() == host, (1...2).contains(track.number) else {
            throw MediaError.badAddress
        }
        switch track.url.path {
        case "/a/\(track.number).mp4":
            if let file = Bundle.main.url(forResource: "Dusk", withExtension: "mp4") { return file }
        case "/b/\(track.number).m3u8":
            if let url = URL(string: "http://127.0.0.1:18374/Tracks.m3u8") { return url }
        default: break
        }
        throw MediaError.unexpectedData
    }
}
#endif
