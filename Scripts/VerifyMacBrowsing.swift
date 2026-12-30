// Command-line checks against the actual app types, isolated by VerifyMacPlayback.
// No application lifecycle, windows, event injection, credentials or media sites.
import AppKit
import ImageIO
import KazumiCore
import SwiftUI
@testable import Kazumi

private actor PosterServer {
    let data: Data
    private(set) var urls: [URL] = []
    private(set) var active = 0
    private(set) var peak = 0

    private var held: Set<URL>

    init(_ data: Data, hold addresses: Set<URL>) {
        self.data = data
        held = addresses
    }

    var waitingForDisplay: Bool { held.isSubset(of: urls) }
    func completed(_ count: Int) -> Bool { urls.count >= count && active == 0 }
    func release() { held.removeAll() }

    func image(_ request: URLRequest) async throws -> Data {
        guard let url = request.url else { throw Failure("没有封面地址") }
        urls.append(url)
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        let deadline = ContinuousClock.now + .seconds(5)
        while held.contains(url) {
            guard ContinuousClock.now < deadline else { throw Failure("可见请求未加入预取") }
            try await Task.sleep(for: .milliseconds(2))
        }
        try await Task.sleep(for: .milliseconds(35))
        return data
    }
}

private actor ChartServer {
    private(set) var attempts: [MacCatalogCursor] = []

    func page(_ position: MacCatalogCursor) async throws -> MacCatalogPage {
        attempts.append(position)
        let old = Show(id: 1, title: "原条目")
        let added = Show(id: 2, title: "第二页")
        switch position {
        case .popular(24):
            if attempts.count == 1 { throw URLError(.timedOut) }
            return .init(shows: [old, added, added], next: .popular(48))
        case .popular(48), .popular(72):
            return .init(shows: [added], next: .popular(position == .popular(48) ? 72 : 96))
        case .ranking:
            try? await Task.sleep(for: .milliseconds(40))
            return .init(shows: [added], next: .end)
        default: return .init(shows: [], next: .end)
        }
    }
}

extension VerifyMacPlayback {
    static func verifyBrowsing(bundle: Bundle) async throws {
        try await charts()
        try await posters(bundle)
        try icons(bundle)
        try await quickInstall()
        try await verifyRulePicks(bundle: bundle)
    }

    // Opt in separately. Only the default repository's public index and JSON
    // files are requested. Never search, resolve or play any of their sources.
    static func verifyRuleIndex() async throws {
        let file = LocalFiles.root.appending(path: "repository-check.json")
        let store = RuleStore(file: file)
        let setup = MacRuleSetup()
        var selection: MacRuleSetup.Preview?
        await setup.install(source: "", store: store, preview: { selection = $0 })?.value
        guard let selection, selection.invalidCount == 0, !selection.plan.items.isEmpty else {
            throw Failure(setup.message ?? "未能读取有效的公开索引")
        }
        await setup.installer.run(selection.plan, repository: selection.repository, store: store)?.value
        guard let result = setup.installer.result else { throw Failure("未能安装公开规则") }
        let items = selection.plan.items
        let expected = items.filter { !result.unsupportedPostIDs.contains($0.id) }
        let saved = RuleStore(file: file)
        try check(result.failed.isEmpty && result.remaining == 0 && result.skipped == 0, "部分规则文件未能安装")
        try check(
            result.installed > 0 && result.installed + result.unsupportedPostIDs.count == items.count
                && result.installed == expected.count && saved.rules.count == expected.count,
            "规则安装与受限总数未对应公开索引")
        try check(
            saved.rules.map(\.revision) == store.rules.map(\.revision)
                && zip(saved.rules, expected).allSatisfy { saved, item in
                    saved.id == item.id && saved.rule.version == item.version && saved.rule.canExecute
                },
            "安装与重读结果未对应公开索引")
        print(
            "公开规则 \(items.count) 条，安装 \(result.installed) 条，跨站搜索 POST 受限 \(result.unsupportedPostIDs.count) 条，已启用 \(saved.enabled.count) 条")
    }

