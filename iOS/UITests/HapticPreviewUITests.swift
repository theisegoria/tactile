// The screens on the replay source. No controller is driven: in the simulator
// the app records what it would send.

import XCTest

final class HapticPreviewUITests: XCTestCase {
    private func launch(skipFirstRun: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-replay", "-resetState"] + (skipFirstRun ? ["-skipFirstRun"] : [])
        app.launch()
        return app
    }

    /// Any element with this accessibility identifier, whatever its type.
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testFirstRunExplainsPrivacyAndListsCapabilities() {
        let app = launch(skipFirstRun: false)
        XCTAssertTrue(app.buttons["firstRunContinue"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Nothing else.'")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'no location'")).firstMatch.exists)
        app.swipeUp()
        XCTAssertTrue(element(app, "capabilityTriggers").waitForExistence(timeout: 5))
        app.buttons["firstRunContinue"].tap()
        XCTAssertTrue(app.buttons["stopAll"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testControllerLibraryTriggerAndExport() {
        let app = launch()
        XCTAssertTrue(app.buttons["stopAll"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "connectionState").label.contains("Connected"))
        app.buttons["buzzLeft"].tap()

        // Library: Tactile's library by folder, with a play button per mode, and Stop All still there.
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.buttons["playNative-pistol"].waitForExistence(timeout: 5))
        app.buttons["playNative-pistol"].tap()
        XCTAssertTrue(app.buttons["stopAll"].exists)

        // Trigger: apply the default preset and read it back.
        app.tabBars.buttons["Trigger"].tap()
        XCTAssertTrue(app.buttons["applyTrigger"].waitForExistence(timeout: 5))
        app.buttons["applyTrigger"].tap()
        XCTAssertTrue(element(app, "readbackRight").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "readbackRight").label.contains("Trigger mode: weapon"))
        app.buttons["stopAll"].tap()

        // Record the replayed sweep.
        app.swipeUp()
        XCTAssertTrue(app.buttons["recordSweep"].waitForExistence(timeout: 5))
        app.buttons["recordSweep"].tap()
        XCTAssertTrue(app.buttons["stopSweep"].waitForExistence(timeout: 5))
        sleep(2)
        app.buttons["stopSweep"].tap()
        XCTAssertTrue(app.buttons["recordSweep"].waitForExistence(timeout: 5))

        // More: the sweep is in the review and exports as a bundle.
        app.tabBars.buttons["More"].tap()
        XCTAssertTrue(app.buttons["exportReview"].waitForExistence(timeout: 5))
        app.buttons["exportReview"].tap()
        XCTAssertTrue(element(app, "exportedBundle").waitForExistence(timeout: 5))

        // Calibration: nothing can be opened before the session is named.
        app.tabBars.buttons["Calibration"].tap()
        XCTAssertTrue(app.buttons["openPair"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["openPair"].isEnabled)
    }
}
