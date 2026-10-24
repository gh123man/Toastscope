import XCTest
import Metal

final class CameraUITests: XCTestCase {
    private func cameraAction(_ identifier: String, in app: XCUIApplication) {
        app.buttons["cameraMenu"].tap()
        let action = app.buttons[identifier]
        XCTAssertTrue(action.waitForExistence(timeout: 3))
        action.tap()
    }
    private func cameraActionLabel(_ identifier: String, in app: XCUIApplication) -> String? {
        app.buttons["cameraMenu"].tap()
        let value = app.buttons[identifier].label
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.05)).tap()
        return value
    }
    private func replaceText(_ field: XCUIElement, with text: String) {
        field.tap()
        let clear = XCUIApplication().buttons[field.identifier + "Clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 3))
        clear.tap()
        field.typeText(text + "\n")
        XCTAssertEqual(field.value as? String, text)
    }

    func testManualScaleRangeAndMenu() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO", "-fahrenheit", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let scale = app.descendants(matching: .any).matching(identifier: "colorScale").firstMatch
        XCTAssertTrue(scale.waitForExistence(timeout: 10))
        app.buttons["cameraMenu"].tap()
        save("camera-actions-menu")
        app.buttons["freeze"].tap()
        let image = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        let measurement = image.label
        cameraAction("toggleScaleLock", in: app)
        cameraAction("editScaleRange", in: app)
        XCTAssertTrue(app.textFields["scaleLow"].waitForExistence(timeout: 5))
        replaceText(app.textFields["scaleLow"], with: "10")
        replaceText(app.textFields["scaleHigh"], with: "50")
        XCTAssertEqual(app.textFields["scaleMidpoint"].value as? String, "30")
        replaceText(app.textFields["scaleMidpoint"], with: "40")
        XCTAssertEqual(app.textFields["scaleLow"].value as? String, "20")
        XCTAssertEqual(app.textFields["scaleHigh"].value as? String, "60")
        app.buttons["Increase midpoint"].tap()
        XCTAssertEqual(app.textFields["scaleLow"].value as? String, "20.5")
        XCTAssertEqual(app.textFields["scaleHigh"].value as? String, "60.5")
        app.buttons["Decrease midpoint"].tap()
        save("manual-scale-range")
        app.buttons["applyScaleRange"].tap()
        let applied = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS '20.0 °C to 60.0 °C'"), object: scale)
        XCTAssertEqual(XCTWaiter.wait(for: [applied], timeout: 5), .completed)
        XCTAssertEqual(image.label, measurement)
        app.buttons["Spectrum"].tap()
        XCTAssertTrue((scale.value as? String ?? "").contains("Span 40.0 °C"))
        cameraAction("editScaleRange", in: app)
        replaceText(app.textFields["scaleHigh"], with: "10")
        XCTAssertFalse(app.buttons["applyScaleRange"].isEnabled)
        XCTAssertTrue(app.staticTexts["scaleRangeError"].exists)
        app.buttons["Cancel"].tap()
        XCTAssertTrue((scale.value as? String ?? "").contains("20.0 °C to 60.0 °C"))
        app.buttons["toggleFullscreen"].tap()
        // Wait for the fullscreen transition before tapping its floating legend.
        XCTAssertTrue(app.buttons["Exit fullscreen"].waitForExistence(timeout: 3))
        scale.tap()
        XCTAssertTrue(app.textFields["scaleHigh"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .portrait
        save("portrait-scale-range")
        app.buttons["Cancel"].tap()
        cameraAction("freeze", in: app)
        XCTAssertTrue((scale.value as? String ?? "").contains("20.0 °C to 60.0 °C"))
        cameraAction("toggleScaleLock", in: app)
        XCTAssertEqual(app.buttons["cameraMenu"].value as? String, "Live. Automatic scale")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "NOT (value CONTAINS '20.0 °C to 60.0 °C')"), object: scale)], timeout: 5), .completed)
    }

    func testManualScaleFahrenheitAndAutomaticMode() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO", "-fahrenheit", "YES"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["cameraMenu"].waitForExistence(timeout: 10))
        cameraAction("editScaleRange", in: app)
        XCTAssertFalse(app.textFields["scaleLow"].isEnabled)
        app.segmentedControls["scaleMode"].buttons["Locked"].tap()
        replaceText(app.textFields["scaleLow"], with: "32")
        replaceText(app.textFields["scaleHigh"], with: "212")
        XCTAssertEqual(app.textFields["scaleMidpoint"].value as? String, "122")
        replaceText(app.textFields["scaleMidpoint"], with: "140")
        XCTAssertEqual(app.textFields["scaleLow"].value as? String, "50")
        XCTAssertEqual(app.textFields["scaleHigh"].value as? String, "230")
        app.buttons["applyScaleRange"].tap()
        let scale = app.descendants(matching: .any).matching(identifier: "colorScale").firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS '50.0 °F to 230.0 °F'"), object: scale)], timeout: 5), .completed)
        cameraAction("editScaleRange", in: app)
        app.segmentedControls["scaleMode"].buttons["Automatic"].tap()
        app.buttons["applyScaleRange"].tap()
        XCTAssertEqual(app.buttons["cameraMenu"].value as? String, "Live. Automatic scale")
    }

    func testLiveMeasurementAreaAndOverlayVisibility() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO", "-showMeasurementOverlays", "YES", "-cameraRotation", "0", "-cameraMirrored", "NO", "-fahrenheit", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let image = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        let region = app.descendants(matching: .any).matching(identifier: "measurementRegion").firstMatch
        let hot = app.staticTexts["hotMarkerTemperature"]
        let cold = app.staticTexts["coldMarkerTemperature"]
        let spot = app.staticTexts["spotMarkerTemperature"]
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        cameraAction("freeze", in: app)
        let entire = image.value as? String, fullHot = hot.label, point = spot.label
        let scale = app.descendants(matching: .any).matching(identifier: "colorScale").firstMatch.value as? String
        cameraAction("measurementArea", in: app)
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.22)).press(forDuration: 0.1,
            thenDragTo: image.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.04)))
        XCTAssertTrue(region.waitForExistence(timeout: 3))
        XCTAssertNotEqual(image.value as? String, entire)
        XCTAssertNotEqual(hot.label, fullHot)
        XCTAssertEqual(spot.label, point, "Drawing an area must not move the spot")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "colorScale").firstMatch.value as? String, scale)
        let scoped = image.value as? String, scopedHot = hot.label, scopedCold = cold.label
        cameraAction("mirrorImage", in: app)
        cameraAction("rotateImage", in: app)
        XCTAssertEqual(image.value as? String, scoped)
        XCTAssertEqual(hot.label, scopedHot); XCTAssertEqual(cold.label, scopedCold)
        save("measurement-area-rotated")
        cameraAction("measurementOverlays", in: app)
        XCTAssertFalse(hot.exists); XCTAssertFalse(cold.exists); XCTAssertFalse(spot.exists); XCTAssertFalse(region.exists)
        XCTAssertEqual(image.value as? String, scoped)
        app.buttons["toggleFullscreen"].tap()
        XCTAssertTrue(app.buttons["cameraMenu"].waitForExistence(timeout: 5))
        XCTAssertFalse(hot.exists)
        cameraAction("measurementOverlays", in: app)
        XCTAssertTrue(hot.waitForExistence(timeout: 3))
        XCTAssertTrue(region.exists)
        cameraAction("measurementOverlays", in: app)
        save("fullscreen-measurement-overlays-hidden")
        app.buttons["saveCapture"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1 captures saved'"), object: app.buttons["saveCapture"])], timeout: 10), .completed)
        app.buttons["openGallery"].tap()
        let capture = app.buttons.matching(identifier: "galleryCapture").firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 10)); capture.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "areaMeasurements").firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["Measurement overlays"].value as? String, "0")
        app.navigationBars.buttons["Gallery"].tap()
        app.buttons["closeGallery"].tap()
        cameraAction("measurementArea", in: app); app.buttons["Clear area"].tap()
        XCTAssertEqual(image.value as? String, entire)
        cameraAction("measurementOverlays", in: app)
        XCTAssertTrue(hot.waitForExistence(timeout: 3)); XCTAssertFalse(region.exists)
        app.buttons["toggleFullscreen"].tap()
        XCUIDevice.shared.orientation = .portrait
        let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width < app.frame.height }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["cameraMenu"].isHittable)
        XCTAssertLessThanOrEqual(app.buttons["cameraMenu"].frame.maxX, app.buttons["saveCapture"].frame.minX)
        save("portrait-measurement-controls")
    }

    func testEditCustomPaletteInPlace() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-reset-palettes", "-burstSuperResolution", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["Iron"].waitForExistence(timeout: 10))
        app.buttons["Iron"].press(forDuration: 1)
        XCTAssertFalse(app.buttons["Edit palette"].exists)
        app.buttons["Clone palette"].tap()
        app.buttons["savePalette"].tap()
        XCTAssertTrue(app.buttons["Iron copy"].waitForExistence(timeout: 5))
        cameraAction("freeze", in: app)
        app.buttons["Iron copy"].press(forDuration: 1)
        app.buttons["Edit palette"].tap()
        XCTAssertEqual(app.textFields["paletteName"].value as? String, "Iron copy")
        app.buttons["Remove color 1"].tap()
        app.buttons["Cancel"].tap()
        app.buttons["managePalettes"].tap()
        XCTAssertFalse(app.buttons["Edit Iron"].exists)
        app.buttons["Edit Iron copy"].tap()
        app.collectionViews.firstMatch.swipeUp()
        XCTAssertTrue(app.buttons["Remove color 6"].exists, "Cancel must leave colors unchanged")
        app.collectionViews.firstMatch.swipeDown()
        replaceText(app.textFields["paletteName"], with: "Edited colors")
        app.buttons["Remove color 1"].tap()
        save("edit-custom-palette")
        app.buttons["savePalette"].tap()
        XCTAssertTrue(app.buttons["Edit Edited colors"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder'")).count, 7)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Edited colors"].isSelected)
        XCTAssertFalse(app.buttons["Iron copy"].exists)
        // Saving the frozen image must use the edited palette, too.
        app.buttons["saveCapture"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1 captures saved'"), object: app.buttons["saveCapture"])], timeout: 10), .completed)
        app.terminate()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Edited colors"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Edited colors"].isSelected)
        app.buttons["Edited colors"].press(forDuration: 1)
        app.buttons["Edit palette"].tap()
        app.collectionViews.firstMatch.swipeUp()
        XCTAssertTrue(app.buttons["Remove color 5"].exists)
        XCTAssertFalse(app.buttons["Remove color 6"].exists)
        app.buttons["Cancel"].tap()
        app.buttons["openGallery"].tap()
        let capture = app.buttons.matching(identifier: "galleryCapture").firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 10)); capture.tap()
        let image = app.descendants(matching: .any).matching(identifier: "captureImage").firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        XCTAssertEqual(image.value as? String, "Palette Edited colors")
        app.navigationBars.buttons["Gallery"].tap()
        app.buttons["closeGallery"].tap()
        app.buttons["Edited colors"].press(forDuration: 1)
        app.buttons["Edit palette"].tap()
        replaceText(app.textFields["paletteName"], with: "Current colors")
        app.buttons["Remove color 1"].tap()
        app.buttons["savePalette"].tap()
        app.buttons["openGallery"].tap()
        XCTAssertTrue(capture.waitForExistence(timeout: 5)); capture.tap()
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        XCTAssertEqual(image.value as? String, "Palette Edited colors")
        app.buttons["capturePalette"].tap()
        XCTAssertTrue(app.buttons["Edited colors (saved)"].exists)
        app.collectionViews.buttons["Current colors"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Palette Current colors'"), object: image)], timeout: 5), .completed)
    }

    func testCloneDefaultPaletteAndProtectOriginal() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-reset-palettes", "-burstSuperResolution", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["Iron"].waitForExistence(timeout: 10))
        app.buttons["Iron"].press(forDuration: 1)
        XCTAssertFalse(app.buttons["Delete palette"].exists)
        app.buttons["Clone palette"].tap()
        XCTAssertEqual(app.textFields["paletteName"].value as? String, "Iron copy")
        app.buttons["Cancel"].tap()
        XCTAssertFalse(app.buttons["Iron copy"].exists)
        XCTAssertTrue(app.buttons["Iron"].isSelected)
        app.buttons["managePalettes"].tap()
        XCTAssertTrue(app.buttons["Clone Iron"].waitForExistence(timeout: 5))
        save("protected-default-palettes")
        app.buttons["Clone Iron"].tap()
        XCTAssertEqual(app.textFields["paletteName"].value as? String, "Iron copy")
        app.buttons["Remove color 1"].tap()
        app.buttons["savePalette"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Iron copy"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Iron copy"].isSelected)
        app.terminate()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Iron copy"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Iron copy"].isSelected)
        app.buttons["Iron copy"].press(forDuration: 1)
        app.buttons["Delete palette"].tap()
        XCTAssertFalse(app.buttons["Iron copy"].exists)
        XCTAssertTrue(app.buttons["Iron"].isSelected)
    }

    func testCustomPaletteCreationPersistenceAndCaptureAfterDeletion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-reset-palettes", "-burstSuperResolution", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["addPalette"].waitForExistence(timeout: 10))
        app.scrollViews["paletteStrip"].swipeLeft()
        app.buttons["addPalette"].tap()
        XCTAssertFalse(app.buttons["savePalette"].isEnabled)
        let name = app.textFields["paletteName"]
        name.tap(); name.typeText("Test Sunset\n")
        app.buttons["Add color"].tap()
        app.collectionViews.firstMatch.swipeUp()
        app.buttons["Reverse colors"].tap()
        app.collectionViews.firstMatch.swipeDown()
        save("custom-palette-editor")
        app.buttons["savePalette"].tap()
        XCTAssertTrue(app.buttons["Test Sunset"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Test Sunset"].isSelected)
        app.buttons["saveCapture"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1 captures saved'"), object: app.buttons["saveCapture"])], timeout: 10), .completed)
        app.terminate()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Test Sunset"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Test Sunset"].isSelected)
        app.buttons["managePalettes"].tap()
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder'"))
        XCTAssertEqual(handles.count, 7)
        handles.element(boundBy: 6).press(forDuration: 0.5, thenDragTo: handles.element(boundBy: 0))
        save("palette-manager")
        app.buttons["Done"].tap()
        XCTAssertLessThan(app.buttons["Test Sunset"].frame.minX, app.buttons["Iron"].frame.minX)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Test Sunset"].waitForExistence(timeout: 10))
        XCTAssertLessThan(app.buttons["Test Sunset"].frame.minX, app.buttons["Iron"].frame.minX)
        app.buttons["Test Sunset"].press(forDuration: 1)
        app.buttons["Delete palette"].tap()
        XCTAssertFalse(app.buttons["Test Sunset"].exists)
        XCTAssertTrue(app.buttons["Iron"].isSelected)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Iron"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Test Sunset"].exists)
        XCTAssertTrue(app.buttons["Iron"].isSelected)
        app.buttons["openGallery"].tap()
        let capture = app.buttons.matching(identifier: "galleryCapture").firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 10)); capture.tap()
        let image = app.descendants(matching: .any).matching(identifier: "captureImage").firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        XCTAssertEqual(image.value as? String, "Palette Test Sunset")
        save("saved-custom-palette-after-deletion")
    }

    func testBurstSuperResolutionSettingsAndFrozenRecoloring() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-burst", "-burstSuperResolution", "YES", "-fahrenheit", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let thermal = app.descendants(matching:.any).matching(identifier:"thermalImage").firstMatch
        XCTAssertTrue(thermal.waitForExistence(timeout:20))
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsProcessing"].tap()
        let toggle = app.switches["burstSuperResolution"]
        XCTAssertTrue(toggle.waitForExistence(timeout:5))
        let status = app.staticTexts["burstSuperResolutionStatus"]
        let reconstructed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS ' ms'"),object:status)
        XCTAssertEqual(XCTWaiter.wait(for:[reconstructed],timeout:30),.completed)
        // Some simulator runtimes expose only 16 KiB of threadgroup memory; the
        // exact full-frame registration needs 32 KiB and must use CPU fallback there.
        if let device = MTLCreateSystemDefaultDevice(), device.maxThreadgroupMemoryLength >= 32768 {
            XCTAssertTrue(status.label.contains("GPU"),"A capable device must exercise Metal")
        } else {
            XCTAssertTrue(status.label.contains("CPU fallback"),"Unsupported devices must retain the reference preview")
        }
        XCTAssertEqual(toggle.value as? String,"1")
        XCTAssertFalse(app.switches["temporalUpscaling"].isEnabled)
        let reconstructedStatus = status.label
        app.buttons["Close camera controls"].tap()
        cameraAction("freeze", in: app)
        let measured = thermal.label
        app.buttons["Arctic"].tap()
        XCTAssertEqual(thermal.label,measured)
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsProcessing"].tap()
        XCTAssertEqual(status.label,reconstructedStatus,"Frozen palette edits must retain the reconstructed plane")
        save("burst-super-resolution-frozen")
        toggle.tap()
        XCTAssertEqual(thermal.label,measured)
        toggle.tap()
        app.terminate()
        app.launchArguments = ["--demo", "--demo-burst"]
        app.launch()
        XCTAssertTrue(thermal.waitForExistence(timeout:20))
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsProcessing"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout:5))
        XCTAssertEqual(toggle.value as? String,"1","The switch must persist across launches")
        toggle.tap()
    }

    func testDefaultSuperSamplingAndSnapshotComparison() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-burst", "--demo-reset-enhancements", "-fahrenheit", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["Camera controls and settings"].waitForExistence(timeout: 10))
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsProcessing"].tap()
        XCTAssertEqual(app.switches["burstSuperResolution"].value as? String, "1")
        XCTAssertEqual(app.switches["temporalUpscaling"].value as? String, "0")
        let status = app.staticTexts["burstSuperResolutionStatus"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS ' ms'"), object: status)], timeout: 30), .completed)
        save("enhancements-live-status")
        app.buttons["Close camera controls"].tap()
        cameraAction("freeze", in: app)
        app.buttons["saveCapture"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1 captures saved'"), object: app.buttons["saveCapture"])], timeout: 10), .completed)
        app.buttons["openGallery"].tap()
        let first = app.buttons.matching(identifier: "galleryCapture").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10)); first.tap()
        let sampling = app.switches["captureSampling"]
        XCTAssertTrue(sampling.waitForExistence(timeout: 10))
        let resolution = app.staticTexts["captureResolution"]
        func expectResolution(_ text: String) {
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", text), object: resolution)], timeout: 10), .completed)
        }
        expectResolution("512 × 384")
        let image = app.descendants(matching: .any).matching(identifier: "captureImage").firstMatch
        let measurement = image.label
        XCTAssertGreaterThanOrEqual(sampling.frame.minX, image.frame.maxX, "Super-sampling belongs in the sidebar")
        sampling.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); expectResolution("256 × 192")
        XCTAssertEqual(image.label, measurement)
        save("snapshot-raw")
        sampling.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); expectResolution("512 × 384")
        app.buttons["capturePalette"].tap(); app.collectionViews.buttons["Spectrum"].tap()
        XCTAssertEqual(image.label, measurement)
        expectResolution("512 × 384")
        save("snapshot-super-sampled")
        app.buttons["exportCapture"].tap(); app.buttons["Clean image to Photos"].tap()
        allowPhotosIfNeeded()
        XCTAssertTrue(app.staticTexts["Clean image saved to Photos"].waitForExistence(timeout: 10))
        sampling.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); expectResolution("256 × 192")
        app.buttons["exportCapture"].tap(); app.buttons["Clean image to Photos"].tap()
        XCTAssertTrue(app.staticTexts["Clean image saved to Photos"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Save edits"].exists)
        app.navigationBars.buttons["Gallery"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        XCTAssertTrue(sampling.waitForExistence(timeout: 10)); expectResolution("256 × 192")
        app.terminate(); app.launchArguments = ["--demo"]; app.launch()
        XCTAssertTrue(app.buttons["openGallery"].waitForExistence(timeout: 10)); app.buttons["openGallery"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10)); first.tap()
        XCTAssertTrue(sampling.waitForExistence(timeout: 10)); expectResolution("256 × 192")
        XCTAssertEqual(sampling.value as? String, "0")
        XCTAssertEqual(image.label, measurement)
        sampling.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); expectResolution("512 × 384")
        app.buttons["exportCapture"].tap(); app.buttons["Share thermal capture"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "ShareSheet.RemoteContainerView").firstMatch.waitForExistence(timeout: 10))
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Camera controls and settings"].waitForExistence(timeout: 10))
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsProcessing"].tap()
        let burstSwitch = app.switches["burstSuperResolution"]
        XCTAssertTrue(burstSwitch.waitForExistence(timeout: 5))
        burstSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(burstSwitch.value as? String, "0")
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Camera controls and settings"].waitForExistence(timeout: 10))
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsProcessing"].tap()
        XCTAssertEqual(app.switches["burstSuperResolution"].value as? String, "0", "Saved off must override the new default")
    }

    func testTemporalUpscalingTogglePreservesMeasurements() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO", "-temporalUpscaling", "NO", "-fahrenheit", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let thermal = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        XCTAssertTrue(thermal.waitForExistence(timeout: 10))
        cameraAction("freeze", in: app)
        let measured = thermal.label
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsProcessing"].tap()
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
        // Persist an explicit off choice, independent of this launch's argument domain.
        let burst = app.switches["burstSuperResolution"]
        burst.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        burst.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(burst.value as? String, "0")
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
        app.buttons["settingsProcessing"].tap()
        for _ in 0..<6 {
            if toggle.exists { break }
            form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.2, thenDragTo: form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        }
        XCTAssertEqual(burst.value as? String, "0", "An explicit off choice must override the new default")
        XCTAssertTrue(toggle.isEnabled)
        XCTAssertEqual(toggle.value as? String, "1", "The preference must survive relaunch")
        toggle.tap() // Leave an explicit off preference for other UI tests.
    }

    func testCameraLayoutAndDisplayTools() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-reset-palettes", "-fahrenheit", "NO", "-cameraRotation", "0", "-cameraMirrored", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.staticTexts["Demo · simulated temperatures"].waitForExistence(timeout: 10))
        let thermal = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        XCTAssertTrue(thermal.exists)
        XCTAssertTrue(app.buttons["Iron"].isSelected)
        XCTAssertLessThan(app.buttons["Iron"].frame.minX, app.buttons["Spectrum"].frame.minX)
        XCTAssertLessThan(app.buttons["Spectrum"].frame.minX, app.buttons["Amber"].frame.minX)
        XCTAssertFalse(app.staticTexts["DEMO"].exists)
        XCTAssertEqual(app.buttons["cameraMenu"].value as? String, "Live. Automatic scale")
        XCTAssertTrue(app.staticTexts["hotMarkerTemperature"].exists)
        XCTAssertTrue(app.staticTexts["coldMarkerTemperature"].exists)
        XCTAssertGreaterThan(thermal.frame.width, thermal.frame.height)
        save("landscape-live-iron-default")
        cameraAction("freeze", in: app)
        XCTAssertEqual(app.buttons["cameraMenu"].value as? String, "Frozen. Automatic scale")
        let previousTemperature = thermal.label
        thermal.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.15)).tap()
        XCTAssertNotEqual(thermal.label, previousTemperature)
        let measuredPixel = thermal.label
        cameraAction("mirrorImage", in: app)
        XCTAssertEqual(cameraActionLabel("mirrorImage", in: app), "Turn off mirroring")
        XCTAssertEqual(thermal.label, measuredPixel)
        thermal.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.15)).tap()
        XCTAssertEqual(thermal.label, measuredPixel)
        XCTAssertFalse(app.staticTexts["Rotate"].exists)
        save("mirrored-standard-camera")
        cameraAction("rotateImage", in: app)
        let quarterTurn = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in thermal.frame.width < thermal.frame.height * 0.9 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [quarterTurn], timeout: 5), .completed)
        XCTAssertEqual(thermal.label, measuredPixel)
        XCTAssertEqual(cameraActionLabel("rotateImage", in: app), "Rotate clockwise. Current rotation 90 degrees")
        save("manual-rotation-frozen")
        cameraAction("rotateImage", in: app)
        let halfTurn = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in thermal.frame.width > thermal.frame.height * 1.1 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [halfTurn], timeout: 5), .completed)
        XCTAssertEqual(thermal.label, measuredPixel)
        cameraAction("rotateImage", in: app); cameraAction("rotateImage", in: app)
        XCTAssertEqual(cameraActionLabel("rotateImage", in: app), "Rotate clockwise. Current rotation 0 degrees")
        XCTAssertEqual(thermal.label, measuredPixel)
        app.buttons["Iron"].tap()
        save("iron-blue-cold-end")
        app.buttons["Arctic"].tap()
        cameraAction("toggleScaleLock", in: app)
        XCTAssertTrue((app.buttons["cameraMenu"].value as? String ?? "").contains("Scale locked"))
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsDisplay"].tap()
        XCTAssertTrue(app.buttons["Close camera controls"].waitForExistence(timeout: 3))
        let modal = app.descendants(matching: .any).matching(identifier: "cameraControlsModal").firstMatch
        XCTAssertTrue(modal.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "cameraControlsPanel").firstMatch.exists)
        save("landscape-modal-controls")
        XCTAssertTrue(app.staticTexts["Changes displayed units only. The camera measurement stays the same."].exists)
        XCTAssertFalse(app.staticTexts["Camera video processing"].exists)
        app.buttons["temperatureUnit"].tap()
        app.buttons["Fahrenheit · °F"].tap()
        XCTAssertTrue(thermal.label.contains("°F"))
        XCUIDevice.shared.orientation = .portrait
        let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width < app.frame.height }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 5), .completed)
        XCTAssertTrue(modal.exists, "An open settings sheet stays modal through rotation")
        save("portrait-modal-controls")
        app.buttons["Close camera controls"].tap()
        // A frozen capture retains its orientation when the iPad moves.
        XCTAssertGreaterThan(thermal.frame.width, thermal.frame.height)
        cameraAction("freeze", in: app)
        let portraitAspect = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in thermal.frame.width < thermal.frame.height }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portraitAspect], timeout: 5), .completed)
        save("portrait-live")
        let shutterPosition = app.buttons["saveCapture"].frame
        app.buttons["saveCapture"].tap()
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1 captures saved"), object: app.buttons["saveCapture"])
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 10), .completed)
        XCTAssertFalse(app.staticTexts["Saved to gallery"].exists)
        XCTAssertEqual(app.buttons["saveCapture"].frame.minY, shutterPosition.minY, accuracy: 1)
        XCTAssertEqual(app.buttons["openGallery"].label, "Gallery. Most recent capture")
        XCTAssertGreaterThan(app.buttons["openGallery"].frame.midX, app.buttons["saveCapture"].frame.midX)
        XCTAssertEqual(app.buttons["openGallery"].frame.midY, app.buttons["saveCapture"].frame.midY, accuracy: 12)
        save("capture-saved-to-gallery")
        app.terminate()
        app.launchArguments = ["--demo"]
        app.launch()
        XCTAssertTrue(app.buttons["Arctic"].waitForExistence(timeout: 10))
        XCTAssertEqual(cameraActionLabel("mirrorImage", in: app), "Turn off mirroring")
        XCTAssertTrue(app.buttons["Arctic"].isSelected, "A later palette choice must survive relaunch after selecting it.")
    }
    func testFullscreenCameraCaptureAndGallery() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-fahrenheit", "NO", "-cameraRotation", "0", "-cameraMirrored", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["toggleFullscreen"].waitForExistence(timeout: 10))
        let image = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        let standardWidth = image.frame.width
        app.buttons["toggleFullscreen"].tap()
        XCTAssertTrue(app.buttons["Exit fullscreen"].exists)
        XCTAssertFalse(app.buttons["Camera controls and settings"].exists)
        XCTAssertFalse(app.buttons["Iron"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "cameraControlsPanel").firstMatch.exists)
        XCTAssertGreaterThan(image.frame.width, standardWidth)
        XCTAssertTrue(app.staticTexts["hotMarkerTemperature"].exists)
        XCTAssertTrue(app.staticTexts["coldMarkerTemperature"].exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "colorScale").firstMatch.exists)
        cameraAction("freeze", in: app)
        let before = image.label
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.25)).tap()
        XCTAssertNotEqual(image.label, before)
        let measurement = image.label
        cameraAction("mirrorImage", in: app)
        XCTAssertEqual(cameraActionLabel("mirrorImage", in: app), "Turn off mirroring")
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.25)).tap()
        XCTAssertEqual(image.label, measurement)
        cameraAction("toggleScaleLock", in: app)
        XCTAssertTrue((app.buttons["cameraMenu"].value as? String ?? "").contains("Scale locked"))
        save("fullscreen-landscape")
        cameraAction("rotateImage", in: app)
        let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in image.frame.width < image.frame.height * 0.9 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 5), .completed)
        XCTAssertEqual(image.label, measurement)
        XCUIDevice.shared.orientation = .portrait
        let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width < app.frame.height }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["saveCapture"].isHittable)
        XCTAssertTrue(app.buttons["openGallery"].isHittable)
        save("fullscreen-portrait")
        let shutterPosition = app.buttons["saveCapture"].frame
        app.buttons["saveCapture"].tap()
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1 captures saved"), object: app.buttons["saveCapture"])
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 10), .completed)
        XCTAssertEqual(app.buttons["saveCapture"].frame.minY, shutterPosition.minY, accuracy: 1)
        app.buttons["openGallery"].tap()
        XCTAssertTrue(app.buttons["closeGallery"].waitForExistence(timeout: 5))
        app.buttons["closeGallery"].tap()
        XCTAssertTrue(app.buttons["Exit fullscreen"].waitForExistence(timeout: 5))
        XCTAssertEqual(image.label, measurement)
        app.buttons["toggleFullscreen"].tap()
        XCTAssertTrue(app.buttons["Camera controls and settings"].exists)
        XCTAssertTrue(app.buttons["Iron"].exists)
        XCTAssertFalse(app.buttons["Close camera controls"].exists)
    }
    func testGalleryRetainsMeasurementsEditsAndExports() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-fahrenheit", "NO", "--demo-reset-palettes", "-cameraMirrored", "YES"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["saveCapture"].waitForExistence(timeout: 10))
        let shutterPosition = app.buttons["saveCapture"].frame
        app.buttons["saveCapture"].tap()
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1 captures saved"), object: app.buttons["saveCapture"])
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 10), .completed)
        XCTAssertFalse(app.staticTexts["Saved to gallery"].exists)
        XCTAssertEqual(app.buttons["saveCapture"].frame.minY, shutterPosition.minY, accuracy: 1)
        app.buttons["openGallery"].tap()
        let firstCapture = app.buttons.matching(identifier: "galleryCapture").firstMatch
        XCTAssertTrue(firstCapture.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["galleryDayHeader"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Full temperature data'")).firstMatch.exists)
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
        XCTAssertFalse(app.buttons["Save edits"].exists)
        app.navigationBars.buttons["Gallery"].tap()
        XCTAssertTrue(firstCapture.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Save and return"].exists)
        firstCapture.tap()
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        XCTAssertEqual(image.label, measured)
        XCTAssertEqual(image.value as? String, "Palette Spectrum")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "areaMeasurements").firstMatch.exists)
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
        cameraAction("freeze", in: app)
        let frozenScale = scale.value as? String
        app.buttons["Spectrum"].tap()
        XCTAssertEqual(scale.value as? String, frozenScale)
        XCTAssertEqual(thermal.label, temperature)
        save("low-contrast-spectrum-stable-scale")
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsProcessing"].tap()
        app.sliders["Minimum color span"].adjust(toNormalizedSliderPosition: 1)
        // Slider gestures can finish a step short of their requested normalized endpoint.
        let selectedSpan = try XCTUnwrap(Double((app.sliders["Minimum color span"].value as? String ?? "").components(separatedBy: " ")[0]))
        XCTAssertGreaterThanOrEqual(selectedSpan, 9)
        XCTAssertTrue((scale.value as? String ?? "").contains(String(format: "Span %.1f °C", selectedSpan)))
        XCTAssertEqual(thermal.label, temperature)
        app.buttons["Close camera controls"].tap()
        cameraAction("toggleScaleLock", in: app)
        let locked = scale.value as? String
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsProcessing"].tap()
        app.sliders["Minimum color span"].adjust(toNormalizedSliderPosition: 0)
        XCTAssertEqual(scale.value as? String, locked)
        app.navigationBars.buttons["Settings"].tap()
        app.buttons["settingsDisplay"].tap()
        app.buttons["temperatureUnit"].tap()
        app.buttons["Fahrenheit · °F"].tap()
        XCTAssertTrue((scale.value as? String ?? "").contains(String(format: "Span %.1f °F", selectedSpan * 1.8)))
        save("automatic-scale-controls")
    }
    func testAdaptiveSettingsPresentation() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["Camera controls and settings"].waitForExistence(timeout: 10))
        let compact = app.frame.width < 800 || app.frame.height < 700
        let image = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        let originalFrame = image.frame
        let inline = app.descendants(matching: .any).matching(identifier: "cameraControlsPanel").firstMatch
        let modal = app.descendants(matching: .any).matching(identifier: "cameraControlsModal").firstMatch
        app.buttons["Camera controls and settings"].tap()
        XCTAssertTrue((compact ? modal : inline).waitForExistence(timeout: 5))
        if !compact {
            XCTAssertGreaterThanOrEqual(inline.frame.minX, image.frame.maxX)
        }
        save(compact ? "settings-compact-modal" : "settings-roomy-portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(modal.waitForExistence(timeout: 5))
        XCTAssertFalse(inline.exists)
        app.buttons["settingsDisplay"].tap()
        XCTAssertTrue(app.buttons["temperatureUnit"].isHittable)
        save("settings-landscape-modal")
        app.buttons["Close camera controls"].tap()
        XCTAssertFalse(modal.exists)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["Camera controls and settings"].waitForExistence(timeout: 5))
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(image.frame.width - originalFrame.width) < 1 && abs(image.frame.height - originalFrame.height) < 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 5), .completed)
    }

    func testSettingsCategoriesAndNativeNavigation() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["Camera controls and settings"].waitForExistence(timeout: 10))
        app.buttons["Camera controls and settings"].tap()
        for category in ["settingsCamera", "settingsProcessing", "settingsDisplay", "settingsConnection", "settingsHelp"] {
            XCTAssertTrue(app.buttons[category].isHittable)
        }
        XCTAssertFalse(app.switches["burstSuperResolution"].exists)
        save("settings-categories")
        app.buttons["settingsCamera"].tap()
        app.buttons["settingsMeasurement"].tap()
        XCTAssertTrue(app.staticTexts["Connect the camera to adjust measurement settings."].exists)
        app.navigationBars.buttons["Camera Controls"].tap()
        app.buttons["settingsShutter"].tap()
        XCTAssertFalse(app.buttons["Correct sensor now"].isEnabled)
        XCTAssertTrue(app.buttons["Close camera controls"].exists)
        save("settings-shutter")
        app.navigationBars.buttons["Camera Controls"].tap()
        app.navigationBars.buttons["Settings"].tap()
        app.buttons["settingsConnection"].tap()
        app.buttons["Diagnostics"].tap()
        XCTAssertTrue(app.navigationBars["Diagnostics"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.navigationBars.buttons["Settings"].tap()
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["settingsDisplay"].waitForExistence(timeout: 5))
        app.buttons["settingsDisplay"].tap()
        XCTAssertTrue(app.buttons["temperatureUnit"].isHittable)
        save("settings-display-portrait")
        app.buttons["Close camera controls"].tap()
        XCTAssertFalse(app.buttons["temperatureUnit"].exists)
    }

    func testSettingsHelpCanBeReadWithoutCamera() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.staticTexts["Demo · simulated temperatures"].waitForExistence(timeout: 10))
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsHelp"].tap()
        app.buttons["Temperature compensation"].tap()
        let explanation = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Match the material rather than'")).firstMatch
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