    private static func charts() async throws {
        let seed = Show(id: 1, title: "原条目")
        let server = ChartServer()
        let chart = MacCatalogStream(fetch: server.page)
        chart.reset(.init(shows: [seed], next: .popular(24)))
        let first = chart.more()
        try check(chart.more() == nil && chart.loading, "可见区域重复触发了同一页")
        await first?.value
        try check(chart.issue != nil && chart.shows == [seed] && chart.cursor == .popular(24), "翻页失败丢失原数据")
        await chart.more()?.value
        try check(chart.shows.map(\.id) == [1, 2] && chart.issue == nil, "重试或跨页去重失败")
        await chart.more()?.value
        try check(chart.issue != nil && chart.cursor == .popular(96), "连续重复页没有停止自动翻页")
        await chart.more()?.value
        try check(chart.cursor == .end && chart.more() == nil, "到底后仍可重复请求")
        chart.reset(.init(shows: [seed], next: .ranking(24)))
        let delayed = chart.more()
        await Task.yield()
        chart.reset(.init(shows: [seed], next: .popular(24)))
        await delayed?.value
        try check(chart.shows == [seed] && chart.cursor == .popular(24), "旧请求覆盖了已刷新的列表")

        let marathon = MacCatalogStream { position in
            guard case .ranking(let offset) = position else { throw Failure("排行榜游标错误") }
            let rows = (offset..<(offset + 49)).map { Show(id: $0, title: "测试 \($0)") }
            return .init(shows: rows, next: offset >= 913 ? .end : .ranking(offset + 48))
        }
        marathon.reset(.init(shows: [seed], next: .ranking(1)))
        for section in 0..<20 {
            let width = [474, 968, 1388, 1600][section % 4]
            let grid = MacPosterGrid(layout: .init(.init(width: CGFloat(width), height: 720)), accessibility: false)
            let count = marathon.shows.count
            let visible = Set(max(0, count - grid.columns)..<count)
            let window = grid.lookahead(visible: visible, count: count)
            try check(window?.needsPage == true, "滚动到尾部没有触发下一页")
            await marathon.more()?.value
            try check(marathon.shows.count == count + 48, "列表跨页重复或漏项")
        }
        try check(marathon.cursor == .end && marathon.shows.map(\.id) == Array(1...961), "多次滚动后顺序发生变化")

        let directory = LocalFiles.root.appending(path: "catalog.json")
        let january = MacCatalogCursor.latest(year: 2027, month: 1, offset: 0)
        let model = Discovery(cache: directory, observePath: false) { _ in
            .chart(.init(shows: [seed], next: january))
        }
        await model.load([.latest])
        let read = Discovery(cache: directory, observePath: false) { _ in throw URLError(.notConnectedToInternet) }
        await read.load([.latest])
        let saved = read.stream(.latest)
        try check(read.stream(.latest) === saved && read.stream(.ranking) !== saved, "片单之间未隔离或丢失原列表")
        try check(saved.shows == [seed] && saved.cursor == january, "首屏离线缓存未能恢复游标")
        await read.load([.latest], refresh: true)
        try check(saved.shows == [seed] && read.issue([.latest]) != nil, "刷新失败覆盖了缓存")
        try await read.clearDiskCache()
        try check(!FileManager.default.fileExists(atPath: directory.path), "清理后目录缓存仍在")
        let defaults = UserDefaults.kazumi
        defaults.set(
            Data(
                #"{"order":["local"],"hidden":["showcase","popular","ranking","season","today","suggestions"]}"#
                    .utf8),
            forKey: "test-layout")
        let home = HomePreferences(defaults: defaults, key: "test-layout")
        try check(!home.visible.contains(.latest), "升级后改变了离线首页")
        home.reset()
        try nativeTable(home)
        home.reset()
        try check(home.move(.resume, toGap: home.order.count) && home.order.last == .resume, "移到最后失败")
        try check(home.move(.latest, toGap: 0) && home.order.first == .latest, "最新动画不能前移")
        try check(!home.move(.latest, toGap: -1) && !home.move(.latest, toGap: 1), "无效位置被接受")
        try check(HomePreferences(defaults: defaults, key: "test-layout").order == home.order, "未保存顺序")
        let feed = DiscoveryItems(trends: [seed], ranking: [seed], latest: [seed])
        let view = HomeContent(
            visible: [.latest, .ranking, .popular], feed: feed,
            library: MediaLibrary(), highlights: HomeHighlights())
        try check(view.rows == [.latest, .ranking, .popular] && view.catalog[.latest] == [seed], "移动后未显示最新片架")
        let bottom = HomeContent(
            visible: [.popular, .latest], feed: feed,
            library: MediaLibrary(), highlights: HomeHighlights())
        try check(bottom.rows == [.popular], "连续列表重复出现")
        for item in HomeShelf.allCases {
            for gap in 0...home.order.count {
                home.reset()
                let from = home.order.firstIndex(of: item)!
                let changed = home.move(item, toGap: gap)
                try check(
                    home.order[gap > from ? gap - 1 : gap] == item && Set(home.order).count == home.order.count
                        && changed == (gap != from && gap != from + 1), "拖动位置错位")
            }
        }
        home.reset()
        home.setVisible(false, for: .latest)
        try check(!HomePreferences(defaults: defaults, key: "test-layout").visible.contains(.latest), "未保存最新动画开关")
        print("目录通过。20 页 961 条切换宽度、去重、重试、重复页停止、清理、离线恢复、旧响应丢弃和首页迁移。")
    }

