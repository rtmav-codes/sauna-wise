import XCTest

final class WatchPagerTests: XCTestCase {
    @MainActor func testContrastSession() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-unit", "C", "-favorite", "Contrast", "-rounds", "1",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        #if !TIMER_ONLY
        // A fresh simulator may present Health's sheet automatically. Leave
        // access off to exercise the empty chart and the timer fallback.
        addUIInterruptionMonitor(withDescription: "Health access") { sheet in
            for title in ["Close", "Cancel", "Don’t Allow", "Don't Allow"] {
                if sheet.buttons[title].exists {
                    sheet.buttons[title].tap()
                    return true
                }
            }
            return false
        }
        #endif
        app.launch()

        func item(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", label)).firstMatch
        }

        @discardableResult
        func visible(_ label: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
            let element = item(label)
            // A neighboring page can already exist while the pager is settling.
            XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 10),
                          "Missing or inaccessible \(label) at line \(line)", file: file, line: line)
            return element
        }

        // A full swipe on the 40 mm SE can skip past the Start button.
        func scrollAndTap(_ label: String) {
            let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", label)).firstMatch
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.78))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.32))
            for _ in 0..<12 {
                if entry.exists && entry.isHittable {
                    entry.tap()
                    return
                }
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 135, thenHoldForDuration: 0.18)
            }
            XCTFail("Could not reach \(label)")
        }

        visible("Temperature")
        scrollAndTap("Save preferences")
        XCTAssertTrue(app.buttons["Contrast"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Contrast"].isHittable, "The preferred session should be visible after setup")
        app.buttons["Contrast"].tap()
        scrollAndTap("Start timer")
        scrollAndTap("I understand")

        visible("Session elapsed")
        app.swipeUp()
        #if !TIMER_ONLY
        // On a fresh Watch the system permission sheet can arrive mid-swipe.
        // Queries alone never trigger XCTest's UI interruption monitor. A tap
        // on the noninteractive plot lets it dismiss the sheet without grants.
        let plot = item("Session heart rate chart")
        if plot.waitForExistence(timeout: 5) && !plot.isHittable {
            plot.tap()
        }
        #endif
        XCTAssertEqual(visible("Session heart rate chart").value as? String, "No readings yet")
        XCTAssertEqual(visible("Current heart rate").value as? String, "Unavailable")
        app.swipeDown()
        visible("Session elapsed")
        XCUIDevice.shared.rotateDigitalCrown(delta: app.frame.height > 225 ? 0.75 : 0.5)
        visible("Session heart rate chart")
        #if TIMER_ONLY
        XCTAssertFalse(item("Read heart rate").exists)
        visible("Session controls").tap()
        #else
        if item("Session controls").exists { visible("Session controls") }
        else if item("Try again").exists { visible("Try again") }
        else { visible("Read heart rate") }
        app.swipeUp()
        #endif

        visible("Pause").tap()
        visible("Resume")
        XCTAssertFalse(app.buttons["Next stage"].isEnabled)
        app.swipeDown()
        XCTAssertEqual(visible("Current heart rate").value as? String, "Paused")
        visible("Session controls").tap()
        visible("Resume").tap()
        visible("Next stage").tap()
        visible("Ice bath")
        app.swipeDown()
        visible("Session heart rate chart")
        app.swipeDown()
        XCTAssertTrue(item("Breathe steadily").waitForExistence(timeout: 5))
        visible("Session elapsed").tap()
        visible("Pause")
        scrollAndTap("Finish and save")
        visible("Session complete")
        XCTAssertFalse(item("Leave your phone outside").exists)
        scrollAndTap("Return to main menu")
        app.swipeDown()
        XCTAssertTrue(app.buttons["Contrast"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Contrast"].waitForExistence(timeout: 10))
        // This action is available only if a completed entry survived relaunch.
        scrollAndTap("Resend to iPhone")
        XCTAssertTrue(item("Resend history?").waitForExistence(timeout: 5))
        scrollAndTap("Cancel")
        XCTAssertTrue(item("Resend history?").waitForNonExistence(timeout: 5))
        #else
        throw XCTSkip("Use a fresh Watch simulator for the synthetic guest journal.")
        #endif
    }
}
