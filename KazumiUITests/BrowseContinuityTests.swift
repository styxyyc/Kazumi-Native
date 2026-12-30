import XCTest

@MainActor
final class BrowseContinuityTests: XCTestCase {
    private func start() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITesting", "-TestRunId", UUID().uuidString, "-fixtureSources", "-fixtureHomeRotation",
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
        ]
        app.launchInPortrait()
        XCTAssertTrue(app.buttons["homeCharts"].firstMatch.waitForExistence(timeout: 20))
        return app
    }

    private func reach(_ id: String, in app: XCUIApplication, steps: Int = 14) -> XCUIElement {
        let card = app.buttons[id].firstMatch
        for _ in 0..<steps {
            if card.exists && card.isHittable && card.frame.midY < app.frame.height * 0.88 { return card }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(card.isHittable, "未自动加载 \(id)")
        return card
    }

    private func checkPop(_ tile: XCUIElement, app: XCUIApplication, scroll: Bool) {
        let start = tile.frame
        let id = tile.identifier
        tile.tap()
        XCTAssertTrue(app.buttons["playPrimary"].firstMatch.waitForExistence(timeout: 6))
        if scroll { app.swipeUp() }
        Thread.sleep(forTimeInterval: 2.1)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let restored = app.buttons[id].firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 6))
        XCTAssertTrue(restored.isHittable)
        XCTAssertEqual(start.midY, restored.frame.midY, accuracy: 12)
    }

    func testShowcaseKeepsTheSelectedTitleWhileReadingDetails() throws {
        let app = start()
        let toggle = app.buttons["toggleShowcase"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        let initial = try XCTUnwrap(toggle.value as? String)
        let hero = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hero-'")).firstMatch
        XCTAssertTrue(hero.isHittable)
        let id = hero.identifier
        hero.tap()
        XCTAssertTrue(app.buttons["playPrimary"].firstMatch.waitForExistence(timeout: 8))
        app.swipeUp()
        Thread.sleep(forTimeInterval: 9)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons[id].firstMatch.isHittable)
        XCTAssertEqual(toggle.value as? String, initial)
        Thread.sleep(forTimeInterval: 3)
        XCTAssertEqual(toggle.value as? String, initial)
        let resumed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value != %@", initial), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [resumed], timeout: 9), .completed)
    }

    func testHomeAppendsAnotherMonthOfCardsAndPopsAtTheSamePoster() {
        let app = start()
        let tile = reach("poster-100037", in: app, steps: 24)
        checkPop(tile, app: app, scroll: true)
        XCTAssertFalse(app.buttons["heroPlay"].firstMatch.isHittable)
    }

    func testPopularAndAcclaimedAppendPagesBeforeTheFooter() {
        let app = start()
        for (name, id) in [("热门动画", "poster-200037"), ("高分佳作", "poster-300037")] {
            reach("section-" + name, in: app).tap()
            let tile = reach(id, in: app)
            checkPop(tile, app: app, scroll: name == "高分佳作")
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    func testChartTabsOpenDetailsAndPreserveSelection() {
        let app = start()
        app.buttons["homeCharts"].firstMatch.tap()
        for (period, code) in [("日榜", 4), ("周榜", 5), ("月榜", 2), ("年榜", 6), ("总榜", 3)] {
            let option = app.buttons[period].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
            let first = app.buttons["rank-1"].firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 6))
            XCTAssertTrue(first.label.contains("\(code)00001"), first.label)
        }
        let tile = reach("rank-17", in: app)
        checkPop(tile, app: app, scroll: true)
        XCTAssertTrue(app.buttons["总榜"].firstMatch.isSelected)
    }

    private func selectTab(_ name: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons[name].firstMatch
        if tab.exists {
            tab.tap()
        } else if app.cells[name].firstMatch.exists {
            app.cells[name].firstMatch.tap()
        } else {
            app.buttons[name].firstMatch.tap()
        }
    }

    func testSearchSecondPageSurvivesDetailScrollAndDelay() {
        let app = start()
        selectTab("搜索", in: app)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("test\n")
        XCTAssertTrue(app.buttons["poster-700001"].firstMatch.waitForExistence(timeout: 8))
        reach("加载更多", in: app).tap()
        let tile = reach("poster-700032", in: app)
        checkPop(tile, app: app, scroll: true)
        XCTAssertFalse(app.buttons["poster-700001"].firstMatch.isHittable)
    }

    func testFollowedTitleStaysInSelectedShelf() {
        let app = start()
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 6), id)
            button.tap()
        }
        selectTab("时间表", in: app)
        tap("poster-71301")
        tap("detailShelf")
        tap("在看")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap("poster-71302")
        tap("detailFavorite")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        selectTab("媒体库", in: app)
        tap("在看")
        tap("findFollowedTitle")
        let field = app.textFields["followedTitleQuery"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.typeText("71302\n")
        let clear = app.buttons["清除片名"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["poster-71302"].firstMatch.exists)
        tap("喜爱")
        tap("poster-71302")
        XCTAssertTrue(app.buttons["detailShelf"].firstMatch.waitForExistence(timeout: 6))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertEqual(field.value as? String, "71302")
        XCTAssertTrue(app.buttons["喜爱"].firstMatch.isSelected)
        XCTAssertTrue(app.staticTexts["followedTitleCount"].firstMatch.label.contains("1 部"))

        tap("在看")
        tap("清除片名")
        XCTAssertTrue(app.buttons["poster-71301"].firstMatch.waitForExistence(timeout: 6))
        tap("cancelFollowedTitle")
        XCTAssertFalse(field.exists)
        XCTAssertTrue(app.buttons["在看"].firstMatch.isSelected)
        XCTAssertFalse(app.buttons["poster-71302"].firstMatch.exists)
    }

    func testQuarterFindsWatchingShowBeyondFirstPage() {
        let app = start()
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 6), id)
            button.tap()
        }
        selectTab("时间表", in: app)
        tap("poster-71301")
        tap("detailShelf")
        tap("在看")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap("scheduleFilter")
        tap("在看")
        tap("scheduleSeason")
        let quarter = app.buttons.matching(NSPredicate(format: "label ENDSWITH '季'")).firstMatch
        XCTAssertTrue(quarter.waitForExistence(timeout: 6))
        quarter.tap()

        let more = app.buttons["scheduleMore"].firstMatch
        let watching = app.buttons["poster-71301"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 6))
        XCTAssertFalse(watching.exists)
        XCTAssertFalse(app.buttons["poster-71302"].firstMatch.exists)
        more.tap()
        XCTAssertTrue(watching.waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["scheduleFilter"].firstMatch.value as? String, "在看")
        XCTAssertFalse(more.exists)
        watching.tap()
        XCTAssertTrue(app.buttons["detailShelf"].firstMatch.waitForExistence(timeout: 6))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(watching.waitForExistence(timeout: 6))
        XCTAssertFalse(more.exists)

        tap("scheduleFilter")
        tap("全部")
        XCTAssertTrue(app.buttons["poster-71302"].firstMatch.waitForExistence(timeout: 6))
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'poster-'"))
        XCTAssertEqual(cards.allElementsBoundByIndex.map(\.identifier), ["poster-71302", "poster-71303", "poster-71301"])
    }

    func testScheduleDateDoesNotMoveWhileChangingDays() {
        let app = start()
        selectTab("时间表", in: app)
        let marker = app.buttons["broadcastDay-3"].firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 6))
        let y = marker.frame.midY
        for day in [1, 5, 3, 7] {
            let button = app.buttons["broadcastDay-\(day)"].firstMatch
            button.tap()
            XCTAssertTrue(button.isSelected)
            XCTAssertEqual(marker.frame.midY, y, accuracy: 2)
            XCTAssertTrue(app.buttons["poster-71301"].firstMatch.isHittable)
        }
    }
}
