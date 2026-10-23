import XCTest

final class CameraUITests: XCTestCase {
    func testEnhancementsPreserveMeasurementsAndPersist() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-temporalUpscaling", "NO", "-previewNoiseReduction", "0", "-previewSharpness", "0"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let thermal = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        XCTAssertTrue(thermal.waitForExistence(timeout: 20))
        app.buttons["freeze"].tap()
        let measured = thermal.label
        app.buttons["Camera controls and settings"].tap()
        let noise = app.sliders["Preview noise reduction"]
        let sharp = app.sliders["Preview edge sharpening"]
        XCTAssertTrue(noise.waitForExistence(timeout: 5))
        noise.adjust(toNormalizedSliderPosition: 0.3)
        let controls = app.collectionViews.firstMatch
        for _ in 0..<5 {
            if sharp.isHittable { break }
            controls.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.2, thenDragTo: controls.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        }
        sharp.adjust(toNormalizedSliderPosition: 0.4)
        XCTAssertNotEqual(sharp.value as? String, "0%", "The edge slider must actually enable sharpening")
        let status = app.staticTexts["previewFiltersStatus"]
        let active = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Display filters active'"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [active], timeout: 15), .completed)
        XCTAssertEqual(thermal.label, measured)
        let noiseValue = noise.value as? String, sharpValue = sharp.value as? String
        save("enhancements-frozen-noise-and-edges")
        app.terminate(); app.launchArguments = ["--demo"]; app.launch()
        XCTAssertTrue(thermal.waitForExistence(timeout: 20))
        app.buttons["Camera controls and settings"].tap()
        XCTAssertEqual(noise.value as? String, noiseValue)
        XCTAssertEqual(sharp.value as? String, sharpValue)
        app.buttons["Turn off enhancements"].tap()
        let form = app.collectionViews.firstMatch
        for _ in 0..<5 {
            if noise.exists && sharp.exists { break }
            form.swipeDown()
        }
        XCTAssertEqual(noise.value as? String, "0%")
        XCTAssertEqual(sharp.value as? String, "0%")
    }

    func testTemporalUpscalingTogglePreservesMeasurements() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-temporalUpscaling", "NO", "-fahrenheit", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let thermal = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        XCTAssertTrue(thermal.waitForExistence(timeout: 10))
        app.buttons["freeze"].tap()
        let measured = thermal.label
        app.buttons["Camera controls and settings"].tap()
        let toggle = app.switches["temporalUpscaling"]
        let form = app.collectionViews.firstMatch
        for _ in 0..<6 {
            if toggle.exists { break }
            form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.2, thenDragTo: form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        }
        XCTAssertTrue(toggle.exists)
        if !toggle.isEnabled {
            XCTAssertTrue(app.staticTexts["temporalUpscalingStatus"].label.contains("Unavailable"))
            save("metalfx-unsupported")
            return
        }
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.tap()
        let status = app.staticTexts["temporalUpscalingStatus"]
        let enhanced = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '512 × 384'"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [enhanced], timeout: 20), .completed)
        XCTAssertEqual(thermal.label, measured)
        save("metalfx-enabled-frozen")
        toggle.tap()
        XCTAssertTrue(status.label.contains("Off"))
        XCTAssertEqual(thermal.label, measured)
        toggle.tap()
        app.terminate()
        app.launchArguments = ["--demo"]
        app.launch()
        XCTAssertTrue(thermal.waitForExistence(timeout: 10))
        app.buttons["Camera controls and settings"].tap()
        for _ in 0..<6 {
            if toggle.exists { break }
            form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.2, thenDragTo: form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        }
        XCTAssertEqual(toggle.value as? String, "1", "The preference must survive relaunch")
        toggle.tap() // Restore the default for other UI tests.
    }

    func testCameraLayoutAndDisplayTools() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-ironDefaultApplied", "NO", "-fahrenheit", "NO", "-cameraRotation", "0"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.staticTexts["Demo · simulated temperatures"].waitForExistence(timeout: 10))
        let thermal = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        XCTAssertTrue(thermal.exists)
        XCTAssertTrue(app.buttons["Iron"].isSelected)
        XCTAssertLessThan(app.buttons["Iron"].frame.minX, app.buttons["Spectrum"].frame.minX)
        XCTAssertLessThan(app.buttons["Spectrum"].frame.minX, app.buttons["Amber"].frame.minX)
        XCTAssertFalse(app.staticTexts["DEMO"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Auto scale").count, 1)
        XCTAssertTrue(app.staticTexts["hotMarkerTemperature"].exists)
        XCTAssertTrue(app.staticTexts["coldMarkerTemperature"].exists)
        XCTAssertGreaterThan(thermal.frame.width, thermal.frame.height)
        save("landscape-live-iron-default")
        app.buttons["freeze"].tap()
        XCTAssertEqual(app.buttons["freeze"].label, "Resume")
        let previousTemperature = thermal.label
        thermal.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.15)).tap()
        XCTAssertNotEqual(thermal.label, previousTemperature)
        let measuredPixel = thermal.label
        let rotate = app.buttons["rotateImage"]
        rotate.tap()
        let quarterTurn = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in thermal.frame.width < thermal.frame.height * 0.9 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [quarterTurn], timeout: 5), .completed)
        XCTAssertEqual(thermal.label, measuredPixel)
        XCTAssertEqual(rotate.value as? String, "90 degrees")
        save("manual-rotation-frozen")
        rotate.tap()
        let halfTurn = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in thermal.frame.width > thermal.frame.height * 1.1 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [halfTurn], timeout: 5), .completed)
        XCTAssertEqual(thermal.label, measuredPixel)
        rotate.tap(); rotate.tap()
        XCTAssertEqual(rotate.value as? String, "0 degrees")
        XCTAssertEqual(thermal.label, measuredPixel)
        app.buttons["Iron"].tap()
        save("iron-blue-cold-end")
        app.buttons["Arctic"].tap()
        app.buttons["Auto scale"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "Scale locked").count, 1)
        app.buttons["Camera controls and settings"].tap()
        XCTAssertTrue(app.buttons["Close camera controls"].waitForExistence(timeout: 3))
        let controls = app.descendants(matching: .any).matching(identifier: "cameraControlsPanel").firstMatch
        XCTAssertGreaterThanOrEqual(controls.frame.minX, thermal.frame.maxX)
        XCTAssertTrue(thermal.isHittable)
        save("landscape-inline-controls")
        XCTAssertTrue(app.staticTexts["Changes displayed units only. The camera measurement stays the same."].exists)
        XCTAssertFalse(app.staticTexts["Camera video processing"].exists)
        app.buttons["temperatureUnit"].tap()
        app.buttons["Fahrenheit · °F"].tap()
        XCTAssertTrue(thermal.label.contains("°F"))
        XCUIDevice.shared.orientation = .portrait
        let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width < app.frame.height }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 5), .completed)
        XCTAssertGreaterThanOrEqual(controls.frame.minX, thermal.frame.maxX)
        // A frozen capture retains its orientation when the iPad moves.
        XCTAssertGreaterThan(thermal.frame.width, thermal.frame.height)
        save("portrait-inline-controls")
        app.buttons["Close camera controls"].tap()
        app.buttons["freeze"].tap()
        let portraitAspect = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in thermal.frame.width < thermal.frame.height }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portraitAspect], timeout: 5), .completed)
        save("portrait-live")
        app.buttons["saveCapture"].tap()
        XCTAssertTrue(app.staticTexts["Saved to gallery"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["openGallery"].label, "Gallery. Most recent capture")
        XCTAssertGreaterThan(app.buttons["openGallery"].frame.midX, app.buttons["saveCapture"].frame.midX)
        XCTAssertEqual(app.buttons["openGallery"].frame.midY, app.buttons["saveCapture"].frame.midY, accuracy: 12)
        save("capture-saved-to-gallery")
        app.terminate()
        app.launchArguments = ["--demo"]
        app.launch()
        XCTAssertTrue(app.buttons["Arctic"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Arctic"].isSelected, "A later palette choice must survive relaunch after the one-time Iron default.")
    }
    func testGalleryRetainsMeasurementsEditsAndExports() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-fahrenheit", "NO", "-ironDefaultApplied", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["saveCapture"].waitForExistence(timeout: 10))
        app.buttons["saveCapture"].tap()
        XCTAssertTrue(app.staticTexts["Saved to gallery"].waitForExistence(timeout: 10))
        app.buttons["openGallery"].tap()
        let firstCapture = app.buttons.matching(identifier: "galleryCapture").firstMatch
        XCTAssertTrue(firstCapture.waitForExistence(timeout: 10))
        save("gallery-grid")
        firstCapture.tap()
        let image = app.descendants(matching: .any).matching(identifier: "captureImage").firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        let before = image.label
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.15)).tap()
        XCTAssertNotEqual(image.label, before)
        let measured = image.label
        app.buttons["capturePalette"].tap()
        app.collectionViews.buttons["Spectrum"].tap()
        XCTAssertEqual(image.label, measured)
        XCTAssertEqual(image.value as? String, "Palette Spectrum")
        app.buttons["Area"].tap()
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.25)).press(forDuration: 0.2,
            thenDragTo: image.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.65)))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "areaMeasurements").firstMatch.exists)
        app.buttons["Save edits"].tap()
        XCTAssertTrue(app.staticTexts["Edits saved"].waitForExistence(timeout: 10))
        save("gallery-editor-area-and-spectrum")
        app.buttons["exportCapture"].tap()
        app.buttons["Clean image to Photos"].tap()
        allowPhotosIfNeeded()
        XCTAssertTrue(app.staticTexts["Clean image saved to Photos"].waitForExistence(timeout: 10))
        app.buttons["exportCapture"].tap()
        app.buttons["Annotated image to Photos"].tap()
        XCTAssertTrue(app.staticTexts["Annotated image saved to Photos"].waitForExistence(timeout: 10))
        app.buttons["exportCapture"].tap()
        app.buttons["Share clean image"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "ShareSheet.RemoteContainerView").firstMatch.waitForExistence(timeout: 10))
        save("gallery-share-clean-image")
        app.terminate(); app.launchArguments = ["--demo"]; app.launch()
        app.buttons["openGallery"].tap()
        XCTAssertTrue(firstCapture.waitForExistence(timeout: 10)); firstCapture.tap()
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        XCTAssertEqual(image.label, measured)
        XCTAssertEqual(image.value as? String, "Palette Spectrum")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "areaMeasurements").firstMatch.exists)
        app.buttons["exportCapture"].tap()
        app.buttons["Share thermal capture"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "ShareSheet.RemoteContainerView").firstMatch.waitForExistence(timeout: 10))
        save("gallery-share-rich-capture")
    }
    private func allowPhotosIfNeeded() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Allow' AND NOT label CONTAINS[c] 'Don'")).firstMatch
        if allow.waitForExistence(timeout: 3) { allow.tap() }
    }
    func testLowContrastScaleControlsAndFrozenPalette() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-low-contrast", "-fahrenheit", "NO", "-minimumColorSpan", "3", "-scaleSmoothing", "1.2"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let scale = app.descendants(matching: .any).matching(identifier: "colorScale").firstMatch
        XCTAssertTrue(scale.waitForExistence(timeout: 10))
        XCTAssertTrue((scale.value as? String ?? "").contains("Span 3.0 °C"))
        let thermal = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        let temperature = thermal.label
        app.buttons["freeze"].tap()
        let frozenScale = scale.value as? String
        app.buttons["Spectrum"].tap()
        XCTAssertEqual(scale.value as? String, frozenScale)
        XCTAssertEqual(thermal.label, temperature)
        save("low-contrast-spectrum-stable-scale")
        app.buttons["Camera controls and settings"].tap()
        app.sliders["Minimum color span"].adjust(toNormalizedSliderPosition: 1)
        // Slider gestures can finish a step short of their requested normalized endpoint.
        let selectedSpan = try XCTUnwrap(Double((app.sliders["Minimum color span"].value as? String ?? "").components(separatedBy: " ")[0]))
        XCTAssertGreaterThanOrEqual(selectedSpan, 9)
        XCTAssertTrue((scale.value as? String ?? "").contains(String(format: "Span %.1f °C", selectedSpan)))
        XCTAssertEqual(thermal.label, temperature)
        app.buttons["Auto scale"].tap()
        let locked = scale.value as? String
        app.sliders["Minimum color span"].adjust(toNormalizedSliderPosition: 0)
        XCTAssertEqual(scale.value as? String, locked)
        app.buttons["temperatureUnit"].tap()
        app.buttons["Fahrenheit · °F"].tap()
        XCTAssertTrue((scale.value as? String ?? "").contains(String(format: "Span %.1f °F", selectedSpan * 1.8)))
        save("automatic-scale-controls")
    }
    func testSettingsHelpCanBeReadWithoutCamera() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.staticTexts["Demo · simulated temperatures"].waitForExistence(timeout: 10))
        app.buttons["Camera controls and settings"].tap()
        let guide = app.buttons["Understanding temperature compensation"]
        let form = app.collectionViews.firstMatch
        XCTAssertTrue(form.exists)
        for _ in 0..<16 {
            if guide.exists { break }
            // Small drags avoid flinging past a lazily created row in the long form.
            form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.2, thenDragTo: form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        }
        XCTAssertTrue(guide.exists)
        guide.tap()
        let explanation = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Match the material rather than'")).firstMatch
        for _ in 0..<8 {
            if explanation.exists { break }
            form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.2, thenDragTo: form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        }
        XCTAssertTrue(explanation.exists)
        save("temperature-compensation-help")
        XCTAssertFalse(app.staticTexts["Camera video processing"].exists)
    }
    func testDisconnectedDoesNotShowSpinnerWhileSearching() {
        let app = XCUIApplication()
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons.matching(NSPredicate(format: "label == 'Allow' OR label == 'OK'")).firstMatch
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        XCTAssertTrue(app.staticTexts["Camera disconnected"].waitForExistence(timeout: 8))
        // Observe more than one automatic discovery interval with no USB camera.
        XCTAssertFalse(app.progressIndicators["cameraConnectingSpinner"].waitForExistence(timeout: 7))
        XCTAssertFalse(app.staticTexts["A new way to see"].exists)
        save("disconnected-without-spinner")
    }
    private func save(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
