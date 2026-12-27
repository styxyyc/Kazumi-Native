import XCTest

@MainActor final class MacUITests: XCTestCase {
    private func launch(_ flags: [String] = [], runID: UUID = UUID()) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITesting", "-TestRunId", runID.uuidString, "-ApplePersistenceIgnoreState", "YES"
        ] + flags
        app.launch()
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 2) {
            app.typeKey("1", modifierFlags: .command)
        }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        return app
    }

    private func capture(_ window: XCUIElement, _ name: String) {
        let shot = XCTAttachment(screenshot: window.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func testFullScreenRoundTrip() throws {
        let app = launch()
        defer { app.terminate() }
        app.typeKey("l", modifierFlags: .command)
        let preview = element(app, "sampleMovie")
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        preview.click()
        let button = element(app, "toggleFullScreen")
        let window = app.windows["player"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        app.typeKey(.space, modifierFlags: [])
        let original = window.frame
        let state = element(app, "playPause")
        print("Player before full screen", original.size, button.label, state.label)
        func waitForAction(_ label: String) -> XCTWaiter.Result {
            let check = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: button)
            return XCTWaiter.wait(for: [check], timeout: 8)
        }
        app.typeKey("f", modifierFlags: [])
        XCTAssertEqual(waitForAction("退出全屏"), .completed)
        print("Player full screen", window.frame.size, button.label)
        XCTAssertGreaterThan(window.frame.width, original.width)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(waitForAction("进入全屏"), .completed)
        print("Player restored", window.frame.size, button.label, state.label)
        XCTAssertEqual(window.frame.width, original.width, accuracy: 2)
        XCTAssertEqual(window.frame.height, original.height, accuracy: 2)
        XCTAssertEqual(state.label, "播放")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(window.waitForNonExistence(timeout: 6))
    }

    func testLaunchAndPlayback() throws {
        let app = launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        capture(window, "Start")
        app.typeKey("l", modifierFlags: .command)
        let sample = element(app, "sampleMovie")
        XCTAssertTrue(sample.waitForExistence(timeout: 6))
        capture(window, "Open")
        sample.click()
        let pause = element(app, "playPause")
        XCTAssertTrue(pause.waitForExistence(timeout: 10))
        let video = app.windows.containing(.button, identifier: "playPause").firstMatch
        let time = element(app, "currentTime")
        XCTAssertTrue(element(app, "duration").waitForExistence(timeout: 5))
        let loaded = NSPredicate(format: "value == '0:40' OR label == '0:40'")
        let ready = XCTNSPredicateExpectation(predicate: loaded, object: element(app, "duration"))
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(pause.wait(for: \.label, toEqual: "播放", timeout: 5))
        app.typeKey(.rightArrow, modifierFlags: [])
        let advanced = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value BEGINSWITH '0:1' OR label BEGINSWITH '0:1'"), object: time)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 5), .completed)
        app.typeKey("m", modifierFlags: [])
        let mute = element(app, "mutePlayback")
        XCTAssertTrue(mute.wait(for: \.label, toEqual: "取消静音", timeout: 4))
        app.typeKey("m", modifierFlags: [])
        XCTAssertTrue(mute.wait(for: \.label, toEqual: "静音", timeout: 4))
        capture(video, "Player")
        element(app, "mediaTracks").click()
        let close = element(app, "closeSheet")
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        capture(video, "Tracks")
        close.click()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(pause.waitForNonExistence(timeout: 6))
        XCTAssertTrue(window.exists)
    }
}
