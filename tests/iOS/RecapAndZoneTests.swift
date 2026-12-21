import XCTest

final class RecapAndZoneTests: XCTestCase {
    @MainActor func testGuestTimerRecovery() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        // Supply a pending Start as a data-valued launch default. A simulator
        // has no original Watch, so the normal status check cannot unlock it.
        let fixture = """
        {"history":[],"handoff":{"host":"AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA",
        "sessionID":"BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB",
        "pending":{"id":"CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC","sequence":1,
        "issuedAt":800000000,"action":{"start":{"_0":"Sauna"}}}}}
        """
        let encoded = fixture.utf8.map { String(format: "%02x", $0) }.joined()
        app.launchArguments = ["-guest", "YES", "-onboarded", "YES", "-unit", "C",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-journal.v1", "<\(encoded)>"]
        app.launch()
        let disconnect = app.buttons["Disconnect Watch timer"]
        XCTAssertTrue(disconnect.waitForExistence(timeout: 15))
        XCTAssertTrue(disconnect.isEnabled)
        XCTAssertFalse(app.buttons["Check Watch status"].isEnabled)
        disconnect.tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(disconnect.exists)
        XCTAssertFalse(app.buttons["Sauna"].exists)
        disconnect.tap()
        app.alerts.buttons["Disconnect"].tap()
        XCTAssertTrue(app.buttons["Sauna"].waitForExistence(timeout: 5))
        XCTAssertFalse(disconnect.exists)
        app.buttons["Sauna"].tap()
        XCTAssertTrue(app.buttons["Start timer"].isEnabled)
        #else
        throw XCTSkip("Use a fresh simulator for this synthetic journal.")
        #endif
    }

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
