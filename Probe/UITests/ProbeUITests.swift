import XCTest

/// Runs the probe and answers Health's permission sheet, so `make probe` needs nobody at the Mac.
final class ProbeUITests: XCTestCase {
    @MainActor
    func testProbe() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .health)
        // xcodebuild passes TEST_RUNNER_PROBE_REPORT on without its prefix.
        app.launchEnvironment["PROBE_REPORT"] = ProcessInfo.processInfo.environment["PROBE_REPORT"]
        app.launch()
        app.buttons["Start"].tap()
        HealthSheet.allowEverything(in: app)

        let finished = app.staticTexts["Finished"]
        if !finished.waitForExistence(timeout: 300) {
            XCTFail("The probe did not finish:\n\(app.debugDescription)")
        }
    }
}