    private static func nativeTable(_ home: HomePreferences) throws {
        func make() -> MacHomeOrderTable {
            MacHomeOrderTable(preferences: home, rows: home.order, hidden: home.hidden)
        }
        let component = make()
        let coordinator = component.makeCoordinator()
        let scroll = component.makeTable(using: coordinator)
        guard let table = scroll.documentView as? NSTableView, table.window == nil,
            table.numberOfRows == HomeShelf.allCases.count
        else { throw Failure("原生列表未装入全部栏目") }
        table.layoutSubtreeIfNeeded()
        let name = MacHomeOrderTable.Coordinator.type
        guard let paste = coordinator.tableView(table, pasteboardWriterForRow: 0) as? NSPasteboardItem,
            let value = paste.string(forType: name)
        else { throw Failure("未提供本地拖动标识") }
        try check(
            coordinator.source(value, gap: 0) == nil && coordinator.source("invalid", gap: 4) == nil,
            "接受了无效的拖动标识")
        for row in 0..<table.numberOfRows {
            let bounds = table.rect(ofRow: row)
            try check(bounds.height >= 32 && bounds.width >= 260, "栏目点击区不足")
            try check(
                coordinator.insertionGap(row, operation: .on, y: bounds.midY - 2) == row
                    && coordinator.insertionGap(row, operation: .on, y: bounds.midY + 2) == row + 1
                    && coordinator.insertionGap(row, operation: .above, y: bounds.maxY) == row, "插入线位置不匹配")
            guard
                let stack = coordinator.tableView(table, viewFor: table.tableColumns.first, row: row)
                    as? NSStackView
            else { throw Failure("未生成栏目控件") }
            stack.frame = CGRect(origin: .zero, size: bounds.size)
            stack.layoutSubtreeIfNeeded()
            let buttons = stack.arrangedSubviews.compactMap { $0 as? NSButton }
            try check(
                buttons.count == 3 && buttons[0].isEnabled == (row > 0)
                    && buttons[1].isEnabled == (row + 1 < table.numberOfRows), "上下移按钮状态异常")
            for child in stack.arrangedSubviews {
                let hit = stack.hitTest(.init(x: child.frame.midX, y: child.frame.midY))
                try check((child is NSButton) ? hit === child : hit == nil, "拖动和按钮响应区重叠")
            }
        }
        guard let dragged = coordinator.source(value, gap: 2) else { throw Failure("向下拖动一行失败") }
        try check(coordinator.move(dragged, to: 2) && home.order[1] == .resume, "落位错行")
        coordinator.update(make())
        try check(table.selectedRow == 1 && home.hidden.isEmpty, "拖动误改了显示开关或未跟随新行")
        print("原生排序通过。离屏核对行高、手柄和标题、按钮命中、上下半行插入及选中行。")
    }

