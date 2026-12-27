import XCTest

@MainActor
final class HomePlaybackFlowTests: XCTestCase {
    func testHomeCarouselBatchAndAutomaticPlayback() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITesting", "-TestRunId", UUID().uuidString, "-fixtureSources", "-fixtureHomeRotation",
            "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launch()
        defer { app.terminate() }
        app.activate()
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
        func item(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }
        let toggle = item("toggleShowcase")
        XCTAssertTrue(toggle.waitForExistence(timeout: 12))
        // Hovering the spotlight intentionally stops the desktop carousel.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.9)).hover()
        let first = try XCTUnwrap(toggle.value as? String)
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value != %@", first), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 13), .completed)
        toggle.click()
        let paused = try XCTUnwrap(toggle.value as? String)
        XCTAssertNotEqual(first, paused)
        let shuffle = item("rotateHome")
        XCTAssertTrue(shuffle.waitForExistence(timeout: 5))
        shuffle.click()
        XCTAssertNotEqual(toggle.value as? String, paused)
        XCTAssertTrue(item("poster-71313").waitForExistence(timeout: 5))
        let hero = item("heroPlay")
        XCTAssertTrue(hero.isHittable)
        hero.click()
        let duration = item("duration")
        XCTAssertTrue(duration.waitForExistence(timeout: 12))
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == '0:40' OR label == '0:40'"), object: duration)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 7), .completed)
        XCTAssertFalse(item("searchAllSources").exists)
        app.typeKey(.space, modifierFlags: [])
        item("switchSource").click()
        XCTAssertTrue(item("searchAllSources").waitForExistence(timeout: 8))
    }
}
