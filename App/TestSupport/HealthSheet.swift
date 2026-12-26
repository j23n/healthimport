import XCTest

/// Health's permission sheet, for the UI tests of the app and the probe.
enum HealthSheet {
    /// The sheet's elements differ between iOS 26 and 27, so each is found by its identifier or its text.
    @MainActor
    static func allowEverything(in app: XCUIApplication) {
        let all = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'UIA.Health.AuthSheet.AllCategoryButton' OR label == 'Turn On All'")).firstMatch
        guard all.waitForExistence(timeout: 60) else {
            return XCTFail("Health did not ask for permission:\n\(app.debugDescription)")
        }
        XCTAssert(all.wait(for: \.isHittable, toEqual: true, timeout: 30), "\"Turn On All\" can't be tapped")
        all.tap()

        let allow = app.buttons.matching(NSPredicate(format: "identifier == 'UIA.Health.Allow.Button' OR label == 'Allow'")).firstMatch
        for _ in 0..<60 where !(allow.exists && allow.isHittable) {
            app.swipeUp(velocity: .fast)
        }
        XCTAssert(allow.wait(for: \.isEnabled, toEqual: true, timeout: 10), "\"Allow\" stays disabled")
        allow.tap()

        // iOS 27 then asks how much of the history an app may read.
        let history = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'All Recorded Data'")).firstMatch
        if history.waitForExistence(timeout: 5) {
            history.tap()
            app.buttons["Allow"].tap()
        }
    }
}