    private static func posters(_ bundle: Bundle) async throws {
        guard let image = bundle.url(forResource: "MacAmberDefault", withExtension: "png") else {
            throw Failure("缺少测试图")
        }
        let urls = (0..<22).map { URL(string: "https://lain.bgm.tv/pic/cover/l/\($0).png")! }
        let server = PosterServer(try Data(contentsOf: image), hold: [urls[0], urls[1]])
        let cache = ArtworkCache(fetch: server.image)
        let owner = UUID()
        let excluded = [
            URL(string: "https://example.org/pic/cover/l/0")!,
            urls[1].appending(queryItems: [.init(name: "q", value: "a")]),
        ]
        await cache.prefetch(excluded + [urls[0]] + urls, mode: "direct", owner: owner)
        let first = Show(id: 1, title: "封面", image: urls[0])
        let second = Show(id: 2, title: "预取", image: urls[1])
        // Hold both responses until the visible callers have joined. Otherwise
        // eviction of the second poster can turn a cache read into a fourth fetch.
        let deadline = ContinuousClock.now + .seconds(5)
        while !(await server.waitingForDisplay) {
            guard ContinuousClock.now < deadline else { throw Failure("未启动前两张封面的预取") }
            try await Task.sleep(for: .milliseconds(2))
        }
        let joined = Task { try await cache.load(urls[0], maxPixels: 540, mode: "direct") }
        let other = Task { try await cache.load(urls[1], maxPixels: 540, mode: "direct") }
        while await cache.visibleJoinCount < 2 {
            guard ContinuousClock.now < deadline else { throw Failure("可见请求未等待预取响应") }
            try await Task.sleep(for: .milliseconds(2))
        }
        try check(await cache.displayedCover(for: second, mode: "direct") == nil, "预取错误地登记到正在播放")
        await server.release()
        let visible = try await joined.value
        let reused = try await other.value
        try check(await cache.displayedCover(for: first, mode: "direct") === visible, "可见请求返回时未缓存同一张封面")
        try check(await cache.displayedCover(for: second, mode: "direct") === reused, "预取没有被可见图片复用")
        // The first 16 input positions contain two exclusions and one duplicate.
        while !(await server.completed(13)) {
            guard ContinuousClock.now < deadline else { throw Failure("未完成预计的封面预取") }
            try await Task.sleep(for: .milliseconds(5))
        }
        let fetched = await server.urls
        try check(await server.peak <= 3, "预取并发超限")
        try check(Set(fetched) == Set(urls.prefix(13)), "预取确切范围或地址过滤错误")
        let unseen = Show(id: 3, title: "未显示", image: urls[2])
        try check(await cache.displayedCover(for: unseen, mode: "direct") == nil, "后台下载错误地登记到正在播放")
        try check(Set(fetched).count == fetched.count, "重复下载相同封面")
        await cache.prefetch(urls, mode: "direct", owner: owner)
        await cache.clear()
        try await Task.sleep(for: .milliseconds(75))
        try check(await cache.displayedCover(for: first, mode: "direct") == nil, "清理后重新写回图片")
        print("封面通过。合并请求、缓存复用、并发上限、地址限制和清理。")
    }

    private static func icons(_ bundle: Bundle) throws {
        let selection = MacIconSelection()
        try check(selection.current == .amber, "默认图标错误")
        var data = Set<Data>()
        for icon in MacAppIcon.allCases {
            selection.select(icon)
            try check(MacIconSelection().current == icon, "没有记住图标")
            for dark in [false, true] {
                let name = icon.resource(dark: dark)
                guard let url = bundle.url(forResource: name, withExtension: "png"),
                    let file = CGImageSourceCreateWithURL(url as CFURL, nil),
                    let image = CGImageSourceCreateImageAtIndex(file, 0, nil),
                    image.width == image.height, image.width >= 256
                else { throw Failure("图标不可解码 \(name)") }
                data.insert(try Data(contentsOf: url))
                let dock = icon.dockImage(dark: dark, bundle: bundle)
                try check((dock == nil) == (icon == .amber), "程序坞未正确使用或复位图标")
                try checkLaunchMark(icon, dark: dark, bundle: bundle)
            }
        }
        selection.select(.amber)
        try check(MacIconSelection().current == .amber && data.count == 8, "图标资源重复或无法恢复默认")
        var old = KazumiLaunchMark.Frame(0)
        try check(
            old.iconOpacity == 0 && old.backgroundOpacity == 1 && KazumiLaunchMark.duration >= 1,
            "启动时缺少淡入")
        for i in 1...240 {
            let frame = KazumiLaunchMark.Frame(Double(i) / 240)
            try check(
                frame.scale >= old.scale && frame.backgroundOpacity <= old.backgroundOpacity
                    && (i <= 60 ? frame.iconOpacity >= old.iconOpacity : frame.iconOpacity <= old.iconOpacity)
                    && frame.reach >= old.reach && abs(frame.lightOpacity - old.lightOpacity) < 0.10
                    && abs(frame.iconOpacity - old.iconOpacity) < 0.035, "动画出现回跳或闪变")
            old = frame
        }
        try check(
            KazumiLaunchMark.Frame(0.46).iconOpacity == 1 && KazumiLaunchMark.Frame(0.46).lightOpacity > 0.8
                && KazumiLaunchMark.Frame(0.23).lightOpacity == 0 && KazumiLaunchMark.Frame(0.21).reach < 0.1
                && KazumiLaunchMark.Frame(0.34).reach > 0.98 && KazumiLaunchMark.Frame(0.34).lightOpacity == 1
                && KazumiLaunchMark.Frame(0.71).backgroundOpacity < 0.6,
            "图标尚未显现或没有和首页交接")
        try check(old.backgroundOpacity == 0 && old.iconOpacity == 0, "启动层没有完全退出")
        if ProcessInfo.processInfo.environment["KAZUMI_MARK_PREVIEW"] == "1" {
            try launchPreview(bundle)
        }
        print("图标通过。四套深浅离屏渲染、透明轮廓、偏好恢复、程序坞图像选择与启动曲线 240 个采样点。")
    }

