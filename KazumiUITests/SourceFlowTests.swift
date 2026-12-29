import XCTest

@MainActor
final class SourceFlowTests: XCTestCase {
    func testChangeOneSourceTitleKeepsRequestedEpisode() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITesting", "-fixtureSources", "-fixtureHomeRotation", "-fixtureSourceTitle",
            "-TestRunId", UUID().uuidString, "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
        ]
        app.launchInPortrait()
        defer { app.terminate() }
        func tap(_ name: String) {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), "未找到 \(name)")
            button.tap()
        }

        tap("searchAllSources")
        XCTAssertTrue(app.buttons["暮色湖畔 · 甲"].firstMatch.waitForExistence(timeout: 8))
        let missing = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", "未匹配的来源")).firstMatch
        XCTAssertTrue(missing.waitForExistence(timeout: 5))
        missing.tap()
        tap("changeSourceTitle-乙")
        tap("useOriginalSourceTitle")
        tap("cancelSourceTitle")
        tap("changeSourceTitle-乙")
        let field = app.textFields["sourceTitleField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "暮色湖畔")
        tap("useOriginalSourceTitle")
        XCTAssertEqual(field.value as? String, "Dusk")
        tap("submitSourceTitle")
        let result = app.buttons["Dusk · 乙"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["暮色湖畔 · 甲"].firstMatch.exists)
        XCTAssertTrue(app.buttons["暮色湖畔 · 丙"].firstMatch.exists)
        XCTAssertEqual(app.textFields["providerKeyword"].firstMatch.value as? String, "暮色湖畔")
        result.tap()
        let suggested = app.buttons["playMatchedEpisode"].firstMatch
        XCTAssertTrue(suggested.waitForExistence(timeout: 8))
        XCTAssertTrue(suggested.label.contains("第 7 集"))
        suggested.tap()
        let chapter = app.staticTexts["playingChapter"].firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 12))
        XCTAssertTrue(chapter.label.contains("第 7 集"))
    }

    func testChooseFirstSourceAndReturnWithoutLosingTheEpisode() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITesting", "-fixtureCatalog", "-fixtureSources", "-TestRunId", UUID().uuidString,
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
        ]
        app.launchInPortrait()
        func tap(_ name: String, timeout: Double = 10) {
            let item = app.buttons[name].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: timeout), "找不到 \(name)")
            item.tap()
        }
        func picture(_ name: String) {
            Thread.sleep(forTimeInterval: 0.7)
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        XCTAssertTrue(app.buttons["browseSourceCatalog"].firstMatch.waitForExistence(timeout: 25))
        XCTAssertTrue(app.buttons["linkOwnMedia"].firstMatch.exists)
        XCTAssertFalse(app.buttons["searchAllSources"].firstMatch.exists)
        picture("SourceSetup")
        tap("browseSourceCatalog")
        tap("catalogInstallAll")
        tap("确认安装")
        let back = app.buttons["catalogReturnToSource"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 16))
        picture("SourceInstalled")
        back.tap()
        XCTAssertTrue(app.buttons["searchAllSources"].firstMatch.waitForExistence(timeout: 10))
        picture("SourceChoices")
        tap("searchAllSources")
        let match = app.buttons["暮色湖畔"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["retrySourceSearch"].firstMatch.exists)
        picture("SourceMatches")
        tap("retrySourceSearch")
        XCTAssertTrue(match.exists)
        match.tap()
        XCTAssertTrue(app.buttons["playMatchedEpisode"].firstMatch.waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(match.waitForExistence(timeout: 7))
        match.tap()
        tap("playMatchedEpisode")
        let play = app.buttons["playPause"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 14))
        Thread.sleep(forTimeInterval: 0.9)
        if play.label == "暂停" { play.tap() }
        XCTAssertTrue(app.staticTexts["playingChapter"].firstMatch.label.contains("第 1 集"))
        tap("closePlayer")
        XCTAssertTrue(app.buttons["openMedia"].firstMatch.waitForExistence(timeout: 10))
    }
}
