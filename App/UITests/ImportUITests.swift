import XCTest

/// Goes the whole way with a made-up export, in the Simulator's Health, and keeps a picture of each screen.
final class ImportUITests: XCTestCase {
    @MainActor
    func testImportAndRemove() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .health)
        app.launchArguments = ["-demo"]
        app.launch()
        keep("1 Start", app)
        // One month first.
        let next = review(app)
        keep("2 Review", app)
        tapRow("Dates", in: app)
        let month = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'February 2026'")).firstMatch
        XCTAssert(month.waitForExistence(timeout: 5), "The months don't show:\n\(app.debugDescription)")
        keep("3 Dates", app)
        month.tap()
        XCTAssert(next.waitForExistence(timeout: 5))
        keep("4 Review of a month", app)

        tapRow("Same time on two devices", in: app)
        XCTAssert(app.staticTexts["Keep both"].waitForExistence(timeout: 5))
        keep("5 Overlaps", app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(next.waitForExistence(timeout: 5))
        next.tap()
        HealthSheet.allowEverything(in: app)
        finishImport("February 2026 is back", in: app)
        keep("6 Finished a month", app)

        // Then everything, with that month in it.
        app.buttons["Done"].tap()
        _ = review(app)
        tapRow("Can't be restored", in: app)
        XCTAssert(app.staticTexts["Closed to every app"].waitForExistence(timeout: 5))
        keep("7 Not restored", app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(next.waitForExistence(timeout: 5))
        next.tap()
        // The month has no hearing test and no prescription, so Health asks for those now.
        HealthSheet.allowEverything(in: app)
        finishImport("Your data is back", in: app)
        keep("9 Finished", app)

        app.buttons["Remove Everything Imported"].tap()
        let remove = app.buttons["Remove from Health"].firstMatch
        XCTAssert(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssert(app.alerts["Removed"].waitForExistence(timeout: 120), "Nothing was removed:\n\(app.debugDescription)")
        keep("10 Removed", app)
        app.alerts.buttons["OK"].tap()
        XCTAssert(app.buttons["Choose Export"].waitForExistence(timeout: 5))
    }

    /// Opens the export and returns the button that goes on.
    @MainActor
    private func review(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["Choose Export"].tap()
        let next = app.buttons["Continue"]
        XCTAssert(next.waitForExistence(timeout: 60), "The review doesn't show:\n\(app.debugDescription)")
        return next
    }

    @MainActor
    private func finishImport(_ title: String, in app: XCUIApplication) {
        // iOS 26.5 leaves blood pressure off its sheet, so the app asks before it writes.
        let writing = app.staticTexts["Writing to Health"], without = app.buttons["Import Without It"], done = app.staticTexts[title]
        for _ in 0..<30 where !writing.exists && !done.exists {
            if without.exists {
                keep("Left out by Health", app)
                without.tap()
            }
            _ = writing.waitForExistence(timeout: 1)
        }
        if writing.exists { keep("8 Importing", app) }
        XCTAssert(done.waitForExistence(timeout: 300), "The import doesn't finish:\n\(app.debugDescription)")
        let refused = app.staticTexts.matching(NSPredicate(format: "label == 'Set aside'")).count
        XCTAssertEqual(refused, 1, "Health refused something:\n\(app.debugDescription)")
        XCTAssert(app.staticTexts["Read back from Health"].waitForExistence(timeout: 10), "Nothing is compared with Health:\n\(app.debugDescription)")
        let differs = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Differs from the plan'"))
        XCTAssertEqual(differs.count, 0, "Health has other totals than the plan:\n\(app.debugDescription)")
    }

    @MainActor
    private func tapRow(_ name: String, in app: XCUIApplication) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        // A row behind the bar at the bottom counts as hittable, but the bar gets the tap.
        let bar = app.buttons["Continue"]
        for _ in 0..<10 where !(row.exists && row.isHittable && row.frame.maxY < bar.frame.minY) { app.swipeUp() }
        row.tap()
    }

    @MainActor
    private func keep(_ name: String, _ app: XCUIApplication) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
