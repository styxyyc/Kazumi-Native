import Foundation

/// Rows and exclusions before deduplication. A missing title takes precedence.
public struct XPathSearchCounts: Sendable {
    public let rows: Int
    public fileprivate(set) var missingTitles = 0
    public fileprivate(set) var invalidLinks = 0
}

/// Matched roads include empty ones. Nodes are counted before per-road deduplication.
public struct XPathRoadCounts: Sendable {
    public let roads: Int
    public fileprivate(set) var emptyRoads = 0
    public fileprivate(set) var nodes = 0
    public fileprivate(set) var invalidLinks = 0
}

extension SourceRule {
    public func parseSearch(_ data: Data) throws -> [RuleHit] {
        try inspectSearch(data).hits
    }

    public func inspectSearch(_ data: Data) throws -> (hits: [RuleHit], xpath: XPathSearchCounts?) {
        if apiSearch {
            let cfg = searchConfig
            let nodes = try JSONPath(cfg["listPath"].text).values(JSONValue(data: data))
            let title = try JSONPath(cfg["namePath"].text)
            let source = try JSONPath(cfg["sourcePath"].text)
            let template = cfg["sourceTemplate"].text.nonEmpty
            let hits = nodes.prefix(500).compactMap { node -> RuleHit? in
                guard let title = title.first(node).text.nonEmpty, let source = source.first(node).text.nonEmpty,
                    source.utf8.count <= 8192
                else { return nil }
                let value = template?.replacingOccurrences(of: "@source", with: source.queryEncoded) ?? source
                return RuleHit(title: String(title.prefix(300)), source: value)
            }.unique()
            return (hits, nil)
        }
        let html = try HTMLDocument(data, declared: textEncoding)
        defer { withExtendedLifetime(html) {} }
        try requireVerified(html)
        let rows = try html.query(selector("searchList"), limit: 500)
        let title = selector("searchName"), link = selector("searchResult")
        var counts = XPathSearchCounts(rows: rows.count)
        let hits = try rows.compactMap { row -> RuleHit? in
            try Task.checkCancellation()
            let name = try html.value(title, in: row)
            let href = try html.value(link, in: row, attribute: "href")
            guard !name.isEmpty else { counts.missingTitles += 1; return nil }
            guard !href.isEmpty, !href.hasPrefix("#"), href.utf8.count <= 8192 else {
                counts.invalidLinks += 1
                return nil
            }
            return RuleHit(title: String(name.prefix(300)), source: href)
        }.unique()
        return (hits, counts)
    }

    private func requireVerified(_ html: HTMLDocument) throws {
        let captcha = raw["antiCrawlerConfig"]
        if captcha["enabled"].flag {
            let detect = captcha["captchaDetectValue"].text.nonEmpty ?? captcha["captchaImage"].text
            let blocked: Bool
            switch captcha["captchaDetectType"].int {
            case 2: blocked = !detect.isEmpty && String(decoding: html.utf8, as: UTF8.self).contains(detect)
            case 3: blocked = false  // No untrusted regular expressions or challenge scripts.
            default: blocked = !detect.isEmpty ? try !html.query(detect, limit: 1).isEmpty : false
            }
            if blocked { throw NetworkFailure(.verify) }
        }
    }

    public func parseRoads(_ data: Data, source: String) throws -> [SourceRoad] {
        try inspectRoads(data, source: source).roads
    }

    public func inspectRoads(_ data: Data, source: String) throws -> (roads: [SourceRoad], xpath: XPathRoadCounts?) {
        if apiChapter { return (try apiRoads(JSONValue(data: data), source: source), nil) }
        let html = try HTMLDocument(data, declared: textEncoding)
        defer { withExtendedLifetime(html) {} }
        try requireVerified(html)
        let rows = try html.query(selector("chapterRoads"), limit: 50)
        let links = selector("chapterResult")
        let page = try? resolve(source)
        var counts = XPathRoadCounts(roads: rows.count)
        var roads: [SourceRoad] = []
        for row in rows {
            try Task.checkCancellation()
            let nodes = try html.query(links, in: row)
            counts.nodes += nodes.count
            if nodes.isEmpty { counts.emptyRoads += 1 }
            var episodes = [SourceEpisode]()
            for node in nodes {
                guard let href = html.link(node), let url = try? resolve(href, relativeTo: page) else {
                    counts.invalidLinks += 1
                    continue
                }
                episodes.append(SourceEpisode(label: html.episodeLabel(node), index: episodes.count, url: url))
            }
            if !episodes.isEmpty {
                roads.append(SourceRoad(name: "线路 \(roads.count + 1)", episodes: episodes.unique()))
            }
        }
        return (roads, counts)
    }

