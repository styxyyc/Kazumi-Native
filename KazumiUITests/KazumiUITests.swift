import XCTest

@MainActor
final class KazumiUITests: XCTestCase {
    func launch(_ args: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] + args
        app.launchInPortrait()
        return app
    }

    private func capture(_ name: String, after seconds: Double = 0.6) {
        Thread.sleep(forTimeInterval: seconds)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func tap(_ query: XCUIElement, _ title: String, timeout: TimeInterval = 8) {
        XCTAssertTrue(query.waitForExistence(timeout: timeout), "找不到 \(title)")
        query.tap()
    }

    func tab(_ app: XCUIApplication, _ name: String) {
        let tab = app.tabBars.buttons[name].firstMatch
        if tab.exists {
            tab.tap()
        } else if app.cells[name].firstMatch.exists {
            app.cells[name].firstMatch.tap()
        } else {
            tap(app.buttons[name].firstMatch, name)
        }
    }

    func testPlaybackDiagnostics() {
        let app = launch(["-diagnostics"])
        XCTAssertTrue(app.staticTexts["播放时间"].waitForExistence(timeout: 15))
        let predicate = NSPredicate(format: "label CONTAINS %@", "通过")
        let checks = app.staticTexts.matching(predicate)
        XCTAssertTrue(checks.element(boundBy: 2).waitForExistence(timeout: 20))
        capture("Diagnostics")
    }

    func testBrowse() {
        let app = launch()
        let play = app.buttons["heroPlay"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 25))
        capture("Home", after: 4.4)
        if app.frame.width > 680 {
            XCUIDevice.shared.orientation = .landscapeLeft
            capture("HomeLandscape", after: 2)
        }
        tab(app, "媒体库")
        let history = app.buttons["history"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        capture("Library")
        tab(app, "时间表")
        XCTAssertTrue(app.staticTexts["今日放送"].firstMatch.waitForExistence(timeout: 10))
        capture("Schedule", after: 2)
        tab(app, "首页")
        tap(app.buttons["settings"].firstMatch, "设置")
        capture("Settings")
        tap(app.buttons["settingsRules"].firstMatch, "规则管理")
        capture("Rules")
        tap(app.buttons["catalog"].firstMatch, "仓库")
        capture("RuleCatalog", after: 2)
    }

    func testCustomizeHome() {
        let app = launch(["-TestRunId", UUID().uuidString])
        func preferences() {
            tap(app.buttons["settings"].firstMatch, "设置", timeout: 20)
            tap(app.buttons["settingsHome"].firstMatch, "自定义首页")
        }
        func showHome() {
            tap(app.navigationBars.buttons.element(boundBy: 0), "返回设置")
            tap(app.buttons["closeSheet"].firstMatch, "关闭设置")
        }
        preferences()
        let showcase = app.buttons["homeRow-showcase"].firstMatch
        tap(showcase, "隐藏精选")
        XCTAssertEqual(showcase.value as? String, "隐藏")
        capture("HomeLayout")
        showHome()
        XCTAssertFalse(app.buttons["heroPlay"].firstMatch.exists)
        capture("HomeWithoutHero", after: 1.5)
        app.terminate()
        app.launch()
        preferences()
        XCTAssertTrue(showcase.waitForExistence(timeout: 8))
        XCTAssertEqual(showcase.value as? String, "隐藏")
        let reset = app.buttons["resetHome"].firstMatch
        if !reset.isHittable { app.swipeUp() }
        tap(reset, "重置")
        tap(app.buttons["恢复全部栏目"].firstMatch, "确认重置")
        if !showcase.isHittable { app.swipeDown() }
        XCTAssertEqual(showcase.value as? String, "显示")
        showHome()
        XCTAssertTrue(app.buttons["heroPlay"].firstMatch.waitForExistence(timeout: 20))
    }

    func testReorderHome() {
        let app = launch(["-TestRunId", UUID().uuidString])
        tap(app.buttons["settings"].firstMatch, "设置", timeout: 20)
        tap(app.buttons["settingsHome"].firstMatch, "自定义首页")
        let today = app.cells.containing(.button, identifier: "homeRow-today").firstMatch
        let hero = app.cells.containing(.button, identifier: "homeRow-showcase").firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 8))
        XCTAssertTrue(hero.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(today.frame.midY, hero.frame.midY)
        func handle(_ cell: XCUIElement) -> XCUICoordinate {
            // Aim at the middle of the reorder grip, not its trailing edge.
            cell.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -32, dy: 0))
        }
        let first = app.cells.containing(.button, identifier: "homeRow-resume").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        handle(today).press(
            forDuration: 0.45, thenDragTo: handle(first), withVelocity: .slow, thenHoldForDuration: 0.35)
        capture("HomeReordered")
        XCTAssertLessThan(today.frame.midY, hero.frame.midY)
        tap(app.navigationBars.buttons.element(boundBy: 0), "返回设置")
        tap(app.buttons["closeSheet"].firstMatch, "关闭设置")
        let play = app.buttons["heroPlay"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 24))
        capture("HomeTodayFirst", after: 2)
    }

    func testOptionalServices() {
        let app = launch(["-TestRunId", UUID().uuidString])
        // iPad presents Settings in a shorter sheet. Form can discard the
        // offscreen rows when returning from a service's detail view.
        func reveal(_ identifier: String) -> XCUIElement {
            let form = app.collectionViews["settingsForm"].firstMatch
            XCTAssertTrue(form.waitForExistence(timeout: 8))
            let row = app.buttons[identifier].firstMatch
            if !row.exists || !row.isHittable { form.swipeUp() }
            XCTAssertTrue(row.waitForExistence(timeout: 8), "找不到设置项 " + identifier)
            XCTAssertTrue(row.isHittable, "设置项不可点按 " + identifier)
            return row
        }
        tap(app.buttons["settings"].firstMatch, "设置", timeout: 18)
        reveal("settingsBangumi").tap()
        XCTAssertTrue(app.secureTextFields["serviceToken"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["serviceConnect"].firstMatch.isEnabled)
        capture("Bangumi")
        tap(app.navigationBars.buttons.element(boundBy: 0), "返回设置")
        reveal("settingsArtwork").tap()
        XCTAssertTrue(app.secureTextFields["serviceToken"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["serviceConnect"].firstMatch.isEnabled)
        capture("Artwork")
        tap(app.navigationBars.buttons.element(boundBy: 0), "返回设置")
        reveal("settingsWebDAV").tap()
        XCTAssertTrue(app.textFields["davDirectory"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["davConnect"].firstMatch.isEnabled)
        capture("WebDAV")
        tap(app.navigationBars.buttons.element(boundBy: 0), "返回设置")
        let about = reveal("settingsAbout")
        capture("SettingsServices")
        about.tap()
        capture("About")
    }

    func testPublicArtworkPermissionAndProxyAreIndependent() {
        let key = UUID().uuidString
        func open(first: Bool = false) -> XCUIApplication {
            let app = launch([
                "-TestRunId", key, "-fixtureSources", "-fixtureCatalog", "-fixtureHomeRotation",
                "-fixtureNetworkNotice",
            ])
            if first {
                tap(app.buttons["networkNoticeDismiss"].firstMatch, "首次公开服务说明", timeout: 20)
            }
            tap(app.buttons["settings"].firstMatch, "设置", timeout: 20)
            let network = app.buttons["settingsNetwork"].firstMatch
            if !network.isHittable { app.swipeUp() }
            tap(network, "网络设置")
            return app
        }
        func checkProxy(_ app: XCUIApplication) {
            let proxy = app.buttons["catalogProxy"].firstMatch
            XCTAssertTrue(proxy.waitForExistence(timeout: 8))
            XCTAssertTrue((proxy.label + (proxy.value as? String ?? "")).contains("跟随系统"))
        }
        func value(_ app: XCUIApplication, _ id: String, _ label: String) -> XCUIElement {
            let element = app.descendants(matching: .any).matching(
                NSPredicate(
                    format: "identifier == %@ AND (value CONTAINS %@ OR label CONTAINS %@)", id, label, label)
            ).firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 8), "未显示 \(id) 的 \(label)")
            return element
        }
        let app = open(first: true)
        checkProxy(app)
        _ = value(app, "catalogLoadingMode", "自动")
        let rules = value(app, "ruleLoadingMode", "自动")
        let picker = value(app, "imageLoadingMode", "自动")
        capture("NetworkArtwork")
        tap(rules, "规则仓库加速")
        XCTAssertTrue(app.buttons["gh-proxy"].firstMatch.waitForExistence(timeout: 5))
        tap(app.buttons["ghfast"].firstMatch, "指定 ghfast")
        _ = value(app, "ruleLoadingMode", "ghfast")
        tap(picker, "图片加速")
        tap(app.buttons["仅原图"].firstMatch, "仅原图")
        _ = value(app, "imageLoadingMode", "仅原图")
        capture("NetworkOriginalOnly")
        checkProxy(app)
        app.terminate()

        let reopened = open()
        _ = value(reopened, "imageLoadingMode", "仅原图")
        _ = value(reopened, "ruleLoadingMode", "ghfast")
        checkProxy(reopened)
    }

    func testPublicNetworkSettings() {
        let app = launch(["-TestRunId", UUID().uuidString])
        tap(app.buttons["settings"].firstMatch, "设置", timeout: 20)
        let network = app.buttons["settingsNetwork"].firstMatch
        if !network.isHittable { app.swipeUp() }
        tap(network, "网络设置")
        tap(app.buttons["catalogProxy"].firstMatch, "公开内容代理")
        let button = app.buttons["testProxy"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        XCTAssertTrue(button.label.contains("测试公开时间表"))
        XCTAssertTrue(button.isEnabled)
        let custom = app.switches["proxyEnabled"].firstMatch
        XCTAssertTrue(custom.waitForExistence(timeout: 8))
        custom.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let host = app.textFields["proxyHost"].firstMatch
        XCTAssertTrue(host.waitForExistence(timeout: 8))
        XCTAssertFalse(button.isEnabled)
        XCTAssertFalse(app.buttons["saveProxy"].firstMatch.isEnabled)
        capture("PublicProxy")
        host.tap()
        host.typeText("proxy.example.org")
        let port = app.textFields["proxyPort"].firstMatch
        port.tap()
        port.typeText("8443")
        XCTAssertTrue(button.isEnabled)
        XCTAssertTrue(app.buttons["saveProxy"].firstMatch.isEnabled)
        tap(app.navigationBars.buttons.element(boundBy: 0), "取消填写")
        let row = app.buttons["catalogProxy"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue((row.label + String(describing: row.value)).contains("跟随系统"))
        capture("Network")
        tap(app.buttons["networkDiagnostics"].firstMatch, "网络诊断")
        let acceleration = app.buttons["diagnostic-bolt"].firstMatch
        XCTAssertTrue(acceleration.waitForExistence(timeout: 5))
        XCTAssertTrue(acceleration.isEnabled)
        tap(app.buttons["diagnostic-play.rectangle"].firstMatch, "查看播放阶段")
        XCTAssertTrue(app.staticTexts["暂无播放记录。请先打开一集视频。"].firstMatch.waitForExistence(timeout: 5))
        // In the shorter iPad sheet the empty-state row can push the report
        // section outside the Form's materialized rows.
        let preview = app.buttons["previewNetworkReport"].firstMatch
        if !preview.exists { app.swipeUp() }
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertFalse(preview.isEnabled)
    }

    private func catalogWindow(_ key: String, _ args: [String] = []) -> XCUIApplication {
        let app = launch(["-TestRunId", key, "-fixtureCatalog"] + args)
        tap(app.buttons["settings"].firstMatch, "设置", timeout: 22)
        tap(app.buttons["settingsRules"].firstMatch, "规则管理", timeout: 12)
        tap(app.buttons["catalog"].firstMatch, "规则仓库", timeout: 12)
        return app
    }

    func testStandbyNetworkChoiceIsOptionalAndSurvivesRelaunch() {
        let key = UUID().uuidString
        func openRules() -> XCUIApplication {
            let app = launch(["-TestRunId", key, "-fixtureSources", "-fixtureCatalog", "-fixtureHomeRotation"])
            tap(app.buttons["settings"].firstMatch, "设置", timeout: 20)
            tap(app.buttons["settingsRules"].firstMatch, "视频源规则")
            return app
        }
        func check(_ app: XCUIApplication, _ expected: String) -> XCUIElement {
            let row = app.descendants(matching: .any)["sourceStandbyPolicy"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            XCTAssertTrue((row.label + (row.value as? String ?? "")).contains(expected))
            return row
        }
        let app = openRules()
        let policy = check(app, "仅非计费网络")
        let disclosure = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "提前准备会额外消耗流量"))
            .firstMatch
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        XCTAssertTrue(disclosure.isHittable)
        capture("StandbySettings")
        policy.tap()
        tap(app.buttons["允许蜂窝网络"].firstMatch, "允许蜂窝网络")
        _ = check(app, "允许蜂窝网络")
        app.terminate()
        let restored = openRules()
        defer { restored.terminate() }
        let saved = check(restored, "允许蜂窝网络")
        let automatic = restored.switches["automaticSourceMatching"].firstMatch
        XCTAssertTrue(automatic.waitForExistence(timeout: 5))
        automatic.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.5)).tap()
        XCTAssertTrue(saved.waitForNonExistence(timeout: 5))
        automatic.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.5)).tap()
        _ = check(restored, "允许蜂窝网络")
    }

    func testCatalogOneTapBulkRetryAndUpdates() {
        let key = UUID().uuidString
        let app = catalogWindow(key)
        let install = app.buttons["catalogInstallAll"].firstMatch
        XCTAssertTrue(install.waitForExistence(timeout: 12))
        capture("CatalogQuick")
        tap(app.buttons["catalogInfo-澄海"].firstMatch, "规则详情")
        XCTAssertTrue(app.buttons["catalogLab"].firstMatch.waitForExistence(timeout: 9))
        XCTAssertTrue(app.staticTexts["sample-0.example.org"].firstMatch.exists)
        tap(app.navigationBars.buttons.element(boundBy: 0), "返回仓库")
        tap(app.buttons["catalogApply-澄海"].firstMatch, "行内安装")
        tap(app.alerts.buttons["确认安装"].firstMatch, "确认单条来源")
        XCTAssertTrue(app.staticTexts["installed-澄海"].firstMatch.waitForExistence(timeout: 10))
        tap(install, "安装其余规则")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 8))
        capture("CatalogConsent")
        tap(app.alerts.buttons["确认安装"].firstMatch, "确认来源")
        let retry = app.buttons["catalogRetry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 22))
        capture("CatalogResult")
        tap(retry, "重试失败项")
        tap(app.alerts.buttons["确认重试"].firstMatch, "确认重试来源")
        let complete = app.descendants(matching: .any).matching(identifier: "catalogComplete").firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 9))
        XCTAssertFalse(install.exists)
        app.terminate()

        let updated = catalogWindow(key, ["-fixtureCatalog2"])
        tap(updated.buttons["catalogApply-映川"].firstMatch, "行内更新", timeout: 12)
        tap(updated.alerts.buttons["确认更新"].firstMatch, "确认单条更新")
        XCTAssertTrue(updated.staticTexts["installed-映川"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(updated.buttons["catalogApply-映川"].firstMatch.exists)
        tap(updated.buttons["catalogUpdateAll"].firstMatch, "更新全部", timeout: 12)
        tap(updated.alerts.buttons["确认更新"].firstMatch, "确认更新")
        let paused = updated.descendants(matching: .any).matching(identifier: "catalogPaused").firstMatch
        XCTAssertTrue(paused.waitForExistence(timeout: 12))
        XCTAssertTrue(updated.staticTexts["installed-澄海"].firstMatch.exists)
        XCTAssertTrue(updated.staticTexts["installed-映川"].firstMatch.exists)
        capture("CatalogPaused")
    }

    func testCancelCatalogInstall() {
        let app = catalogWindow(UUID().uuidString, ["-fixtureCatalogSlow"])
        tap(app.buttons["catalogInstallAll"].firstMatch, "安装全部")
        tap(app.alerts.buttons["确认安装"].firstMatch, "确认安装")
        let cancel = app.buttons["cancelCatalog"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        capture("CatalogProgress", after: 0.1)
        cancel.tap()
        XCTAssertTrue(app.staticTexts["已取消，保留已安装的规则"].firstMatch.waitForExistence(timeout: 9))
        XCTAssertTrue(app.buttons["catalogApply-澄海"].firstMatch.isEnabled)
        XCTAssertFalse(app.staticTexts["installed-澄海"].firstMatch.exists)
    }

    func testRuleEditorAndRollback() {
        let app = launch(["-TestRunId", UUID().uuidString])
        tap(app.buttons["settings"].firstMatch, "设置", timeout: 20)
        tap(app.buttons["settingsRules"].firstMatch, "规则管理")
        tap(app.buttons["exampleRule"].firstMatch, "离线示例")
        let check = app.buttons["checkOrSaveRule"].firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 10))
        capture("RuleForm")
        tap(app.segmentedControls.buttons["JSON"].firstMatch, "JSON 视图")
        XCTAssertTrue(app.textViews["ruleJSON"].firstMatch.waitForExistence(timeout: 6))
        capture("RuleJSON")
        tap(check, "检查")
        tap(app.buttons["lab-本地练习"].firstMatch, "离线测试")
        tap(app.buttons["runRuleLab"].firstMatch, "运行测试")
        let summary = app.staticTexts["ruleLabSummary"].firstMatch
        if !summary.waitForExistence(timeout: 2) || !summary.isHittable { app.swipeUp() }
        XCTAssertTrue(summary.waitForExistence(timeout: 7))
        XCTAssertTrue(summary.label.contains("2 条线路"))
        capture("RuleLab")
        tap(app.navigationBars.buttons.element(boundBy: 0), "返回")
        tap(check, "保存")
        tap(app.buttons["rule-本地练习"].firstMatch, "打开规则")
        tap(app.buttons["editRule"].firstMatch, "编辑规则")
        let version = app.descendants(matching: .any).matching(identifier: "ruleField-version").firstMatch
        tap(version, "版本号")
        version.typeText("2")
        tap(check, "检查变更")
        tap(check, "保存新版")
        tap(app.buttons["rollbackRule"].firstMatch, "恢复旧版本")
        tap(app.buttons["恢复"].firstMatch, "确认恢复")
        XCTAssertTrue(app.staticTexts["本地练习  v1.0"].firstMatch.waitForExistence(timeout: 6))
        capture("RuleInfo")
    }

    func testShortcutColdLaunchAndResume() throws {
        let id = UUID().uuidString
        let app = launch([
            "-fixtureLibrary", "-TestRunId", id, "-TestIntent", "local", "-catalog.online.v1", "NO",
            "-skipSeconds", "10",
        ])
        let open = app.buttons["打开文件或网址"].firstMatch
        tap(open, "本地媒体快捷指令", timeout: 18)
        tap(app.buttons["fixtureLibrary"].firstMatch, "导入两集")
        let play = app.buttons["playPause"].firstMatch
        // Exercise fading controls from the start of the clip. After a cold
        // resume, waiting for them to fade can let autoplay reach episode 2.
        let surface = app.descendants(matching: .any)["videoGestures"].firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 16))
        XCTAssertTrue(play.waitForNonExistence(timeout: 7), "自动播放时控制栏应隐藏")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(play.waitForExistence(timeout: 8), "轻点画面后应重新显示播放控制栏")
        app.pauseAutoplayingVideo(timeout: 8)
        let timeline = app.sliders["timeline"].firstMatch
        XCTAssertTrue(timeline.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        // The clock truncates fractional seconds. Step back past zero to clamp
        // at the start, then use two ten-second jumps for this 40-second clip.
        let rewindCount = try app.elapsedPlaybackSeconds() / 10 + 1
        let backward = app.buttons["backward"].firstMatch
        for _ in 0..<rewindCount { backward.tap() }
        XCTAssertEqual(try app.elapsedPlaybackSeconds(), 0, "定位中点前应回到片头")
        let forward = app.buttons["forward"].firstMatch
        forward.tap()
        forward.tap()
        let saved = try app.elapsedPlaybackSeconds()
        XCTAssertEqual(saved, 20, accuracy: 3, "旧进度应位于样片中点")
        tap(app.buttons["closePlayer"].firstMatch, "关闭播放器")
        XCTAssertTrue(open.waitForExistence(timeout: 8))
        app.terminate()
        app.launchArguments = [
            "-UITesting", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-TestRunId", id,
            "-TestIntent", "resume", "-autoNext", "NO", "-catalog.online.v1", "NO",
        ]
        app.launch()
        // Pause before querying the fading clock. A slow snapshot can outlast the rest of the clip.
        XCTAssertTrue(surface.waitForExistence(timeout: 18))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        XCTAssertTrue(play.wait(for: \.label, toEqual: "播放", timeout: 10), "快捷续播后应能立即暂停")
        let chapter = app.staticTexts["playingChapter"].firstMatch.label
        XCTAssertTrue(chapter.contains("第 1 集"), "快捷续播实际集名为 \(chapter)")
        let resumed = try XCTUnwrap(
            (play.value as? String).flatMap(playbackSeconds), "未取得定位完成并出画后的首次播放位置")
        let paused = try app.elapsedPlaybackSeconds()
        print("快捷续播 \(chapter)，关闭前 \(saved) 秒，首次出画 \(resumed) 秒，暂停后 \(paused) 秒")
        XCTAssertGreaterThanOrEqual(resumed, 12)
        XCTAssertEqual(resumed, saved, accuracy: 8, "首次出画位置应接近关闭前进度")
        XCTAssertGreaterThanOrEqual(paused, resumed, "自动播放至暂停时进度不应倒退")
        let remaining = try XCTUnwrap(
            (app.staticTexts["剩余时间"].firstMatch.value as? String).flatMap(playbackSeconds))
        XCTAssertGreaterThan(remaining, 0, "不能把自然播到片尾当成暂停成功")
        tap(app.buttons["closePlayer"].firstMatch, "关闭播放器")
    }

    func testTabletQuickAccess() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad 侧栏专项")
        let app = launch(["-TestRunId", UUID().uuidString])
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["openMedia"].firstMatch.waitForExistence(timeout: 22))
        let storage = app.buttons["sidebarStorage"].firstMatch
        if !storage.exists {
            let sidebar = app.buttons["显示边栏"].firstMatch
            if sidebar.exists { sidebar.tap() }
        }
        tap(storage, "侧栏本地媒体")
        XCTAssertTrue(app.buttons["打开文件或网址"].firstMatch.waitForExistence(timeout: 12))
        capture("Sidebar")
        tap(app.buttons["sidebarHistory"].firstMatch, "侧栏历史")
        XCTAssertTrue(app.staticTexts["暂无观看历史"].firstMatch.waitForExistence(timeout: 10))
        for _ in 0..<2 {
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(app.staticTexts["暂无观看历史"].firstMatch.waitForExistence(timeout: 8))
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(storage.waitForExistence(timeout: 8))
        }
    }

    func testOpenDocument() {
        let app = launch(["-fixtureOpenDocument", "-TestRunId", UUID().uuidString])
        let field = app.textFields["incomingName"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 24))
        XCTAssertEqual(field.value as? String, "Dusk")
        capture("ImportVideo")
        tap(app.buttons["importOnly"].firstMatch, "仅导入")
        let movie = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'localFile--'")).firstMatch
        XCTAssertTrue(movie.waitForExistence(timeout: 14))
        XCTAssertFalse(app.buttons["playPause"].firstMatch.exists)
        capture("MediaStorage")
        movie.tap()
        tap(app.buttons["closePlayer"].firstMatch, "关闭播放器", timeout: 14)
    }

    func testReminderWithoutPermissionPrompt() {
        let app = launch(["-TestRunId", UUID().uuidString])
        XCTAssertTrue(app.buttons["heroPlay"].firstMatch.waitForExistence(timeout: 28))
        tab(app, "时间表")
        tap(app.buttons["scheduleReminders"].firstMatch, "放送提醒")
        XCTAssertTrue(app.staticTexts["还没有放送提醒"].firstMatch.waitForExistence(timeout: 6))
        tap(app.buttons["closeSheet"].firstMatch, "关闭")
        let poster = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'poster-'")).firstMatch
        tap(poster, "放送时间表海报", timeout: 18)
        tap(app.buttons["detailMore"].firstMatch, "作品菜单")
        tap(app.buttons["放送提醒"].firstMatch, "设置提醒")
        XCTAssertTrue(app.buttons["saveReminder"].firstMatch.waitForExistence(timeout: 8))
        capture("Reminder")
        XCTAssertEqual(app.alerts.count, 0)
        tap(app.buttons["closeSheet"].firstMatch, "暂不保存")
        XCTAssertTrue(app.buttons["playPrimary"].firstMatch.waitForExistence(timeout: 6))
    }

    func testScreenshotSearchEntry() {
        let app = launch()
        XCTAssertTrue(app.buttons["settings"].firstMatch.waitForExistence(timeout: 20))
        tab(app, "搜索")
        tap(app.buttons["searchImage"].firstMatch, "以图搜番")
        XCTAssertTrue(app.buttons["scenePhotos"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["sceneFiles"].firstMatch.exists)
        XCTAssertFalse(app.buttons["sceneUpload"].firstMatch.exists)
        capture("ImageSearch")
        tap(app.buttons["closeSheet"].firstMatch, "关闭")
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 6))
    }

    func testSearchAndDetail() {
        let app = launch()
        searchAndDetail(app)
    }

    func testLocalLibrarySearch() {
        let app = launch(["-fixtureLibrary", "-TestRunId", UUID().uuidString])
        tap(app.buttons["openMedia"].firstMatch, "打开视频", timeout: 24)
        tap(app.buttons["fixtureLibrary"].firstMatch, "导入本地测试片")
        app.pauseAutoplayingVideo(timeout: 16)
        tap(app.buttons["closePlayer"].firstMatch, "关闭播放器", timeout: 16)
        tab(app, "搜索")
        let query = app.searchFields.firstMatch
        tap(app.buttons["我的媒体库"].firstMatch, "选择本机搜索")
        tap(query, "输入本地文件名")
        query.typeText("Dusk\n")
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'poster--'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertTrue(result.label.contains("暮色湖畔"))
        capture("LocalSearch")
        tap(app.buttons["在线番剧"].firstMatch, "切回在线搜索")
        XCTAssertTrue(result.waitForNonExistence(timeout: 6))
        XCTAssertNotEqual(app.searchFields.firstMatch.value as? String, "Dusk")
        tap(app.buttons["我的媒体库"].firstMatch, "恢复本机搜索")
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        XCTAssertTrue(
            app.searchFields.matching(NSPredicate(format: "value == %@", "Dusk")).firstMatch.waitForExistence(
                timeout: 6))
        capture("LocalSearchRestored", after: 0.1)
        tap(result, "媒体库内匹配项")
        XCTAssertTrue(app.buttons["episode-1"].firstMatch.waitForExistence(timeout: 10))
    }

    func testDarkAppearance() {
        let app = launch(["-appearance", "dark", "-TestRunId", UUID().uuidString])
        XCTAssertTrue(app.buttons["heroPlay"].firstMatch.waitForExistence(timeout: 25))
        capture("HomeDark", after: 3.4)
        searchAndDetail(app, dark: true)
    }

    func testPrivatePlaybackPreferencePersistsOnRelaunch() {
        let id = UUID().uuidString
        let app = launch(["-TestRunId", id])
        func setting() -> XCUIElement {
            tap(app.buttons["settings"].firstMatch, "设置", timeout: 24)
            tap(app.buttons["settingsPlayer"].firstMatch, "播放设置")
            let privacy = app.switches["showPlaybackInfo"].firstMatch
            for _ in 0..<5 {
                if privacy.exists && privacy.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(privacy.isHittable)
            return privacy
        }
        let first = setting()
        XCTAssertEqual(first.value as? String, "1")
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(first.value as? String, "0")
        capture("PrivatePlayback")
        app.terminate()
        app.launch()
        XCTAssertEqual(setting().value as? String, "0")
    }

    func testTrackLanguagePreferences() {
        let app = launch([
            "-TestRunId", UUID().uuidString, "-preferredAudio", "ja", "-preferredSubtitles", "zh-Hans",
        ])
        tap(app.buttons["settings"].firstMatch, "设置", timeout: 24)
        tap(app.buttons["settingsPlayer"].firstMatch, "播放设置")
        let sound = app.buttons["preferredAudio"].firstMatch
        let words = app.buttons["preferredSubtitles"].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 9))
        capture("LanguagePreferences")
        // SwiftUI's native menu can expose the selected text in its combined label on iPad.
        for (button, title, choice) in [(sound, "音轨", "日语"), (words, "内嵌字幕", "简体中文")] {
            let spoken = button.label + " " + (button.value as? String ?? "")
            print("Accessible preference \(button.identifier) — \(spoken)")
            XCTAssertTrue(spoken.contains(title) && spoken.contains(choice), spoken)
        }
        tap(words, "字幕首选语言")
        XCTAssertTrue(app.buttons["关闭"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["繁體中文"].firstMatch.exists)
    }

    private func searchAndDetail(_ app: XCUIApplication, dark: Bool = false) {
        let suffix = dark ? "Dark" : ""
        XCTAssertTrue(app.buttons["settings"].firstMatch.waitForExistence(timeout: 15))
        if app.frame.width > 680 { XCUIDevice.shared.orientation = .landscapeLeft }
        tab(app, "搜索")
        capture("SearchLanding" + suffix, after: 1.2)
        let search = app.searchFields.firstMatch
        tap(search, "搜索框")
        search.typeText("Frieren\n")
        let show = app.buttons["poster-400602"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 20))
        capture("Search" + suffix, after: 2)
        show.tap()
        let primary = app.buttons["playPrimary"].firstMatch
        XCTAssertTrue(primary.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["episode-1"].firstMatch.waitForExistence(timeout: 20))
        capture("Detail" + suffix, after: 7)
        let layout = app.buttons["episodeLayout"].firstMatch
        tap(layout, "网格选集")
        XCTAssertTrue(app.buttons["episode-28"].firstMatch.waitForExistence(timeout: 6))
        capture("EpisodeGrid" + suffix)
        tap(layout, "列表选集")
        if dark {
            app.swipeUp()
            capture("EpisodesDark")
            return
        }
        let favorite = app.buttons["detailFavorite"].firstMatch
        let alreadyFavorite = favorite.label == "取消喜爱"
        if !alreadyFavorite { tap(favorite, "喜爱") }
        primary.tap()
        XCTAssertTrue(app.buttons["linkOwnMedia"].firstMatch.waitForExistence(timeout: 10))
        capture("Sources")
        tap(app.buttons["closeSheet"].firstMatch, "关闭视频源")
        app.swipeUp()
        capture("Episodes")
        tab(app, "媒体库")
        XCTAssertTrue(app.buttons["poster-400602"].firstMatch.waitForExistence(timeout: 10))
        capture("LibraryFavorite")
        app.buttons["poster-400602"].firstMatch.tap()
        if !alreadyFavorite { tap(favorite, "恢复初始收藏") }
    }

    func testScheduleAndSavedSourceLocateDifferentPages() {
        let app = launch([
            "-fixtureSources", "-fixtureHomeRotation", "-fixtureEpisodeSchedule", "-TestRunId", UUID().uuidString,
            "-episodeGrid", "NO", "-automaticSourceMatching", "NO",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL",
        ])
        defer { app.terminate() }
        func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }

        let today = button("episodeLatestSchedule")
        let listed = button("locateListedEpisode")
        XCTAssertTrue(today.waitForExistence(timeout: 8))
        XCTAssertTrue(today.label.contains("37、37.5"))
        XCTAssertTrue(button("playPrimary").label.contains("第 15 集（本季第 3 集）"))
        XCTAssertTrue(button("sourceMenu").label.contains("回归 · 本机样片"))
        XCTAssertFalse(button("episode-25").exists)
        XCTAssertFalse(listed.exists)
        capture("M12-Phone-Detail", after: 0)

        tap(button("checkSavedSource"), "检查上次来源")
        XCTAssertTrue(listed.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["savedSourceCurrent"].firstMatch.label.contains("第 15 集（本季第 3 集）未确认列出"))
        XCTAssertTrue(listed.label.contains("第 61 集（本季第 49 集）"))
        tap(today, "今日排期")
        XCTAssertTrue(button("episode-25").isHittable)
        XCTAssertTrue(button("episode-25").label.contains("第 37 集"))
        capture("M12-Phone-Located", after: 0)

        tap(listed, "来源列出的分集")
        XCTAssertTrue(button("episode-49").isHittable)
        XCTAssertFalse(button("playPause").exists)
    }

    func testFindDialogueReturnsToPausedVideo() throws {
        let app = launch(["-fixtureOverlays", "-TestRunId", UUID().uuidString])
        tap(app.buttons["openMedia"].firstMatch, "打开视频", timeout: 20)
        tap(app.buttons["sampleMovie"].firstMatch, "测试片")
        let play = app.buttons["playPause"].firstMatch
        let caption = app.staticTexts["externalCaption"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        XCTAssertTrue(play.wait(for: \.label, toEqual: "暂停", timeout: 6))
        play.tap()
        XCTAssertTrue(caption.waitForExistence(timeout: 6))
        XCTAssertTrue(caption.label.contains("湖面"))
        tap(app.buttons["playerSubtitles"].firstMatch, "字幕与弹幕")
        tap(app.buttons["findDialogue"].firstMatch, "查找台词")
        let lake = app.buttons["dialogueLine-0"].firstMatch
        XCTAssertTrue(lake.waitForExistence(timeout: 6))
        let field = app.searchFields.firstMatch
        tap(field, "输入台词")
        field.typeText("hills\n")
        XCTAssertTrue(lake.waitForNonExistence(timeout: 6))
        let hills = app.buttons["dialogueLine-1"].firstMatch
        XCTAssertTrue(hills.waitForExistence(timeout: 6))
        XCTAssertTrue(hills.label.contains("远山") && hills.label.contains("0:11"))
        hills.tap()
        XCTAssertTrue(hills.waitForNonExistence(timeout: 6))
        XCTAssertTrue(play.wait(for: \.label, toEqual: "播放", timeout: 6))
        XCTAssertTrue(caption.waitForExistence(timeout: 6))
        XCTAssertTrue(caption.label.contains("远山"))
        XCTAssertEqual(try app.elapsedPlaybackSeconds(), 11)
    }

    func testPlayerGesturesAndTimedText() throws {
        let app = launch(["-fixtureOverlays", "-showBulletDistribution", "YES", "-TestRunId", UUID().uuidString])
        tap(app.buttons["openMedia"].firstMatch, "打开视频", timeout: 20)
        tap(app.buttons["sampleMovie"].firstMatch, "测试片")
        let play = app.buttons["playPause"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        let first = app.staticTexts["externalCaption"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        if play.label == "暂停" { play.tap() }
        XCTAssertTrue(first.label.contains("湖面"))
        XCTAssertEqual(play.label, "播放")
        capture("TimedText")
        let timeline = app.sliders["timeline"].firstMatch
        timeline.adjust(toNormalizedSliderPosition: 0.5)
        XCTAssertEqual(try app.elapsedPlaybackSeconds(), 20, accuracy: 2)
        XCTAssertEqual(play.label, "播放")
        // Normalize the starting point so a slower device cannot cross the 11 second cue
        // boundary again after the ten-second rewind.
        timeline.adjust(toNormalizedSliderPosition: 0)
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.5))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
        left.press(forDuration: 0.05, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.55)
        let second = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '远山'")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 6))
        XCTAssertEqual(play.label, "播放")
        left.doubleTap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS '湖面映着'")).firstMatch.waitForExistence(
                timeout: 6))
        tap(app.buttons["playerSubtitles"].firstMatch, "字幕和弹幕")
        capture("TimedTextPanel")
        let importMenu = app.buttons["import-subtitle"].firstMatch
        if !importMenu.isHittable { app.swipeUp() }
        tap(importMenu, "字幕来源")
        tap(app.buttons["remote-subtitle"].firstMatch, "从网址读取")
        let input = app.textFields["trackURL"].firstMatch
        tap(input, "字幕网址")
        input.typeText("invalid")
        tap(app.buttons["readTrackURL"].firstMatch, "检查字幕网址")
        let invalid = app.staticTexts["trackURLError"].firstMatch
        XCTAssertTrue(invalid.waitForExistence(timeout: 5))
        XCTAssertTrue(invalid.label.contains("HTTPS"))
        XCTAssertEqual(input.value as? String, "invalid")
        capture("TrackAddressError")
        input.tap()
        input.typeText(".")
        XCTAssertTrue(invalid.waitForNonExistence(timeout: 5))
        tap(app.buttons["closeSheet"].firstMatch, "取消字幕网址")
        XCTAssertTrue(first.waitForExistence(timeout: 6) || importMenu.exists)
        tap(app.buttons["closeSheet"].firstMatch, "关闭字幕")
        tap(app.buttons["playerOptions"].firstMatch, "播放选项")
        let lock = app.buttons["lockControls"].firstMatch
        if !lock.exists || !lock.isHittable { app.swipeUp() }
        tap(lock, "锁定控制")
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.tap()
        let unlock = app.buttons["unlockControls"].firstMatch
        XCTAssertTrue(unlock.waitForExistence(timeout: 6))
        XCTAssertFalse(play.exists)
        unlock.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        let up = app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.15))
        up.press(forDuration: 0.05, thenDragTo: center)
        XCTAssertTrue(app.buttons["openMedia"].firstMatch.waitForExistence(timeout: 8))
    }

    func testPlayer() throws {
        let app = launch()
        tap(app.buttons["openMedia"].firstMatch, "打开视频", timeout: 20)
        capture("Open")
        tap(app.buttons["sampleMovie"].firstMatch, "播放测试片")
        let play = app.buttons["playPause"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1.1)
        play.tap()
        XCTAssertTrue(play.wait(for: \.label, toEqual: "播放", timeout: 5))
        XCTAssertTrue(app.sliders["timeline"].firstMatch.isEnabled)
        let paused = try app.elapsedPlaybackSeconds()
        capture("Player")
        XCUIDevice.shared.orientation = .landscapeLeft
        capture("PlayerLandscape", after: 1.1)
        XCTAssertEqual(try app.elapsedPlaybackSeconds(), paused)
        tap(app.buttons["forward"].firstMatch, "快进")
        XCTAssertGreaterThan(try app.elapsedPlaybackSeconds(), paused)
        tap(app.buttons["backward"].firstMatch, "快退")
        XCTAssertEqual(try app.elapsedPlaybackSeconds(), paused, accuracy: 1)
        app.sliders["timeline"].firstMatch.adjust(toNormalizedSliderPosition: 0.55)
        XCTAssertEqual(try app.elapsedPlaybackSeconds(), 22, accuracy: 2)
        tap(app.buttons["playerOptions"].firstMatch, "播放选项")
        capture("PlayerOptions")
        #if targetEnvironment(simulator)
        XCTAssertFalse(app.switches["resolutionEnhancement"].firstMatch.exists)
        #endif
        tap(app.buttons["closeSheet"].firstMatch, "关闭播放选项")
        tap(app.buttons["closePlayer"].firstMatch, "退出播放")
        XCTAssertTrue(app.buttons["openMedia"].firstMatch.waitForExistence(timeout: 10))
    }

    private func openStorage(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["settings"].firstMatch.waitForExistence(timeout: 15))
        tab(app, "媒体库")
        tap(app.buttons["storage"].firstMatch, "本地媒体")
    }

    private func requireFixture() async throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:18374/ready"))
        let client = URLSession(configuration: .ephemeral)
        let info = try? await client.data(for: URLRequest(url: url, timeoutInterval: 2))
        try XCTSkipUnless(info?.0 == Data("kazumi-local-v1".utf8), "先运行 Scripts/OfflineFixture.py 以启用离线下载测试。")
    }

    // This fixture is a full-colour sunset. A moving time label is not
    // evidence that the replacement AVPlayerLayer actually displays video.
    private func checkSunsetFrame(_ name: String) throws {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let image = try XCTUnwrap(shot.image.cgImage)
        let size = 40
        let bitmap = try XCTUnwrap(
            CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        let pixels = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
        var colourful = 0
        for y in 17...22 {
            for x in 4...35 {
                let offset = (y * size + x) * 4
                let red = Int(pixels[offset]), blue = Int(pixels[offset + 2])
                if max(red, blue) > 70 && abs(red - blue) > 24 { colourful += 1 }
            }
        }
        withExtendedLifetime(bitmap) {}
        print(name, "有效画面取样", colourful, "/ 192")
        XCTAssertGreaterThan(colourful, 48, "播放进度已推进，但未显示样片画面")
    }

    func testAutomaticRecoveryDisplaysNewRoadAndResumesVideo() async throws {
        try await requireFixture()
        let app = launch([
            "-fixtureSources", "-fixtureAdaptivePlayback", "-fixtureHomeRotation", "-TestRunId", UUID().uuidString,
        ])
        defer { app.terminate() }
        tap(app.buttons["startAdaptivePlayback"].firstMatch, "开始换线测试", timeout: 20)
        let play = app.buttons["playPause"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        XCTAssertTrue(play.waitForNonExistence(timeout: 12))
        try checkSunsetFrame("AutomaticSourceInitial")
        XCTAssertTrue(play.waitForExistence(timeout: 25))
        let clock = app.staticTexts["elapsedTime"].firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout: 3))
        let position = try app.elapsedPlaybackSeconds()
        XCTAssertGreaterThanOrEqual(position, 7)
        XCTAssertLessThan(position, 15)
        XCTAssertTrue(app.staticTexts["playingChapter"].firstMatch.label.contains("第 2 集"))
        XCTAssertEqual(play.label, "暂停")
        try await Task.sleep(for: .milliseconds(1150))
        // Pause via the video surface so the controls stay visible during inspection.
        app.pauseAutoplayingVideo()
        let advanced = try app.elapsedPlaybackSeconds()
        XCTAssertGreaterThan(advanced, position)
        try checkSunsetFrame("AutomaticSourceFrame")
        tap(app.buttons["playerOptions"].firstMatch, "切换后的来源")
        let source = app.descendants(matching: .any)["currentSource"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 6))
        XCTAssertTrue((source.label + (source.value as? String ?? "")).contains("线路 2"))
        let rate = app.staticTexts["sourcePerformance"].firstMatch
        XCTAssertTrue(rate.waitForExistence(timeout: 5))
        XCTAssertTrue(rate.label.contains("Mbps"))
        capture("AutomaticSourceRecovery")
    }

    func testStalledPlaybackAutomaticallyReturnsToVideo() async throws {
        try await requireFixture()
        let app = launch(["-fixtureSources", "-fixtureStalledHLS", "-TestRunId", UUID().uuidString])
        let help = app.buttons["keepWaiting"].firstMatch
        XCTAssertTrue(help.waitForExistence(timeout: 37))
        let stamp = app.staticTexts["recoveryTime"].firstMatch
        XCTAssertTrue(stamp.waitForExistence(timeout: 3))
        capture("PlaybackStall", after: 0.1)
        XCTAssertTrue(help.waitForNonExistence(timeout: 35))
        let play = app.buttons["playPause"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 12))
        let clock = app.staticTexts["elapsedTime"].firstMatch
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if clock.exists, let value = clock.value as? String,
                let seconds = value.split(separator: ":").last.flatMap({ Int($0) }), seconds > 9
            {
                break
            }
            try await Task.sleep(for: .milliseconds(140))
        }
        XCTAssertEqual(play.label, "暂停")
        play.tap()
        let value = clock.value as? String
        XCTAssertGreaterThan(Int(value?.split(separator: ":").last ?? "") ?? 0, 9)
        try checkSunsetFrame("PlaybackStallRecovered")
        tap(app.buttons["closePlayer"].firstMatch, "关闭")
    }

    func testWaitRetryAndResumeSameEpisode() throws {
        let app = launch([
            "-fixtureSources", "-fixturePlaybackRecovery", "-fixtureSlow",
            "-TestRunId", UUID().uuidString, "-resumePlayback", "YES", "-skipSeconds", "10",
        ])
        let more = app.buttons["keepWaiting"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 35))
        let resume = app.staticTexts["recoveryTime"].firstMatch
        XCTAssertTrue(resume.label.contains("0:14"))
        capture("PlayerWaiting")
        more.tap()
        XCTAssertTrue(more.waitForNonExistence(timeout: 5))
        let retry = app.buttons["retryPlayback"].firstMatch
        tap(retry, "重新连接", timeout: 21)
        XCTAssertTrue(app.staticTexts["暂时无法播放"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["changeFailedSource"].firstMatch.isHittable)
        XCTAssertTrue(resume.label.contains("0:14"))
        capture("PlayerFailure")
        retry.tap()
        let pause = app.buttons["playPause"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 15))
        let clock = app.staticTexts["elapsedTime"].firstMatch
        let deadline = Date().addingTimeInterval(12)
        while Date() < deadline {
            if clock.exists, let value = clock.value as? String,
                let seconds = value.split(separator: ":").last.flatMap({ Int($0) }), seconds >= 14
            {
                break
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTAssertEqual(pause.label, "暂停")
        pause.tap()
        let value = clock.value as? String
        XCTAssertGreaterThanOrEqual(Int(value?.split(separator: ":").last ?? "") ?? 0, 14)
        XCTAssertFalse(retry.exists)
        capture("PlayerRecovered")
        if UIDevice.current.userInterfaceIdiom == .pad {
            let recovered = try app.elapsedPlaybackSeconds()
            app.typeKey(.leftArrow, modifierFlags: [])
            XCTAssertEqual(try app.elapsedPlaybackSeconds(), recovered - 10, accuracy: 1)
            app.typeKey(.rightArrow, modifierFlags: [])
            XCTAssertEqual(try app.elapsedPlaybackSeconds(), recovered, accuracy: 1)
            XCTAssertEqual(pause.label, "播放")
        }
        tap(app.buttons["closePlayer"].firstMatch, "关闭")
    }

    func testLargePlaybackFailureKeepsCloseVisible() {
        let app = launch([
            "-fixtureSources", "-fixturePlaybackRecovery", "-TestRunId", UUID().uuidString,
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        XCTAssertTrue(app.staticTexts["暂时无法播放"].firstMatch.waitForExistence(timeout: 24))
        let close = app.buttons["closePlayer"].firstMatch
        XCTAssertTrue(close.isHittable)
        let retry = app.buttons["retryPlayback"].firstMatch
        XCTAssertTrue(retry.isHittable)
        capture("PlayerLargeFailure")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        capture("PlayerLargeFailureWide", after: 1)
        XCTAssertTrue(retry.isHittable)
        XCTAssertTrue(app.buttons["changeFailedSource"].firstMatch.isHittable)
        XCTAssertTrue(close.isHittable)
        close.tap()
    }

    func testRuleSourcePlaybackAndRoadSwitch() async throws {
        try await requireFixture()
        let app = launch(["-fixtureSources", "-TestRunId", UUID().uuidString])
        tap(app.buttons["searchAllSources"].firstMatch, "搜索多个来源", timeout: 24)
        let hit = app.buttons["暮色湖畔"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 10))
        capture("RuleResults")
        tap(hit, "选择匹配结果")
        let matched = app.buttons["playMatchedEpisode"].firstMatch
        XCTAssertTrue(matched.waitForExistence(timeout: 12))
        capture("RuleEpisodes")
        matched.tap()
        let play = app.buttons["playPause"].firstMatch
        let elapsed = app.staticTexts["elapsedTime"].firstMatch
        // The player becomes accessible before the full-screen transition finishes.
        let startDeadline = ContinuousClock.now + .seconds(16)
        var firstPosition = 0
        while ContinuousClock.now < startDeadline {
            if elapsed.exists, let value = elapsed.value as? String {
                firstPosition = playbackSeconds(value) ?? 0
                if firstPosition > 0 { break }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThan(firstPosition, 0, "第一集应在 16 秒内开始播放")
        app.pauseAutoplayingVideo(timeout: 16)
        XCTAssertEqual(play.label, "播放")
        XCTAssertGreaterThan(try app.elapsedPlaybackSeconds(), 0, "换线前第一集应已实际起播")
        let slider = app.sliders["timeline"].firstMatch
        XCTAssertTrue(slider.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        slider.adjust(toNormalizedSliderPosition: 0.50)
        let options = app.buttons["playerOptions"].firstMatch
        tap(options, "选项")
        tap(app.buttons["switchRoad"].firstMatch, "更换线路")
        tap(app.buttons["线路 2"].firstMatch, "第二条线路")
        XCTAssertTrue(slider.waitForExistence(timeout: 14))
        let deadline = Date().addingTimeInterval(12)
        while Date() < deadline, elapsed.exists,
            ((elapsed.value as? String).flatMap(playbackSeconds) ?? 0) < 12
        {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(play.label, "播放")
        XCTAssertGreaterThanOrEqual(try app.elapsedPlaybackSeconds(), 12)
        XCTAssertTrue(app.staticTexts["playingChapter"].firstMatch.label.contains("第 1 集"))
        tap(options, "查看当前线路")
        let source = app.descendants(matching: .any)["currentSource"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertTrue((source.label + (source.value as? String ?? "")).contains("线路 2"))
        capture("RuleSwitched")
        tap(app.buttons["closeSheet"].firstMatch, "关闭选项")
        tap(app.buttons["closePlayer"].firstMatch, "结束播放")
        XCTAssertTrue(app.buttons["settings"].firstMatch.waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        let surface = app.descendants(matching: .any)["videoGestures"].firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 20))
        if play.exists { _ = play.waitForNonExistence(timeout: 6) }
        if !play.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        tap(play, "暂停自动续播")
        XCTAssertGreaterThanOrEqual(try app.elapsedPlaybackSeconds(), 12)
        tap(options, "重启后核对线路")
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertTrue((source.label + (source.value as? String ?? "")).contains("线路 2"))
        tap(app.buttons["closeSheet"].firstMatch, "关闭选项")
        tap(app.buttons["closePlayer"].firstMatch, "关闭播放器")
    }

    func testSelectDownloadsFromMatchedProvider() async throws {
        try await requireFixture()
        let id = UUID().uuidString
        let app = launch(["-fixtureSources", "-fixtureDownloads", "-fixtureSelection", "-TestRunId", id])
        func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
        tap(button("searchAllSources"), "选择下载来源", timeout: 25)
        tap(button("暮色湖畔"), "选择作品")
        tap(button("playMatchedEpisode"), "选择当前线路")
        let first = button("offlineEpisode-1")
        let second = button("offlineEpisode-2")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(first.isSelected)
        XCTAssertFalse(second.isSelected)
        XCTAssertFalse(button("offlineEpisode-3").exists)
        second.tap()
        capture("DownloadChoice")
        tap(button("offlineSelectAll"), "取消全选")
        XCTAssertFalse(button("submitDownloads").isEnabled)
        tap(button("offlineSelectAll"), "选择两集")
        XCTAssertTrue(second.isSelected)
        tap(button("submitDownloads"), "下载")
        tap(button("加入下载队列"), "确认添加")
        XCTAssertTrue(button("finishDownloads").waitForExistence(timeout: 9))
        capture("DownloadAdded", after: 1.2)
        XCTAssertFalse(first.isEnabled)
        XCTAssertFalse(second.isEnabled)
        button("finishDownloads").tap()
        openStorage(app)
        let direct = button("localFile--63120-1")
        let hls = button("localFile--63120-2")
        XCTAssertTrue(direct.waitForExistence(timeout: 30))
        XCTAssertTrue(hls.waitForExistence(timeout: 45))
        capture("DownloadComplete")
        app.terminate()
        app.launchArguments = [
            "-UITesting", "-TestRunId", id, "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
        ]
        app.launch()
        openStorage(app)
        tap(hls, "从本地打开第二集")
        let play = button("playPause")
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        try await Task.sleep(for: .seconds(1.1))
        XCTAssertEqual(play.label, "暂停")
        XCTAssertTrue(app.staticTexts["playingChapter"].firstMatch.label.contains("第 2 集"))
        play.tap()
        tap(button("closePlayer"), "关闭播放")
    }

    func testPauseAndResumeOneDownloadGroup() async throws {
        try await requireFixture()
        let app = launch(["-fixtureDownloads", "-TestRunId", UUID().uuidString])
        defer {
            let cancel = app.buttons["取消下载"].firstMatch
            for _ in 0..<3 where cancel.exists { cancel.tap() }
            app.terminate()
        }
        openStorage(app)
        tap(app.buttons["fixture-downloadGroup"].firstMatch, "交错加入两部作品")
        let summary = app.staticTexts["downloadSummary--805"].firstMatch
        let pause = app.buttons["pauseDownloads--805"].firstMatch
        let resume = app.buttons["resumeDownloads--805"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertEqual(summary.label, "可暂停 2 集 · 已暂停 0 集")
        let titles = ["暮色湖畔 · 第 2 集", "暮色湖畔 · 第 1 集", "风过松林"]
        let rows = app.staticTexts.matching(NSPredicate(format: "label IN %@", titles))
        XCTAssertEqual(rows.allElementsBoundByIndex.map(\.label), titles)
        XCTAssertFalse(app.buttons["pauseDownloads--806"].firstMatch.exists)

        tap(app.buttons["暂停下载"].firstMatch, "单独暂停第 2 集")
        XCTAssertEqual(summary.label, "可暂停 1 集 · 已暂停 1 集")
        capture("M18-Phone-Downloads", after: 0)
        tap(pause, "暂停本作其余分集")
        XCTAssertEqual(summary.label, "可暂停 0 集 · 已暂停 2 集")
        XCTAssertFalse(pause.exists)
        XCTAssertEqual(app.staticTexts.matching(identifier: "transfer-paused").count, 2)
        XCTAssertTrue(app.buttons["暂停下载"].firstMatch.exists)
        tap(resume, "继续本作全部已暂停的分集")
        XCTAssertEqual(summary.label, "可暂停 2 集 · 已暂停 0 集")
        XCTAssertFalse(app.staticTexts["transfer-paused"].firstMatch.exists)
    }

    func testDownloadControl() async throws {
        try await requireFixture()
        let app = launch(["-fixtureDownloads", "-TestRunId", UUID().uuidString])
        openStorage(app)
        tap(app.buttons["fixture-Slow.mp4"].firstMatch, "低速用例")
        tap(app.buttons["暂停下载"].firstMatch, "暂停")
        XCTAssertTrue(app.staticTexts["transfer-paused"].firstMatch.waitForExistence(timeout: 5))
        capture("PausedDownload")
        tap(app.buttons["继续下载"].firstMatch, "继续")
        tap(app.buttons["取消下载"].firstMatch, "取消")
        XCTAssertTrue(app.buttons["暂停下载"].firstMatch.waitForNonExistence(timeout: 5))
        tap(app.buttons["fixture-Error.mp4"].firstMatch, "失败用例")
        XCTAssertTrue(app.staticTexts["transfer-failed"].firstMatch.waitForExistence(timeout: 15))
        tap(app.buttons["移除下载任务"].firstMatch, "移除失败任务")
        XCTAssertTrue(app.staticTexts["transfer-failed"].firstMatch.waitForNonExistence(timeout: 5))
    }

    func testManageSpaceAndKeepHistory() {
        let app = launch(["-fixtureLibrary", "-TestRunId", UUID().uuidString, "-autoNext", "NO"])
        func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
        func row(_ n: Int, local: Bool = false) -> XCUIElement {
            app.buttons.matching(
                NSPredicate(
                    format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                    local ? "localFile-" : "storageCopy-", "-\(n)")
            ).firstMatch
        }
        tap(button("openMedia"), "打开视频", timeout: 30)
        tap(button("fixtureLibrary"), "导入两集")
        let play = button("playPause")
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        let slider = app.sliders["timeline"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 12))
        Thread.sleep(forTimeInterval: 1)
        slider.adjust(toNormalizedSliderPosition: 0.89)
        XCTAssertTrue(button("playFollowing").waitForExistence(timeout: 20))
        tap(button("closePlayer"), "关闭播放")
        tab(app, "媒体库")
        tap(button("storage"), "本地媒体")
        tap(button("manageStorage"), "管理空间")
        let finished = button("selectWatched")
        XCTAssertTrue(finished.waitForExistence(timeout: 10))
        tap(button("selectEveryCopy"), "全选视频")
        XCTAssertTrue(row(1).isSelected)
        XCTAssertTrue(row(2).isSelected)
        tap(finished, "选择已看完")
        XCTAssertTrue(row(1).isSelected)
        XCTAssertFalse(row(2).isSelected)
        capture("StorageSelected")
        let remove = button("removeSelectedCopies")
        tap(remove, "移除所选")
        let confirm = app.buttons["移除副本"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        capture("StorageConfirm")
        let cancel = app.buttons["取消"].firstMatch
        if cancel.exists && cancel.isHittable {
            cancel.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20)).tap()
        }
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 8))
        XCTAssertTrue(row(1).exists && row(2).exists)
        tap(remove, "再次移除")
        tap(confirm, "移除副本")
        XCTAssertTrue(row(1).waitForNonExistence(timeout: 10))
        XCTAssertTrue(row(2).exists)
        capture("StorageResult")
        app.terminate()
        app.launch()
        XCTAssertTrue(button("openMedia").waitForExistence(timeout: 25))
        tab(app, "媒体库")
        tap(button("storage"), "检查重启后的本地媒体")
        XCTAssertTrue(row(2, local: true).waitForExistence(timeout: 10))
        XCTAssertFalse(row(1, local: true).exists)
        tap(row(2, local: true), "播放保留的视频")
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["playingChapter"].firstMatch.label.contains("第 2 集"))
    }

    func testPersonalMediaEditor() {
        let app = launch(["-fixtureLibrary", "-TestRunId", UUID().uuidString])
        tap(app.buttons["openMedia"].firstMatch, "打开视频", timeout: 20)
        tap(app.buttons["fixtureLibrary"].firstMatch, "导入两集")
        let pause = app.buttons["playPause"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 12))
        Thread.sleep(forTimeInterval: 1.0)
        pause.tap()
        app.sliders["timeline"].firstMatch.adjust(toNormalizedSliderPosition: 0.42)
        tap(app.buttons["closePlayer"].firstMatch, "关闭播放器")
        tab(app, "媒体库")
        tap(app.buttons["storage"].firstMatch, "本地媒体")
        let organize = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'organize-'")).firstMatch
        tap(organize, "整理本地媒体")
        let name = app.textFields["personalName"].firstMatch
        tap(name, "本地名称")
        tap(app.buttons["clearPersonalName"].firstMatch, "清空名称")
        name.typeText("Dusk")
        tap(app.buttons["savePersonalName"].firstMatch, "保存名称")
        let title = app.staticTexts["personalTitle"].firstMatch
        XCTAssertTrue(title.wait(for: \.label, toEqual: "Dusk", timeout: 6))
        let progress = app.staticTexts["personalProgress"].firstMatch.label
        tap(app.buttons["findPersonalMatch"].firstMatch, "匹配资料")
        let search = app.textFields["matchQuery"].firstMatch
        tap(search, "名称关键词")
        search.typeText("Frieren\n")
        tap(app.buttons["matchResult-400602"].firstMatch, "选择番剧", timeout: 30)
        let increment = app.steppers["matchStart"].firstMatch.buttons.element(boundBy: 1)
        tap(increment, "增加起始集数")
        capture("PersonalMatch")
        tap(app.buttons["applyMatch"].firstMatch, "确认匹配")
        let clear = app.buttons["clearPersonalMatch"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 25))
        XCTAssertTrue(title.label.contains("芙莉莲"))
        XCTAssertEqual(app.staticTexts["personalProgress"].firstMatch.label, progress)
        capture("PersonalEditor")
        tap(app.buttons["closeSheet"].firstMatch, "关闭整理")
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'localDetail-'")).firstMatch, "本地详情")
        XCTAssertTrue(app.buttons["episode-2"].firstMatch.waitForExistence(timeout: 8))
        let fetched = app.buttons.matching(
            NSPredicate(format: "identifier == 'episode-1' AND NOT (label CONTAINS 'Dusk.mp4')")
        ).firstMatch
        XCTAssertTrue(fetched.waitForExistence(timeout: 25), "分集资料没有替换文件名")
        capture("MatchedLocalEpisodes", after: 1.0)
        tap(app.buttons["detailMore"].firstMatch, "更多")
        tap(app.buttons["editPersonalMedia"].firstMatch, "整理")
        tap(clear, "移除匹配")
        tap(app.buttons["移除资料并还原名称"].firstMatch, "确认移除")
        XCTAssertTrue(title.wait(for: \.label, toEqual: "Dusk", timeout: 6))
        XCTAssertEqual(app.staticTexts["personalProgress"].firstMatch.label, progress)
        tap(app.buttons["closeSheet"].firstMatch, "关闭整理")
        XCTAssertTrue(app.staticTexts["detailTitle"].firstMatch.wait(for: \.label, toEqual: "Dusk", timeout: 8))
    }

    func testSetEpisodeTimingAndCancelOnce() throws {
        let app = launch([
            "-fixtureLibrary", "-TestRunId", UUID().uuidString, "-autoNext", "YES", "-skipSeconds", "10",
        ])
        func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
        func openTiming() {
            tap(button("playerOptions"), "播放选项")
            tap(button("episodeTiming"), "片头片尾")
        }
        func saveTiming() {
            tap(button("saveTiming"), "保存")
            tap(button("closeSheet"), "关闭选项")
        }
        tap(button("openMedia"), "打开视频", timeout: 20)
        tap(button("fixtureLibrary"), "导入两集")
        let play = button("playPause")
        XCTAssertTrue(play.waitForExistence(timeout: 12))
        Thread.sleep(forTimeInterval: 1)
        play.tap()
        XCTAssertEqual(play.label, "播放")
        let slider = app.sliders["timeline"].firstMatch
        slider.adjust(toNormalizedSliderPosition: 0.24)
        openTiming()
        tap(button("useCurrentIntro"), "片头结束位置")
        XCTAssertTrue(button("clearTiming").exists)
        saveTiming()
        slider.adjust(toNormalizedSliderPosition: 0.80)
        openTiming()
        XCTAssertTrue(button("clearTiming").waitForExistence(timeout: 6))
        tap(button("useCurrentOutro"), "片尾开始位置")
        capture("EpisodeTiming")
        saveTiming()
        let now = button("playNextNow")
        XCTAssertTrue(now.waitForExistence(timeout: 6))
        XCTAssertTrue(now.label.contains("第 2 集"))
        capture("NextPaused")
        // XCUITest slider deltas are approximate. Count forward on the media
        // clock from ten seconds before the position chosen by the user.
        tap(button("backward"), "后退十秒")
        XCTAssertTrue(now.waitForNonExistence(timeout: 3))
        play.tap()
        XCTAssertTrue(now.waitForExistence(timeout: 9))
        capture("NextChoice", after: 0.7)
        button("cancelUpcoming").tap()
        XCTAssertTrue(now.waitForNonExistence(timeout: 4))
        if !play.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        tap(play, "取消连播后暂停")
        XCTAssertEqual(play.label, "播放")
        slider.adjust(toNormalizedSliderPosition: 0.88)
        XCTAssertFalse(now.exists)
        tap(button("playerEpisodes"), "选集")
        tap(button("switchEpisode-2"), "选择第二集")
        Thread.sleep(forTimeInterval: 1.3)
        XCTAssertTrue(app.staticTexts["playingChapter"].firstMatch.label.contains("第 2 集"))
        play.tap()
        XCTAssertGreaterThanOrEqual(try app.elapsedPlaybackSeconds(), 5)
        tap(button("closePlayer"), "关闭播放")
    }

    func testSearchAndRestartAnEpisode() throws {
        // XCTest can return from the menu tap after the entire clip. Keep the selected item open.
        let app = launch([
            "-fixtureSources", "-fixtureEpisodeList", "-TestRunId", UUID().uuidString,
            "-autoNext", "NO", "-observeEpisodeRestart",
        ])
        app.pauseAutoplayingVideo(timeout: 30)
        tap(app.buttons["playerEpisodes"].firstMatch, "选集")
        let current = app.buttons["switchEpisode-3"].firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 10))
        XCTAssertTrue(current.isSelected)
        XCTAssertTrue(current.label.contains("归鸟"))
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        capture("EpisodeQueue")
        search.tap()
        // Finish editing before opening the context menu. Waiting for the
        // search field and the sheet to dismiss together can outlast the clip.
        search.typeText("10\n")
        let target = app.buttons["switchEpisode-10"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        XCTAssertTrue(target.label.contains("末班车"))
        XCTAssertTrue((target.value as? String)?.contains("0:19") == true)
        XCTAssertFalse(current.exists)
        capture("EpisodeFilter")
        target.press(forDuration: 1.2)
        tap(app.buttons["restartEpisode-10"].firstMatch, "从头播放")
        let changed = app.staticTexts.matching(
            NSPredicate(
                format: "identifier == %@ AND label CONTAINS %@",
                "playingChapter", "第 10 集")
        ).firstMatch
        // Opening an item publishes its chapter before the new observation has a displayed sample.
        let deadline = ProcessInfo.processInfo.systemUptime + 12
        XCTAssertTrue(changed.waitForExistence(timeout: 12))
        let pause = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND value CONTAINS %@", "playPause", ":")
        ).firstMatch
        if !pause.exists {
            XCTAssertTrue(pause.waitForExistence(timeout: max(0, deadline - ProcessInfo.processInfo.systemUptime)))
        }
        let first = try XCTUnwrap(
            (pause.value as? String).flatMap(playbackSeconds), "未取得第 10 集出画后的首次播放位置")
        XCTAssertGreaterThanOrEqual(first, 0)
        XCTAssertLessThan(first, 6, "从头播放应包含片头，不能跳到第 6 秒或续播到第 19 秒")

        let ended = app.buttons["playFollowing"].firstMatch.exists
        if !ended {
            XCTAssertEqual(pause.label, "暂停")
            pause.tap()
        }
        XCTAssertEqual(pause.label, "播放")
        let position = try app.elapsedPlaybackSeconds()
        XCTAssertGreaterThanOrEqual(position, first)
        let chapter = changed.label
        XCTAssertTrue(chapter.contains("末班车"))
        print("从头播放 \(chapter)，首次出画 \(first) 秒，\(ended ? "片尾" : "暂停") \(position) 秒")
        tap(app.buttons["closePlayer"].firstMatch, "关闭播放器")
    }

    func testLocalSeries() throws {
        let app = launch(["-fixtureLibrary", "-TestRunId", UUID().uuidString, "-catalog.online.v1", "NO"])
        tap(app.buttons["openMedia"].firstMatch, "打开视频", timeout: 20)
        tap(app.buttons["fixtureLibrary"].firstMatch, "导入两集")
        let pause = app.buttons["playPause"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 12))
        Thread.sleep(forTimeInterval: 1.2)
        pause.tap()
        app.sliders["timeline"].firstMatch.adjust(toNormalizedSliderPosition: 0.51)
        tap(app.buttons["playerEpisodes"].firstMatch, "选集")
        capture("LocalSwitcher", after: 2)
        tap(app.buttons["switchEpisode-2"].firstMatch, "第二集")
        Thread.sleep(forTimeInterval: 1.1)
        XCTAssertTrue(app.staticTexts["playingChapter"].firstMatch.label.contains("第 2 集"))
        pause.tap()
        app.sliders["timeline"].firstMatch.adjust(toNormalizedSliderPosition: 0.46)
        tap(app.buttons["closePlayer"].firstMatch, "关闭播放器")
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@", "resume-")
        let watch = app.buttons.matching(predicate).firstMatch
        XCTAssertTrue(watch.waitForExistence(timeout: 10))
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "continue-")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.press(forDuration: 1.2)
        tap(app.buttons["清除本作进度"].firstMatch, "核对清除范围")
        let scope = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "暮色湖畔", "全部分集")
        XCTAssertTrue(app.alerts.staticTexts.matching(scope).firstMatch.waitForExistence(timeout: 5))
        tap(app.alerts.buttons["取消"].firstMatch, "保留两集进度")
        card.tap()
        XCTAssertTrue(app.buttons["playPrimary"].firstMatch.waitForExistence(timeout: 8))
        app.terminate()
        app.launch()
        XCTAssertTrue(watch.waitForExistence(timeout: 15))
        XCTAssertTrue(watch.label.contains("暮色湖畔") && watch.label.contains("续看第 2 集"))
        capture("Continuing", after: 2)
        watch.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 12))
        Thread.sleep(forTimeInterval: 1.1)
        pause.tap()
        XCTAssertTrue(app.staticTexts["playingChapter"].firstMatch.label.contains("第 2 集"))
        XCTAssertGreaterThanOrEqual(try app.elapsedPlaybackSeconds(), 12)
        tap(app.buttons["closePlayer"].firstMatch, "关闭播放器")
        tab(app, "媒体库")
        tap(app.buttons["history"].firstMatch, "历史")
        let play = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'historyPlay-'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        XCTAssertTrue(play.label.contains("暮色湖畔") && play.label.contains("续看第 2 集"))
        let detail = NSPredicate(format: "identifier BEGINSWITH %@", "historyDetails-")
        tap(app.buttons.matching(detail).firstMatch, "本地详情")
        capture("LocalSeries", after: 2)
    }

    func testOfflinePlayback() async throws {
        try await requireFixture()
        let args = ["-fixtureDownloads", "-TestRunId", UUID().uuidString]
        let app = launch(args)
        openStorage(app)
        tap(app.buttons["fixture-Dusk.mp4"].firstMatch, "MP4 下载")
        let direct = app.buttons["localFile--801-1"].firstMatch
        XCTAssertTrue(direct.waitForExistence(timeout: 25))
        tap(app.buttons["fixture-Master.m3u8"].firstMatch, "HLS 下载")
        let hls = app.buttons["localFile--802-1"].firstMatch
        XCTAssertTrue(hls.waitForExistence(timeout: 40))
        capture("Offline")
        app.terminate()
        app.launch()
        openStorage(app)
        for file in [direct, hls] {
            tap(file, "本地回放")
            let play = app.buttons["playPause"].firstMatch
            XCTAssertTrue(play.waitForExistence(timeout: 15))
            try await Task.sleep(for: .seconds(1.2))
            XCTAssertEqual(play.label, "暂停")
            play.tap()
            let slider = app.sliders["timeline"].firstMatch
            XCTAssertTrue(slider.isEnabled)
            slider.adjust(toNormalizedSliderPosition: 0.45)
            capture(file == direct ? "LocalMP4" : "LocalHLS")
            tap(app.buttons["closePlayer"].firstMatch, "关闭回放")
            XCTAssertTrue(file.waitForExistence(timeout: 10))
        }
    }
}
