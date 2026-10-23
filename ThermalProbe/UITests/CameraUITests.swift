import XCTest

final class CameraUITests: XCTestCase {
    func testCameraLayoutAndDisplayTools() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.staticTexts["DEMO"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.otherElements["thermalImage"].exists || app.images["thermalImage"].exists)
        save("landscape-live")
        app.buttons["freeze"].tap()
        XCTAssertTrue(app.staticTexts["FROZEN FRAME"].exists)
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
        save("portrait")
        app.buttons["Save and share annotated thermal capture"].tap()
        XCTAssertTrue(app.buttons["Save to Files"].waitForExistence(timeout: 5))
        save("capture-share")
    }
    private func save(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
