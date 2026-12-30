import XCTest

@MainActor
final class HomePlaybackFlowTests: XCTestCase {
    func testSlowSourceCanBeCancelledOrChangedManually() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITesting", "-TestRunId", UUID().uuidString, "-fixtureSources", "-fixtureHomeRotation",
            "-fixtureSlowLookup", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
        ]
        app.launchInPortrait()
        defer { app.terminate() }
        func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
        let hero = button("heroPlay")
        XCTAssertTrue(hero.waitForExistence(timeout: 15))
        hero.tap()
        let cancel = button("cancelLookup")
        XCTAssertTrue(cancel.waitForExistence(timeout: 4))
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 4))
        XCTAssertFalse(button("searchAllSources").exists)
        hero.tap()
        let manual = button("chooseSourceInstead")
        XCTAssertTrue(manual.waitForExistence(timeout: 4))
        manual.tap()
        XCTAssertTrue(button("searchAllSources").waitForExistence(timeout: 8))
        XCTAssertFalse(button("playPause").exists)
    }

    private func launchFirstInstallation() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITesting", "-TestRunId", UUID().uuidString, "-fixtureSources", "-fixtureHomeRotation",
            "-fixtureCatalog", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
        ]
        app.launchInPortrait()
        return app
    }

    func testBundledInstallationKeepsOriginalEpisode() {
        let app = launchFirstInstallation()
        defer { app.terminate() }
        func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
        XCTAssertTrue(button("heroPlay").waitForExistence(timeout: 15))
        button("heroPlay").tap()
        let title = app.staticTexts["sourceShowTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let originalTitle = title.label
        XCTAssertTrue(button("browseSourceCatalog").exists)
        button("browseBundledRules").tap()
        let install = button("pickInstall-fqdm")
        XCTAssertTrue(install.waitForExistence(timeout: 5))
        let direct = button("catalogPlayAfterSetup")
        XCTAssertFalse(direct.exists)
        XCTAssertFalse(button("catalogInstallAll").exists)
        install.tap()
        XCTAssertTrue(direct.waitForExistence(timeout: 5))
        XCTAssertTrue(direct.label.contains("第 1 集"))
        XCTAssertTrue(button("pickInstall-blbl").exists)
        XCTAssertFalse(button("playPause").exists)
        button("catalogReturnToSource").tap()
        XCTAssertTrue(button("playAfterSourceSetup").waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, originalTitle)
        XCTAssertFalse(button("searchAllSources").exists)
    }

    func testFirstInstallationOffersDirectPlayback() {
        let app = launchFirstInstallation()
        defer { app.terminate() }
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 15), "未找到 \(id)")
            button.tap()
        }
        tap("heroPlay")
        let title = app.staticTexts["sourceShowTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let originalTitle = title.label
        tap("browseSourceCatalog")
        let direct = app.buttons["catalogPlayAfterSetup"].firstMatch
        XCTAssertFalse(direct.exists)
        tap("catalogInstallAll")
        tap("确认安装")
        XCTAssertTrue(direct.waitForExistence(timeout: 15))
        XCTAssertTrue(direct.label.contains("第 1 集"))
        XCTAssertTrue(app.buttons["catalogReturnToSource"].firstMatch.exists)
        XCTAssertFalse(app.buttons["playPause"].firstMatch.exists)
        direct.tap()
        XCTAssertTrue(app.buttons["playPause"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts[originalTitle].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["playingChapter"].firstMatch.label.contains("第 1 集"))
    }

    func testFirstInstallationPicksOneRuleAndReturnsToEpisode() {
        let app = launchFirstInstallation()
        defer { app.terminate() }
        func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
        XCTAssertTrue(button("heroPlay").waitForExistence(timeout: 15))
        button("heroPlay").tap()
        let title = app.staticTexts["sourceShowTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let original = title.label
        button("browseSourceCatalog").tap()
        let pick = button("catalogPickInstall")
        XCTAssertTrue(pick.waitForExistence(timeout: 8))
        pick.tap()
        let apply = button("catalogApplyPicked")
        let sample = button("catalogPick-回归 · 本机样片")
        let other = button("catalogPick-回归 · 暂不可用")
        XCTAssertTrue(apply.exists && !apply.isEnabled)
        sample.tap()
        XCTAssertTrue(sample.isSelected && !other.isSelected)
        XCTAssertTrue(apply.isEnabled && apply.label.contains("（1）"))
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "M17-Phone-Selection"
        image.lifetime = .keepAlways
        add(image)

        button("catalogReviewPicked").tap()
        XCTAssertTrue(sample.exists && !other.exists)
        apply.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let preview = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined()
        XCTAssertTrue(preview.contains("已选 1 条"))
        XCTAssertTrue(preview.contains("本机样片 v1.0") && !preview.contains("暂不可用"))
        alert.buttons["取消"].tap()
        XCTAssertTrue(sample.isSelected && apply.isEnabled)
        apply.tap()
        alert.buttons["确认安装"].tap()
        let back = button("catalogReturnToSource")
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["installed-回归 · 本机样片"].firstMatch.exists)
        XCTAssertTrue(button("catalogApply-回归 · 暂不可用").isEnabled)
        XCTAssertFalse(pick.exists)
        XCTAssertFalse(button("playPause").exists)
        back.tap()
        let play = button("playAfterSourceSetup")
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, original)
        XCTAssertTrue(play.label.contains("第 1 集"))
        XCTAssertFalse(button("searchAllSources").exists)
    }

    func testRotatePauseChangeBatchAndPlayFromTheHero() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITesting", "-TestRunId", UUID().uuidString, "-fixtureSources", "-fixtureHomeRotation",
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
        ]
        app.launchInPortrait()
        defer { app.terminate() }
        func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
        let toggle = button("toggleShowcase")
        XCTAssertTrue(toggle.waitForExistence(timeout: 20))
        let first = try XCTUnwrap(toggle.value as? String)
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value != %@", first), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 13), .completed)
        toggle.tap()
        let paused = try XCTUnwrap(toggle.value as? String)
        XCTAssertNotEqual(first, paused)
        XCTAssertTrue(toggle.label.contains("继续"))
        let today = button("poster-71307")
        XCTAssertTrue(today.isHittable)
        Thread.sleep(forTimeInterval: 8.6)
        XCTAssertEqual(toggle.value as? String, paused)
        button("rotateHome").tap()
        XCTAssertTrue(button("poster-71313").waitForExistence(timeout: 5))
        XCTAssertTrue(button("poster-71313").isHittable)
        XCTAssertNotEqual(toggle.value as? String, paused)
        XCTAssertTrue(toggle.label.contains("继续"))
        button("heroPlay").tap()
        let play = button("playPause")
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        XCTAssertFalse(button("searchAllSources").exists)
        let timeline = app.sliders["timeline"].firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: timeline)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 7), .completed)
        if play.label == "暂停" { play.tap() }
        XCTAssertTrue(app.staticTexts["playingChapter"].firstMatch.label.contains("第 1 集"))
        button("playerOptions").tap()
        XCTAssertTrue(button("switchSource").waitForExistence(timeout: 8))
        button("switchSource").tap()
        XCTAssertTrue(button("searchAllSources").waitForExistence(timeout: 8))
    }
}