    private static func checkLaunchMark(_ icon: MacAppIcon, dark: Bool, bundle: Bundle) throws {
        let mark = KazumiLaunchMark(icon: icon, progress: 0.49, bundle: bundle)
            .frame(width: 760, height: 520).environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: mark)
        guard let image = renderer.cgImage,
            let raster = CGContext(
                data: nil, width: 190, height: 130, bitsPerComponent: 8, bytesPerRow: 760,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let pixels = raster.data?.assumingMemoryBound(to: UInt8.self)
        else { throw Failure("无法离屏渲染") }
        raster.draw(image, in: CGRect(x: 0, y: 0, width: 190, height: 130))
        var colored = 0
        for y in 55..<75 {
            for x in 85..<105 {
                let p = 4 * (y * 190 + x)
                let rgb = [pixels[p], pixels[p + 1], pixels[p + 2]]
                if Int(rgb.max()!) - Int(rgb.min()!) > 18 { colored += 1 }
            }
        }
        try check(colored > 20, "\(icon.title) 启动图标未在窗口中心绘制")
        // All four arms must emerge behind the paper. Probe each one in
        // the original 760 × 520 coordinate system, allowing for antialiasing.
        for (x, y) in [(349, 211), (349, 309), (416, 221), (416, 299)] {
            let base = Int(pixels[4 * (65 * 190 + 8)])
            var peak = 0
            for u in (x / 4 - 1)...(x / 4 + 1) {
                for v in (y / 4 - 1)...(y / 4 + 1) {
                    let p = 4 * (v * 190 + u)
                    for c in 0..<3 {
                        peak = max(peak, (Int(pixels[p + c]) - base) * (dark ? 1 : -1))
                    }
                }
            }
            try check(peak > (dark ? 75 : 26), "K 形光影没有延伸到折纸外侧")
        }
        // Inside the former tile but clear of the paper and the light beams.
        for x in [79, 110] {
            let p = 4 * (65 * 190 + x)
            let background = 4 * (65 * 190 + 8)
            for c in 0..<4 {
                try check(abs(Int(pixels[p + c]) - Int(pixels[background + c])) < 3, "图标外残留底板")
            }
        }
        if ProcessInfo.processInfo.environment["KAZUMI_MARK_PREVIEW"] == "1" {
            let folder = URL(filePath: ".builds/Screenshots", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let path = folder.appending(path: "Launch-\(icon.resource(dark: dark)).png")
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: path)
            if icon == .amber && !dark {
                let burst = KazumiLaunchMark(icon: icon, progress: 0.345, bundle: bundle)
                    .frame(width: 380, height: 248).environment(\.colorScheme, .light)
                guard let cg = ImageRenderer(content: burst).cgImage else { throw Failure("浅色预览缺帧") }
                try NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(
                    to: folder.appending(path: "Launch-Daylight.png"))
            }
        }
    }

