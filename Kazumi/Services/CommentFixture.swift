#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import Foundation
import KazumiCore

enum CommentFixture {
    static var active: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-UITesting") && arguments.contains("-fixtureComments")
            && UserDefaults.standard.string(forKey: "TestRunId").flatMap(UUID.init(uuidString:)) != nil
    }
    static func service() throws -> DandanPlay {
        try DandanPlay.fixture { request in
            guard let url = request.url, url.host == "api.dandanplay.net" else { throw MediaError.badAddress }
            switch url.path {
            case "/api/v2/search/episodes":
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                guard query?.first(where: { $0.name == "anime" })?.value?.lowercased() == "dusk" else {
                    return Data(#"{"animes":[]}"#.utf8)
                }
                return Data(
                    #"{"success":true,"animes":[{"animeId":27,"animeTitle":"暮色湖畔","typeDescription":"本机测试 · TV"},{"animeId":28,"animeTitle":"暮色湖畔","typeDescription":"本机测试 · 剧场版"}]}"#
                        .utf8)
            case "/api/v2/bangumi/27":
                return Data(
                    #"{"bangumi":{"animeId":27,"episodes":[{"episodeId":7103,"episodeNumber":"S1","episodeTitle":"春日番外"},{"episodeId":7414,"episodeNumber":"1","episodeTitle":"越过山顶"},{"episodeId":8216,"episodeNumber":"2","episodeTitle":"水面上的月影"}]}}"#
                        .utf8)
            case "/api/v2/bangumi/28":
                return Data(#"{"bangumi":{"animeId":28,"episodes":[]}}"#.utf8)
            case "/api/v2/comment/7414":
                return Data(
                    #"{"comments":[{"p":"0.1,5,16777215,unused","m":"山顶的风好大"},{"p":"1.0,1,16771164,unused","m":"湖水映着晚霞"},{"p":"2.0,1,16777215,unused","m":"一会儿就能看到月亮了"},{"p":"17,1,16777215,unused","m":"晚安"}]}"#
                        .utf8)
            case "/api/v2/comment/8216": return Data(#"{"comments":[]}"#.utf8)
            case "/api/v2/comment/7103": throw MediaError.status(403)
            default: throw MediaError.status(404)
            }
        }
    }
}
#endif
