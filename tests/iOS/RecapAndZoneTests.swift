import XCTest

final class RecapAndZoneTests: XCTestCase {
    @MainActor func testWatchCompletionBeforeSignInOpensRecap() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        let user = UUID().uuidString
        app.launchArguments = ["-onboarded" + user, "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = [
            "SUPABASE_URL": "https://auth-ui.example.test",
            "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_" + UUID().uuidString,
            "SAUNAWISE_TEST_USER": user,
            "SAUNAWISE_TEST_WATCH_ID": UUID().uuidString
        ]
        // A retry at the next launch must reopen a single saved row.
        for launch in 0..<2 {
            app.launch()
            XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
            if launch == 1 {
                // Home's history shortcut must clear any previous filter.
                app.tabBars.buttons["Activities"].tap()
                app.buttons["Sauna"].tap()
                XCTAssertTrue(app.staticTexts["No sauna sessions"].waitForExistence(timeout: 5))
                app.tabBars.buttons["Home"].tap()
                let history = app.buttons["See all history"]
                if !history.isHittable { app.swipeUp() }
                history.tap()
                XCTAssertTrue(app.navigationBars["Activities"].waitForExistence(timeout: 5))
            }
            let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "02:10"))
            if !rows.firstMatch.isHittable { app.swipeUp() }
            XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
            XCTAssertEqual(rows.count, 1)
            rows.firstMatch.tap()
            XCTAssertTrue(app.staticTexts["Session 1 in this mode"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["No heart-rate data"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["Read heart rate"].exists)
            let status = app.staticTexts["AI summary isn’t configured for this account."]
            if !status.isHittable { app.swipeUp() }
            XCTAssertTrue(status.waitForExistence(timeout: 5))
            app.terminate()
        }
        #else
        throw XCTSkip("Use a fresh simulator for the synthetic Watch delivery.")
        #endif
    }

    @MainActor func testKeychainRelaunchAndSignOut() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = [
            "SUPABASE_URL": "https://auth-ui.example.test",
            "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_" + UUID().uuidString,
            "SAUNAWISE_TEST_USER": UUID().uuidString
        ]
        app.launch()
        let firstStep = app.staticTexts["Make SaunaWise yours"]
        XCTAssertTrue(firstStep.waitForExistence(timeout: 15))
        let age = app.textFields.element(boundBy: 0)
        let weight = app.textFields.element(boundBy: 1)
        age.tap()
        age.typeText("35")
        weight.tap()
        weight.typeText("165")
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        let next = app.buttons["Continue"]
        if !next.isHittable { app.swipeUp() }
        next.tap()
        let celsius = app.buttons["°C"]
        XCTAssertTrue(celsius.waitForExistence(timeout: 5))
        celsius.tap()
        let save = app.buttons["Save preferences"]
        if !save.isHittable { app.swipeUp() }
        save.tap()
        let home = app.tabBars.buttons["Home"]
        XCTAssertTrue(home.waitForExistence(timeout: 5))

        // A clean launch with no seeded identity must open the same onboarded journal.
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "SAUNAWISE_TEST_USER")
        app.launch()
        XCTAssertTrue(home.waitForExistence(timeout: 15))
        XCTAssertFalse(firstStep.exists)
        app.buttons["Profile"].tap()
        app.buttons["Sign out"].tap()
        let google = app.buttons["Continue with Google"]
        XCTAssertTrue(google.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(google.waitForExistence(timeout: 15))
        XCTAssertFalse(home.exists)
        #else
        throw XCTSkip("Use a fresh simulator for the synthetic Keychain login.")
        #endif
    }

    @MainActor func testLegacyGuestPreferenceStillRequiresSignIn() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        // Supply the old AppStorage value without opting in to the test dashboard.
        app.launchArguments = ["-guest", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["Continue with Google"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Continue with Apple"].exists)
        XCTAssertFalse(app.buttons["Continue as guest"].exists)
        #else
        throw XCTSkip("Use a simulator for the legacy preference check.")
        #endif
    }

    @MainActor private func dashboardApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-dashboard", "-onboarded", "YES", "-unit", "C",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        return app
    }

    @MainActor func testGuestTimerRecovery() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = dashboardApp()
        // Supply a pending Start as a data-valued launch default. A simulator
        // has no original Watch, so the normal status check cannot unlock it.
        let fixture = """
        {"history":[],"handoff":{"host":"AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA",
        "sessionID":"BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB",
        "pending":{"id":"CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC","sequence":1,
        "issuedAt":800000000,"action":{"start":{"_0":"Sauna"}}}}}
        """
        let encoded = fixture.utf8.map { String(format: "%02x", $0) }.joined()
        app.launchArguments += ["-journal.v1", "<\(encoded)>"]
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

    @MainActor func testLocalTimerRestoresPausedStage() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = dashboardApp()
        app.launchArguments += ["-rounds", "1"]
        app.launch()
        let start = app.tabBars.buttons["Start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        XCTAssertEqual(app.tabBars.buttons.allElementsBoundByIndex.map(\.label),
                       ["Home", "Feed", "Start", "Activities", "Insights"])
        start.tap()
        app.buttons["Contrast"].tap()
        app.buttons["Start timer"].tap()
        app.buttons["I understand, start timer"].tap()
        let pause = app.buttons["Pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        pause.tap()
        let resume = app.buttons["Resume"]
        let next = app.buttons["Next stage"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertTrue(next.exists && !next.isEnabled)

        app.terminate()
        app.launch()
        XCTAssertTrue(resume.waitForExistence(timeout: 15), "Reopen the paused timer on Start")
        XCTAssertTrue(next.exists && !next.isEnabled)
        resume.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        next.tap()
        XCTAssertTrue(next.waitForNonExistence(timeout: 5), "One round ends with the second stage")
        app.buttons["Finish and save"].tap()
        XCTAssertTrue(app.staticTexts["Session 1 in this mode"].waitForExistence(timeout: 5))
        #else
        throw XCTSkip("Use a fresh simulator for this synthetic journal.")
        #endif
    }

    @MainActor func testGuestZonesAndAutomaticRecap() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = dashboardApp()
        func launchStart() {
            app.launch()
            let start = app.tabBars.buttons["Start"]
            XCTAssertTrue(start.waitForExistence(timeout: 15))
            start.tap()
        }
        let zones = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Heart rate zones")).firstMatch
        let cutoff = app.textFields.firstMatch
        let editor = app.navigationBars["Heart rate zones"]
        let save = app.buttons["Save zones"]
        func openEditor() {
            XCTAssertTrue(zones.waitForExistence(timeout: 5))
            zones.tap()
            XCTAssertTrue(cutoff.waitForExistence(timeout: 4))
        }
        func preview(_ count: String) {
            let result = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", count)).firstMatch
            app.swipeUp()
            for _ in 0..<3 where !result.isHittable { app.swipeUp() }
            XCTAssertTrue(result.waitForExistence(timeout: 3), "Expected synthetic count " + count)
            app.swipeDown()
        }

        launchStart()
        openEditor()
        XCTAssertFalse(save.isEnabled)
        cutoff.tap()
        cutoff.typeText("84")
        preview("7 of 8")
        XCTAssertTrue(save.isHittable && save.isEnabled)
        save.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        let saved = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "2 zones")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 4), "Saved cutoffs should be shown on Start")

        // A new cutoff changes only the synthetic preview until explicitly saved.
        openEditor()
        app.buttons["Add cutoff"].tap()
        XCTAssertFalse(save.isEnabled)
        let second = app.textFields.element(boundBy: 1)
        second.tap()
        second.typeText("90")
        preview("5 of 8")
        editor.buttons.firstMatch.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        openEditor()
        XCTAssertEqual(app.textFields.count, 1)
        XCTAssertEqual(cutoff.value as? String, "84")

        app.terminate()
        launchStart()
        openEditor()
        XCTAssertEqual(app.textFields.count, 1)
        XCTAssertEqual(cutoff.value as? String, "84")
        preview("7 of 8")
        let clear = app.buttons["Clear zones"]
        clear.tap()
        let confirmation = app.alerts.firstMatch
        confirmation.buttons["Cancel"].tap()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 4))
        XCTAssertEqual(cutoff.value as? String, "84")
        clear.tap()
        confirmation.buttons["Clear zones"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        app.terminate()
        #if LIVE_SUMMARY
        // Only this one synthetic manual session may reach the development server.
        app.launchEnvironment["SAUNAWISE_SUMMARY_ORIGIN"] = "http://127.0.0.1:8787"
        #endif
        launchStart()
        openEditor()
        XCTAssertFalse(save.isEnabled)
        XCTAssertFalse(clear.exists)
        editor.buttons.firstMatch.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))

        app.buttons["Sauna"].tap()
        app.buttons["Log manually"].tap()
        app.buttons["Save session"].tap()

        func control(_ label: String) -> XCUIElement {
            let element = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
            for _ in 0..<12 where !element.isHittable { app.swipeUp() }
            XCTAssertTrue(element.waitForExistence(timeout: 5), "Missing " + label)
            return element
        }
        XCTAssertTrue(control("No heart-rate data").exists)
        XCTAssertFalse(app.buttons["Read heart rate"].exists)
        #if LIVE_SUMMARY
        let source = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "AI summary")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 80), "Synthetic iPhone → Go → AI summary")
        #else
        XCTAssertTrue(control("This is your first recorded sauna session.").exists)
        XCTAssertTrue(control("AI summary isn’t configured for this account.").exists)
        #endif
        control("Return to main menu").tap()
        XCTAssertTrue(app.buttons["Sauna"].waitForExistence(timeout: 5))
        #else
        throw XCTSkip("Use a fresh simulator for this synthetic journal.")
        #endif
    }
}