    private static func launchPreview(_ bundle: Bundle) throws {
        let url = URL(filePath: ".builds/Screenshots/Launch.gif")
        let frames = Int((KazumiLaunchMark.duration * 50).rounded(.up))
        guard
            let writer = CGImageDestinationCreateWithURL(
                url as CFURL, "com.compuserve.gif" as CFString,
                frames + 1, nil)
        else { throw Failure("无法导出启动预览") }
        CGImageDestinationSetProperties(
            writer,
            [
                kCGImagePropertyGIFDictionary:
                    [kCGImagePropertyGIFLoopCount: 0]
            ] as CFDictionary)
        for i in 0...frames {
            try autoreleasepool {
                let progress = Double(i) / Double(frames)
                let pair = HStack(spacing: 0) {
                    KazumiLaunchMark(icon: .amber, progress: progress, bundle: bundle)
                        .frame(width: 300, height: 248)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .environment(\.colorScheme, .light)
                    KazumiLaunchMark(icon: .indigo, progress: progress, bundle: bundle)
                        .frame(width: 300, height: 248)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .environment(\.colorScheme, .dark)
                }
                guard let image = ImageRenderer(content: pair).cgImage else { throw Failure("启动预览缺帧") }
                let delay = i == frames ? 0.8 : 0.02
                CGImageDestinationAddImage(
                    writer, image,
                    [
                        kCGImagePropertyGIFDictionary:
                            [kCGImagePropertyGIFDelayTime: delay]
                    ] as CFDictionary)
            }
        }
        try check(CGImageDestinationFinalize(writer), "无法完成启动预览")
    }

    private static func quickInstall() async throws {
        let setup = MacRuleSetup()
        let blocked = "跨站样本"
        let repo = CatalogFixture(unsupportedPost: blocked)
        let url = LocalFiles.root.appending(path: "quick.json")
        let store = RuleStore(file: url)
        let job = setup.install(source: "", store: store, provider: repo)
        try check(job != nil && setup.install(source: "", store: store, provider: repo) == nil, "一键安装重复启动")
        await job?.value
        guard let first = setup.installer.result, let failed = first.failed.keys.first else {
            throw Failure("未记录临时失败项")
        }
        try check(
            store.rules.count == 13 && setup.canRetry && first.failed.count == 1
                && first.unsupportedPostIDs == [blocked] && first.remaining == 0,
            "未区分已安装、跨站提交和临时失败的规则")
        let id = store.rules[0].id
        let edited = RuleExample.json.replacingOccurrences(of: "本地练习", with: store.rules[0].rule.name)
            .replacingOccurrences(of: "video.example.invalid", with: "edited.example.org")
        guard let custom = try SourceRule.importing(edited).first else { throw Failure("未能构造本地修改") }
        try store.install([custom], replacing: id)
        try store.enable(id, false)
        let saved = store.rules[0].rule
        await setup.install(source: "", store: store, provider: repo)?.value
        try check(
            store.rules.count == 14 && store.rules.last?.id == failed && !setup.canRetry
                && setup.installer.processed == 1 && setup.installer.result?.installed == 1,
            "重试应只补临时失败项")
        let restored = RuleStore(file: url)
        try check(
            restored.rules.count == 14 && saved == custom && restored.rules.first?.rule == saved
                && restored.rules.first?.enabled == false,
            "未保留原顺序、已有规则或停用状态")
        await setup.install(source: "", store: store, provider: repo)?.value
        try check(
            !setup.canRetry && setup.installer.result?.unsupportedPostIDs == [blocked]
                && setup.installer.result?.failed.isEmpty == true && store.rules.count == 14,
            "仅剩跨站提交时不能提示重试")
        await setup.install(source: "", store: store, provider: CatalogFixture())?.value
        try check(setup.message == "规则已全部安装" && setup.installer.result == nil, "重复安装没有跳过已有项")
        let interrupted = RuleStore(file: LocalFiles.root.appending(path: "stopped.json"))
        let cancel = setup.install(source: "", store: interrupted, provider: repo)
        try await Task.sleep(for: .milliseconds(120))
        setup.cancel()
        await cancel?.value
        try check(interrupted.rules.isEmpty && !setup.busy && setup.canRetry, "取消后仍写入或无法重试")
        print("一键安装通过。隔离仓库 15 条，首次成功 13 条，跨站提交受限 1 条，仅重试补齐临时失败的 1 条。保留停用状态，重复操作与取消正确。")
    }
}
