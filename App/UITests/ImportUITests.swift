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
        app.buttons["Choose Export"].tap()

        let next = app.buttons["Continue"]
        XCTAssert(next.waitForExistence(timeout: 60), "The review doesn't show:\n\(app.debugDescription)")
        keep("2 Review", app)

        let sleep = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Sleep'")).firstMatch
        XCTAssert(sleep.exists)

        tapRow("Same time on two devices", in: app)
        XCTAssert(app.staticTexts["Keep both"].waitForExistence(timeout: 5))
        keep("3 Overlaps", app)
        app.navigationBars.buttons.firstMatch.tap()
        tapRow("Can't be restored", in: app)
        XCTAssert(app.staticTexts["Closed to every app"].waitForExistence(timeout: 5))
        keep("4 Not restored", app)
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssert(next.waitForExistence(timeout: 5))
        next.tap()
        HealthSheet.allowEverything(in: app)
        // iOS 26.5 leaves blood pressure off its sheet.
        let without = app.buttons["Import Without It"]
        if without.waitForExistence(timeout: 3) { without.tap() }
        if app.staticTexts["Writing to Health"].waitForExistence(timeout: 5) { keep("5 Importing", app) }

        XCTAssert(app.staticTexts["Your data is back"].waitForExistence(timeout: 300), "The import doesn't finish:\n\(app.debugDescription)")
        let refused = app.staticTexts.matching(NSPredicate(format: "label == 'Set aside'")).count
        XCTAssertEqual(refused, 1, "Health refused something:\n\(app.debugDescription)")
        _ = app.staticTexts["Read back from Health"].waitForExistence(timeout: 10)
        keep("6 Finished", app)

        app.buttons["Remove Everything Imported"].tap()
        let remove = app.buttons["Remove from Health"].firstMatch
        XCTAssert(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssert(app.alerts["Removed"].waitForExistence(timeout: 120), "Nothing was removed:\n\(app.debugDescription)")
        keep("7 Removed", app)
        app.alerts.buttons["OK"].tap()
        XCTAssert(app.buttons["Choose Export"].waitForExistence(timeout: 5))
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
