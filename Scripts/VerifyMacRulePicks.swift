// These fixtures never request a website. The final live check is explicitly opt-in.
import Foundation
import KazumiCore
@testable import Kazumi

private actor PickPages: RuleTransport {
    private(set) var requests = 0
    private(set) var hosts = Set<String>()
    private(set) var peak = 0
    private var active = 0
    let external: Bool
    let cancelChapters: Bool
    let apiTitles: [String]
    let apiEpisode: String
    init(
        external: Bool = false, cancelChapters: Bool = false,
        apiTitles: [String] = [MacRuleProbe.keyword + " 剧场版", MacRuleProbe.keyword], apiEpisode: String = "第1集"
    ) {
        self.external = external
        self.cancelChapters = cancelChapters
        self.apiTitles = apiTitles
        self.apiEpisode = apiEpisode
    }

    func load(_ request: URLRequest, for rule: SourceRule) async throws -> Data {
        guard MacRulePick.allowed(request, rule: rule), let url = request.url else {
            throw Failure("检测发送了目录以外的请求")
        }
        requests += 1
        hosts.insert(url.host() ?? "")
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        try await Task.sleep(for: .milliseconds(20))
        let search = url.absoluteString.removingPercentEncoding?.contains(MacRuleProbe.keyword) == true
        if cancelChapters && !search { throw CancellationError() }
        let path = external ? "https://other.example.org/detail" : "/detail/77"
        let hit = "<a href='\(path)'>\(MacRuleProbe.keyword)</a>"
        let episode = "<a class='module-play-list-link' href='/episode/1'>第1集</a>"
        let body: String
        switch (rule.id, search) {
        case ("fqdm", true):
            body =
                "<div class='module-items module-card-items'><div class='module-card-item module-item'><div class='module-card-item-title'>\(hit)</div></div></div>"
        case ("blbl", true):
            body =
                "<div class='module-card-item module-item'><div class='module-card-item-title'>\(MacRuleProbe.keyword)</div><a class='module-card-item-poster' href='\(path)'></a></div>"
        case ("yhdmat", true):
            body = "<div id='search_list'><ul><li><h6>\(hit)</h6></li></ul></div>"
        case ("yhdmat", false):
            body = "<div class='ep-panel mb-3'><ul><li>\(episode)</li></ul></div>"
        case ("guangsu", true):
            let rows = apiTitles.enumerated().map { ["vod_name": $0.element, "vod_id": String(76 + $0.offset)] }
            return try JSONSerialization.data(withJSONObject: ["list": rows])
        case ("guangsu", false):
            guard try rule.chapterRequest(for: "77").url == url else { throw Failure("误查了近似片名的分集") }
            body =
                #"{"list":[{"vod_play_from":"sample","vod_play_url":"\#(apiEpisode)$https://media.example.org/example.m3u8"}]}"#
        default: body = "<div class='module-play-list'>\(episode)</div>"
        }
        return Data(body.utf8)
    }
}

