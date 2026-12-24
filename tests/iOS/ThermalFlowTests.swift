import XCTest

final class ThermalFlowTests: XCTestCase {
    @MainActor func testPresetAndComfortSurviveRelaunch() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        let account = UUID().uuidString
        app.launchArguments = ["-onboarded" + account, "YES", "-unit" + account, "F",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = [
            "SUPABASE_URL": "https://auth-ui.example.test",
            "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_" + UUID().uuidString,
            "SAUNAWISE_TEST_USER": account
        ]
        func reveal(_ element: XCUIElement) {
            for _ in 0..<6 {
                if element.exists && element.isHittable { return }
                app.swipeUp()
            }
            XCTAssertTrue(element.exists && element.isHittable, "Expected \(element)")
        }
        func button(containing text: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        }

        app.launch()
        let start = app.tabBars.buttons["Start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        app.buttons["Sauna"].tap()
        app.buttons["Venue preset"].tap()
        button(containing: "Gym Steam Room").tap()
        let manual = app.buttons["Log manually"]
        reveal(manual)
        manual.tap()
        let save = app.buttons["Save session"]
        reveal(save)
        save.tap()
        XCTAssertTrue(app.staticTexts["Session 1 in this mode"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Read heart rate"].exists)
        let rating = button(containing: "Balanced")
        reveal(rating)
        rating.tap()
        XCTAssertTrue(rating.isSelected)

        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        let item = button(containing: "Steam room")
        reveal(item)
        item.tap()
        XCTAssertTrue(app.navigationBars["Recap"].waitForExistence(timeout: 5))
        reveal(rating)
        XCTAssertTrue(rating.isSelected)
        let environment = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@",
                        "Gym Steam Room", "135°F", "95%")).firstMatch
        reveal(environment)
        #else
        throw XCTSkip("Requires the isolated simulator test account.")
        #endif
    }
}
