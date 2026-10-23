import XCTest

final class CameraUITests: XCTestCase {
    func testCameraLayoutAndDisplayTools() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-palette", "Iron", "-fahrenheit", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.staticTexts["DEMO"].waitForExistence(timeout: 10))
        let thermal = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        XCTAssertTrue(thermal.exists)
        save("landscape-live")
        app.buttons["freeze"].tap()
        XCTAssertEqual(app.buttons["freeze"].label, "Resume")
        let previousTemperature = thermal.label
        thermal.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.15)).tap()
        XCTAssertNotEqual(thermal.label, previousTemperature)
        app.buttons["Arctic"].tap()
        app.buttons["Auto scale"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Scale locked"].firstMatch.exists)
        save("landscape-frozen-arctic")
        app.buttons["Camera controls and settings"].tap()
        XCTAssertTrue(app.navigationBars["Camera controls"].waitForExistence(timeout: 3))
        save("controls")
        app.buttons["temperatureUnit"].tap()
        app.buttons["Fahrenheit · °F"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["°F"].firstMatch.exists)
        XCUIDevice.shared.orientation = .portrait
        let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width < app.frame.height }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 5), .completed)
        save("portrait")
        app.buttons["Save and share annotated thermal capture"].tap()
        XCTAssertTrue(app.cells["Save to Files"].waitForExistence(timeout: 5))
        save("capture-share")
    }
    private func save(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