extension VerifyMacPlayback {
    static func verifyRulePicks(bundle: Bundle) async throws {
        let picks = try MacRulePick.load(bundle: bundle)
        try check(picks.map(\.id) == ["fqdm", "blbl", "yhdmat", "guangsu"], "备选目录不一致")
        try check(bundle.url(forResource: "MacRulePicks-MIT", withExtension: "txt") != nil, "缺少许可")
        let setup = MacRuleSetup()
        for pick in picks {
            let file = LocalFiles.root.appending(path: "one-\(pick.id).json")
            let store = RuleStore(file: file)
            try check(try setup.installPicks([pick], store: store) == 1, "单条安装失败")
            let reloaded = RuleStore(file: file)
            try check(reloaded.enabled == [pick.rule] && reloaded.rules.count == 1, "误装了未选规则")
            try store.enable(pick.id, false)
            try check(try setup.installPicks([pick], store: store) == 0 && store.enabled.isEmpty, "重复安装重新启用")
        }
        let file = LocalFiles.root.appending(path: "selections.json")
        let store = RuleStore(file: file)
        let edited = RuleExample.json.replacingOccurrences(of: "本地练习", with: picks[1].rule.name)
            .replacingOccurrences(of: "video.example.invalid", with: "edited.example.org")
        guard let custom = try SourceRule.importing(edited).first else { throw Failure("未创建本机样本") }
        try store.install([custom])
        try store.enable(custom.id, false)
        try check(try setup.installPicks([picks[3]], store: store) == 1, "未安装选中项")
        try check(try setup.installPicks(picks + picks, store: store) == 2, "未按缺少的条目去重")
        let saved = RuleStore(file: file).rules
        try check(
            saved.map(\.id) == ["blbl", "guangsu", "fqdm", "yhdmat"] && saved.first?.rule == custom
                && saved.first?.enabled == false, "顺序、同名修改或停用状态丢失")
        let corrupt = LocalFiles.root.appending(path: "bad-picks.json")
        let original = Data("damaged".utf8)
        try original.write(to: corrupt)
        do {
            try setup.installPicks(picks, store: RuleStore(file: corrupt))
            throw Failure("损坏库不应允许写入")
        } catch is MediaError {}
        try check(try Data(contentsOf: corrupt) == original, "覆盖了损坏文件")

        let catalog = CatalogFixture()
        let available = try await catalog.catalog().rules
        let one = available[2]
        let remote = RuleStore(file: LocalFiles.root.appending(path: "remote-single.json"))
        let plan = CatalogPlan(.install, from: [one], base: await catalog.base, installed: [], single: true)
        let job = setup.catalog.run(plan, repository: catalog, store: remote)
        try check(setup.install(source: "", store: remote, provider: catalog) == nil, "一键与单条同时写入")
        do {
            try setup.installPicks(picks, store: remote)
            throw Failure("仓库安装期间未互斥")
        } catch is MediaError {}
        await job?.value
        try check(remote.rules.isEmpty && setup.catalog.result?.failed[one.id] != nil, "失败项误写入")
        await setup.catalog.run(plan, repository: catalog, store: remote)?.value
        try check(remote.rules.map(\.id) == [one.id], "重试误装仓库中的其他条目")
        print("逐条安装通过。4 条分别独立重读，同名不覆盖，保留停用与顺序，仓库单条失败后只重试所选项。")

        let checkup = MacRuleProbe()
        let fixture = PickPages()
        let work = checkup.start(picks, using: fixture)
        try check(work != nil && checkup.start(picks, using: fixture) == nil, "重复发起检测")
        await work?.value
        let peak = await fixture.peak
        let count = await fixture.requests
        try check(
            count == 8 && peak <= 2 && picks.allSatisfy { checkup.results[$0.id] == .episodes },
            "模拟检测失败 \(count) \(peak) \(checkup.results)")
        let api = picks[3].rule
        let title = MacRuleProbe.keyword
        for titles in [[title + " 剧场版"], [title, title]] {
            let uncertain = PickPages(apiTitles: titles)
            let result = await MacRuleProbe.check(api, using: uncertain)
            try check(await uncertain.requests == 1 && result == .checkTitle, "片名未唯一匹配时不应查分集")
        }
        let preview = PickPages(apiEpisode: "第1集预告")
        let previewResult = await MacRuleProbe.check(api, using: preview)
        try check(await preview.requests == 2 && previewResult == .chooseEpisode, "预告不能确认示例第 1 集")
        let cross = PickPages(external: true)
        let stopped = await MacRuleProbe.check(picks[0].rule, using: cross)
        try check(await cross.requests == 1 && stopped == .searchOnly, "跨域详情不应跟随")
        let single = PickPages(cancelChapters: true)
        await checkup.start([picks[0]], using: single)?.value
        let hosts = await single.hosts
        try check(
            await single.requests == 2 && hosts == Set(picks[0].rule.targets)
                && !checkup.busy && checkup.results.isEmpty,
            "单条检测应只搜一次、查一次分集，分集取消后不应留下站点结论")
        let canceled = checkup.start(picks, using: fixture)
        try await Task.sleep(for: .milliseconds(2))
        checkup.stop()
        await canceled?.value
        try check(!checkup.busy && checkup.results.isEmpty, "取消后仍回写检测状态")
        print("随附规则离线检测通过。四条共 8 次请求，最多并发 2。另核对片名、集号、跨域和取消。")
    }

    static func liveRulePicks(bundle: Bundle) async throws {
        let picks = try MacRulePick.load(bundle: bundle)
        let probe = MacRuleProbe()
        await probe.start(picks)?.value
        for entry in picks { print(entry.rule.name, probe.results[entry.id]?.rawValue ?? "未检测") }
        try check(
            picks.count == 4 && picks.allSatisfy { probe.results[$0.id] == .episodes },
            "未能在全部四条随附规则的分集列表中确认示例第 1 集。此项不测试播放。")
    }
}
