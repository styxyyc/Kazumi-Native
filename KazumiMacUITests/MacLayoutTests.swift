import XCTest

@MainActor final class MacLayoutTests: XCTestCase {
    private func start(_ size: String = "standard", flags: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITesting", "-TestRunId", UUID().uuidString, "-MacTestWindow", size,
            "-ApplePersistenceIgnoreState", "YES",
        ] + flags
        app.launch()
        app.activate()
        let library = app.windows["library"]
        if !library.waitForExistence(timeout: 3) {
            app.activate()
            app.typeKey("1", modifierFlags: .command)
            if !library.waitForExistence(timeout: 6), app.state == .runningBackground {
                app.activate()
                app.typeKey("1", modifierFlags: .command)
            }
        }
        XCTAssertTrue(library.waitForExistence(timeout: 12))
        return app
    }

    private func item(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: name).firstMatch
    }

    private func shot(_ window: XCUIElement, _ name: String) {
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testNavigationAndLibrary() throws {
        let app = start()
        defer { app.terminate() }
        let window = app.windows["library"]
        XCTAssertEqual(window.frame.width, 1180, accuracy: 1)
        app.typeKey("3", modifierFlags: .command)
        XCTAssertTrue(item(app, "scheduleReminders").waitForExistence(timeout: 7))
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(item(app, "searchImage").waitForExistence(timeout: 7))
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(item(app, "history").waitForExistence(timeout: 6))
        XCTAssertTrue(item(app, "storage").wait(for: \.isHittable, toEqual: true, timeout: 5))
        shot(window, "Library")
        app.typeKey("1", modifierFlags: .command)
        let firstPoster = window.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'poster-'")).firstMatch
        // The public catalog is optional. Always check the native fallback as well.
        if firstPoster.waitForExistence(timeout: 15) {
            let pause = item(app, "toggleShowcase")
            if pause.exists && pause.isHittable { pause.click() }
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.76)).hover()
            shot(window, "Home")
            firstPoster.click()
            let play = item(app, "playPrimary")
            XCTAssertTrue(play.waitForExistence(timeout: 8))
            let shelf = item(app, "detailShelf")
            let source = item(app, "detailSources")
            XCTAssertTrue(shelf.isHittable && source.isHittable)
            _ = item(app, "episode-1").waitForExistence(timeout: 6)
            shot(window, "Details")
            print("Desktop controls", play.frame, shelf.frame, source.frame)
            XCTAssertGreaterThanOrEqual(shelf.frame.height, 39)
            XCTAssertGreaterThanOrEqual(source.frame.height, 39)
            XCTAssertLessThanOrEqual(play.frame.maxX, shelf.frame.minX)
            XCTAssertLessThanOrEqual(shelf.frame.maxX, source.frame.minX)
            shelf.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).click()
            let watchLater = app.menuItems["想看"]
            XCTAssertTrue(watchLater.waitForExistence(timeout: 5))
            watchLater.click()
            source.click()
            let dismiss = item(app, "closeSheet")
            XCTAssertTrue(dismiss.waitForExistence(timeout: 6))
            shot(window, "Sources")
            dismiss.click()
            XCTAssertTrue(dismiss.waitForNonExistence(timeout: 5))
            app.typeKey("[", modifierFlags: .command)
            XCTAssertTrue(play.waitForNonExistence(timeout: 6))
            XCTAssertTrue(item(app, "macRefreshHome").waitForExistence(timeout: 6))
            XCTAssertTrue(firstPoster.wait(for: \.isHittable, toEqual: true, timeout: 6))
        } else {
            XCTAssertTrue(item(app, "macAdd").isHittable)
            shot(window, "OfflineHome")
        }
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["com_apple_SwiftUI_Settings_window"]
        XCTAssertTrue(settings.waitForExistence(timeout: 7))
        XCTAssertTrue(window.exists)
        shot(settings, "Settings")
        let dark = item(app, "macAppearance-dark")
        XCTAssertTrue(dark.isHittable)
        dark.click()
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 6))
        XCTAssertTrue(window.exists)
        shot(window, "HomeDark")
        app.typeKey("2", modifierFlags: .command)
        let layout = item(app, "macCollectionLayout")
        XCTAssertTrue(layout.waitForExistence(timeout: 5))
        layout.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).click()
        XCTAssertTrue(item(app, "macNewGroup").waitForExistence(timeout: 5))
        shot(window, "Table")
        layout.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).click()
        XCTAssertTrue(item(app, "history").waitForExistence(timeout: 5))
        shot(window, "Collection")
    }

    func testMousePaging() throws {
        let app = start(flags: ["-fixtureSources", "-fixtureHomeRotation"])
        defer { app.terminate() }
        let window = app.windows["library"]
        let toggle = item(app, "toggleShowcase")
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.21)).hover()
        let original = try XCTUnwrap(toggle.value as? String)
        let next = item(app, "macFeaturedNext")
        XCTAssertTrue(next.waitForExistence(timeout: 3))
        next.click()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", original), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 4), .completed)
        item(app, "macFeaturedPrevious").click()
        let back = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", original), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 4), .completed)
        let first = window.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'poster-'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        let id = first.identifier
        let startX = first.frame.minX
        first.hover()
        let forward = item(app, "macShelfNext")
        XCTAssertTrue(forward.waitForExistence(timeout: 3))
        shot(window, "ShelfFirst")
        forward.click()
        let previous = item(app, "macShelfPrevious")
        XCTAssertTrue(previous.waitForExistence(timeout: 3))
        let pinned = window.buttons[id]
        XCTAssertFalse(pinned.exists && pinned.isHittable)
        shot(window, "ShelfNext")
        previous.click()
        XCTAssertTrue(previous.waitForNonExistence(timeout: 4))
        XCTAssertTrue(pinned.waitForExistence(timeout: 4))
        XCTAssertEqual(pinned.frame.minX, startX, accuracy: 2)
        shot(window, "ShelfBack")
    }

    func testSmallAndLargeWindows() throws {
        for (size, width) in [("narrow", 760.0), ("wide", 1600.0)] {
            let app = start(size)
            defer { app.terminate() }
            let window = app.windows["library"]
            print("Desktop", size, window.frame.size)
            XCTAssertEqual(window.frame.width, width, accuracy: 2)
            let open = item(app, "macAdd")
            XCTAssertTrue(open.waitForExistence(timeout: 8))
            XCTAssertTrue(window.frame.contains(open.frame))
            app.typeKey("f", modifierFlags: .command)
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 6))
            XCTAssertGreaterThan(field.frame.width, 80)
            XCTAssertTrue(window.frame.contains(field.frame))
            app.typeKey("3", modifierFlags: .command)
            XCTAssertTrue(item(app, "scheduleReminders").waitForExistence(timeout: 5))
            _ = window.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'poster-'")).firstMatch
                .waitForExistence(timeout: 5)
            shot(window, "Schedule" + size.capitalized)
            app.typeKey("1", modifierFlags: .command)
            let pause = item(app, "toggleShowcase")
            if pause.waitForExistence(timeout: 7) && pause.isHittable {
                pause.click()
                let primary = item(app, "heroPlay")
                XCTAssertTrue(primary.isHittable)
                XCTAssertTrue(window.frame.contains(primary.frame))
            }
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.76)).hover()
            shot(window, "Home" + size.capitalized)
        }
    }
}