    private func apiRoads(_ root: JSONValue, source: String) throws -> [SourceRoad] {
        let cfg = chapterConfig
        var variables: [String: JSONValue] = ["source": .string(source)]
        for (key, path) in cfg["variables"].object {
            let value = try JSONPath(path.text).first(root)
            guard value != .null else { throw MediaError.message("缺少分集变量 \(key)。") }
            variables[key] = value
        }

        func episode(_ name: String, _ rawURL: String, _ road: Int, _ index: Int) throws -> SourceEpisode? {
            let url: URL
            let page = cfg["episodePage"]
            if let template = page["url"].text.nonEmpty {
                let context: [String: JSONValue] = [
                    "episodeUrl": .string(rawURL), "roadIndex": .int(road), "roadNumber": .int(road + 1),
                    "episodeIndex": .int(index), "episodeNumber": .int(index + 1),
                ]
                let render = RuleTemplate(variables: variables.merging(context) { _, new in new })
                let pagePath = try render.string(template, encoded: true)
                url = try WebAddress.adding(render.query(page["query"]), to: resolve(pagePath))
            } else {
                guard let candidate = try? resolve(rawURL) else { return nil }
                url = candidate
            }
            return SourceEpisode(label: name, index: index, url: url)
        }

        var roads: [SourceRoad] = []
        func add(_ name: String?, _ episodes: [SourceEpisode]) {
            guard !episodes.isEmpty else { return }
            roads.append(SourceRoad(name: name?.nonEmpty ?? "线路 \(roads.count + 1)", episodes: episodes.unique()))
        }
        if cfg["format"].text == "delimited" {
            let roadSeparator = cfg["roadSeparator"].text.nonEmpty ?? "$$$"
            let episodeSeparator = cfg["episodeSeparator"].text.nonEmpty ?? "#"
            let fieldSeparator = cfg["fieldSeparator"].text.nonEmpty ?? "$"
            let names =
                try cfg["roadNamesPath"].text.nonEmpty.map {
                    try JSONPath($0).first(root).text.components(separatedBy: roadSeparator)
                } ?? []
            let groups = try JSONPath(cfg["roadEpisodesPath"].text).first(root).text.components(
                separatedBy: roadSeparator)
            for (r, group) in groups.prefix(50).enumerated() {
                try Task.checkCancellation()
                let entries = group.components(separatedBy: episodeSeparator).prefix(3000)
                let episodes = try entries.enumerated().compactMap { i, entry -> SourceEpisode? in
                    guard let separator = entry.range(of: fieldSeparator) else { return nil }
                    let name = String(entry[..<separator.lowerBound]).trimmed
                    let url = String(entry[separator.upperBound...]).trimmed
                    return try episode(name, url, r, i)
                }
                add(r < names.count ? names[r] : nil, episodes)
            }
        } else {
            let nodes = try cfg["roadsPath"].text.nonEmpty.map { try JSONPath($0).values(root) } ?? [root]
            let roadName = try cfg["roadNamePath"].text.nonEmpty.map { try JSONPath($0) }
            let list = try JSONPath(cfg["episodesPath"].text)
            let name = try JSONPath(cfg["episodeNamePath"].text)
            let url = try cfg["episodeUrlPath"].text.nonEmpty.map { try JSONPath($0) }
            for (r, node) in nodes.prefix(50).enumerated() {
                try Task.checkCancellation()
                let episodes = try list.values(node).prefix(3000).enumerated().compactMap { i, item in
                    try episode(name.first(item).text, url?.first(item).text ?? "", r, i)
                }
                add(roadName?.first(node).text, episodes)
            }
        }
        return roads
    }
}
