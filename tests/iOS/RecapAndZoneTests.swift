import XCTest

final class RecapAndZoneTests: XCTestCase {
    @MainActor func testGuestZonesAndSummaryChoices() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-guest", "YES", "-onboarded", "YES", "-unit", "C",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let start = app.tabBars.buttons["Start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        let zones = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Heart rate zones")).firstMatch
        XCTAssertTrue(zones.waitForExistence(timeout: 5))
        zones.tap()
        let cutoff = app.textFields.firstMatch
        XCTAssertTrue(cutoff.waitForExistence(timeout: 4))
        cutoff.tap()
        cutoff.typeText("84")
        app.swipeUp()
        let preview = app.staticTexts["7 of 8"]
        for _ in 0..<3 where !preview.isHittable { app.swipeUp() }
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        let save = app.buttons["Save zones"]
        app.swipeDown()
        XCTAssertTrue(save.isHittable && save.isEnabled)
        save.tap()
        XCTAssertTrue(app.navigationBars["Heart rate zones"].waitForNonExistence(timeout: 5), "Save should close the zone editor")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "2 zones")).firstMatch.waitForExistence(timeout: 4), "Saved cutoffs should be shown on Start")
        app.buttons["Sauna"].tap()
        app.buttons["Log manually"].tap()
        app.buttons["Save session"].tap()

        func control(_ label: String) -> XCUIElement {
            let element = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
            for _ in 0..<3 where !element.isHittable { app.swipeUp() }
            XCTAssertTrue(element.waitForExistence(timeout: 5), "Missing " + label)
            return element
        }
        control("On-device Gemma").tap()
        XCTAssertTrue(control("Import from Files").exists)
        app.buttons["On-device Gemma"].tap()
        control("Summarize with OpenAI").tap()
        let send = control("Send timing and summarize")
        XCTAssertTrue(send.exists)
        #if LIVE_SUMMARY
        // Explicit --live only. No credential is passed into either bundle.
        send.tap()
        let source = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "AI summary · OpenAI")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 20), "Synthetic iPhone → Go → OpenAI recap")
        #endif
        control("Return to main menu").tap()
        XCTAssertTrue(app.buttons["Sauna"].waitForExistence(timeout: 5))
        #else
        throw XCTSkip("Use a fresh simulator for this synthetic journal.")
        #endif
    }
}
