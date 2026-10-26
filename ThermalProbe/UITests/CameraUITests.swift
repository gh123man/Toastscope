import XCTest
import Metal
import UIKit

final class CameraUITests: XCTestCase {
    func testGalleryPhotoUsesSharedScaleAndPersistsEdits() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO", "-fahrenheit", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft; app.launch()
        let shutter = app.buttons["saveCapture"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10)); shutter.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1 captures saved'"), object: shutter)], timeout: 10), .completed)
        app.buttons["openGallery"].tap()
        let photo = app.buttons.matching(identifier: "galleryCapture").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10)); photo.tap()
        let image = app.descendants(matching: .any).matching(identifier: "captureImage").firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        let measurement = image.label
        let scale = app.descendants(matching: .any).matching(identifier: "capture.colorScale").firstMatch
        XCTAssertTrue(app.buttons["capture.toggleScaleLock"].isHittable)
        app.buttons["capture.editScaleRange"].tap()
        enterScale("Low", "10", in: app, prefix: "capture."); enterScale("High", "50", in: app, prefix: "capture."); enterScale("Midpoint", "40", in: app, prefix: "capture.")
        XCTAssertTrue((scale.value as? String ?? "").contains("20.0 °C to 60.0 °C"))
        XCTAssertEqual(app.buttons["capture.toggleScaleLock"].value as? String, "Locked")
        XCTAssertEqual(image.label, measurement)
        XCTAssertLessThanOrEqual(image.frame.maxX, scale.frame.minX)
        save("photo-shared-scale-editor")
        app.buttons["capture.editScaleRange"].tap()
        XCTAssertTrue(app.staticTexts["capture.scaleHighLabel"].exists)
        app.navigationBars.buttons["Gallery"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 10)); photo.tap()
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        XCTAssertTrue((scale.value as? String ?? "").contains("20.0 °C to 60.0 °C"))
        app.buttons["capture.toggleScaleLock"].tap()
        XCTAssertEqual(app.buttons["capture.toggleScaleLock"].value as? String, "Automatic")
        app.navigationBars.buttons["Gallery"].tap(); photo.tap()
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["capture.toggleScaleLock"].value as? String, "Automatic")
    }

    func testVideoSharedScaleAndPaletteRefreshFilmstrip() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-live", "-burstSuperResolution", "NO", "-fahrenheit", "NO", "--demo-reset-palettes", "--video-interaction-diagnostics"]
        XCUIDevice.shared.orientation = .landscapeLeft; app.launch()
        XCTAssertTrue(app.segmentedControls["captureMode"].waitForExistence(timeout: 10))
        app.segmentedControls["captureMode"].buttons["Video"].tap()
        let record = app.buttons["recordVideo"]; record.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (Int((record.value as? String ?? "").split(separator: " ").first ?? "0") ?? 0) >= 35
        }, object: nil)], timeout: 15), .completed)
        record.tap(); XCTAssertTrue(app.segmentedControls["captureMode"].waitForExistence(timeout: 10))
        app.buttons["openGallery"].tap()
        let video = app.buttons.matching(identifier: "galleryVideo").firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 10)); video.tap()
        let timeline = app.sliders["videoTimeline"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 10))
        timeline.adjust(toNormalizedSliderPosition: 0.65)
        let scale = app.descendants(matching: .any).matching(identifier: "video.colorScale").firstMatch
        app.buttons["video.editScaleRange"].tap()
        enterScale("Low", "10", in: app, prefix: "video."); enterScale("High", "50", in: app, prefix: "video."); enterScale("Midpoint", "40", in: app, prefix: "video.")
        XCTAssertTrue((scale.value as? String ?? "").contains("20.0 °C to 60.0 °C"))
        app.buttons["video.editScaleRange"].tap()
        timeline.adjust(toNormalizedSliderPosition: 0.2)
        XCTAssertTrue((scale.value as? String ?? "").contains("20.0 °C to 60.0 °C"))
        let position = timeline.value as? String
        app.buttons["videoPalette"].tap(); app.collectionViews.buttons["Spectrum"].tap()
        let strip = app.staticTexts["videoThumbnailDiagnostics"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let entries = strip.label.split(separator: ";")
            return entries.count == 12 && entries.allSatisfy { $0 == "Spectrum:20.0:60.0" }
        }, object: nil)], timeout: 10), .completed)
        XCTAssertEqual(timeline.value as? String, position)
        save("recording-spectrum-filmstrip-and-scale")
        app.buttons["video.toggleScaleLock"].tap()
        XCTAssertEqual(app.buttons["video.toggleScaleLock"].value as? String, "Automatic")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !(scale.value as? String ?? "").contains("20.0 °C to 60.0 °C")
        }, object: nil)], timeout: 5), .completed)
        app.buttons["videoRecordedAppearance"].tap()
        XCTAssertEqual(app.buttons["video.toggleScaleLock"].value as? String, "Recorded")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let entries = strip.label.split(separator: ";")
            return entries.count == 12 && entries.allSatisfy { $0.hasPrefix("Iron:") }
        }, object: nil)], timeout: 10), .completed)
    }

    func testLiveScrubbingCrosshairAndMixedGallery() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-live", "-burstSuperResolution", "NO", "--video-interaction-diagnostics"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let savePhoto = app.buttons["saveCapture"]
        XCTAssertTrue(savePhoto.waitForExistence(timeout: 10))
        savePhoto.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1 captures saved'"), object: savePhoto)], timeout: 10), .completed)
        app.segmentedControls["captureMode"].buttons["Video"].tap()
        let record = app.buttons["recordVideo"]
        record.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (Int((record.value as? String ?? "").split(separator: " ").first ?? "0") ?? 0) >= 50
        }, object: nil)], timeout: 15), .completed)
        record.tap()
        XCTAssertTrue(app.segmentedControls["captureMode"].waitForExistence(timeout: 10))
        app.segmentedControls["captureMode"].buttons["Photo"].tap()
        savePhoto.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '2 captures saved'"), object: savePhoto)], timeout: 10), .completed)
        app.buttons["openGallery"].tap()
        let video = app.buttons.matching(identifier: "galleryVideo").firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 10))
        let photos = app.buttons.matching(identifier: "galleryCapture")
        func precedes(_ left: XCUIElement, _ right: XCUIElement) -> Bool {
            abs(left.frame.minY - right.frame.minY) < 5 ? left.frame.minX < right.frame.minX : left.frame.minY < right.frame.minY
        }
        XCTAssertTrue(precedes(photos.element(boundBy: 0), video), "New photo belongs before the video")
        XCTAssertTrue(precedes(video, photos.element(boundBy: 1)), "Video belongs between the two photos")
        XCTAssertFalse(app.staticTexts["Recordings"].exists)
        save("mixed-photo-video-gallery")
        video.tap()
        XCTAssertTrue(app.sliders["videoTimeline"].waitForExistence(timeout: 10))
        let sampling = app.switches["videoSuperSampling"]
        sampling.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let timeline = app.sliders["videoTimeline"]
        let start = timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        let end = timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        let diagnostics = app.staticTexts["videoInteractionDiagnostics"]
        func metrics() -> [Double] { diagnostics.label.split(separator: ",").compactMap { Double($0) } }
        XCTAssertGreaterThanOrEqual(metrics().first ?? 0, 3, "Several actual image frames must publish before finger-up")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let values = metrics()
            return values.count == 4 && abs(values[2] - values[3]) < 0.001 &&
                !app.staticTexts["videoProcessingStatus"].label.contains("refining")
        }, object: nil)], timeout: 30), .completed)
        XCTAssertEqual(app.staticTexts["videoResolution"].label, "512 × 384")
        let renders = metrics()[1]
        let spot = app.staticTexts["videoSpot"], originalSpot = spot.label
        let image = app.descendants(matching: .any).matching(identifier: "videoImage").firstMatch
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.15)).tap()
        XCTAssertNotEqual(spot.label, originalSpot)
        XCTAssertEqual(metrics()[1], renders, "Moving the point must not reconstruct or republish the image")
        save("live-filmstrip-super-sampled-preview")
        end.press(forDuration: 0.1, thenDragTo: start, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertGreaterThanOrEqual(metrics()[0], 3, "Reverse scrubbing must also preview before finger-up")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let values = metrics(); return values.count == 4 && abs(values[2] - values[3]) < 0.001
        }, object: nil)], timeout: 10), .completed)
    }
    func testRecordingFinishesWhenAppBackgrounds() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-live", "-burstSuperResolution", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.segmentedControls["captureMode"].waitForExistence(timeout: 10))
        let mode = app.segmentedControls["captureMode"]
        XCTAssertLessThanOrEqual(mode.frame.maxY, app.buttons["saveCapture"].frame.minY)
        mode.buttons["Video"].tap(); app.buttons["recordVideo"].tap()
        XCTAssertTrue(app.staticTexts["recordingStatus"].waitForExistence(timeout: 3))
        app.buttons["cameraMenu"].tap()
        XCTAssertTrue(app.buttons["freeze"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["freeze"].isEnabled)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.segmentedControls["captureMode"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["openGallery"].isEnabled)
        app.buttons["openGallery"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "galleryVideo").firstMatch.waitForExistence(timeout: 10))
    }
    func testRawVideoRecordingPlaybackAndSuperSampledExport() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-live", "-burstSuperResolution", "NO", "-showMeasurementOverlays", "YES"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["saveCapture"].waitForExistence(timeout: 10))
        app.segmentedControls["captureMode"].buttons["Video"].tap()
        let record = app.buttons["recordVideo"]
        XCTAssertTrue(record.isEnabled); record.tap()
        XCTAssertTrue(app.staticTexts["recordingStatus"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["openGallery"].isEnabled)
        let frames = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let count = Int((record.value as? String ?? "").split(separator: " ").first ?? "0") ?? 0
            return count >= 15
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [frames], timeout: 10), .completed)
        record.tap()
        XCTAssertTrue(app.segmentedControls["captureMode"].waitForExistence(timeout: 10))
        app.terminate()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["openGallery"].waitForExistence(timeout: 10))
        app.buttons["openGallery"].tap()
        let video = app.buttons.matching(identifier: "galleryVideo").firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 10)); video.tap()
        let resolution = app.staticTexts["videoResolution"]
        XCTAssertTrue(resolution.waitForExistence(timeout: 10))
        XCTAssertEqual(resolution.label, "256 × 192")
        app.buttons["videoPlayPause"].tap()
        XCTAssertTrue(app.buttons["Pause recording"].waitForExistence(timeout: 3))
        app.buttons["videoPlayPause"].tap()
        app.sliders["videoTimeline"].adjust(toNormalizedSliderPosition: 0.8)
        let sampling = app.switches["videoSuperSampling"]
        sampling.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let enhanced = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '512 × 384'"), object: resolution)
        XCTAssertEqual(XCTWaiter.wait(for: [enhanced], timeout: 30), .completed)
        XCTAssertTrue(app.staticTexts["videoSpot"].exists)
        save("thermal-video-super-sampled-preview")
        app.sliders["videoTimeline"].adjust(toNormalizedSliderPosition: 0.25)
        app.buttons["videoPlayPause"].tap()
        app.buttons["exportVideo"].tap()
        app.buttons.matching(identifier: "renderVideoShare").firstMatch.tap()
        let shared = app.descendants(matching: .any).matching(identifier: "captureShareSheet").firstMatch
        XCTAssertTrue(shared.waitForExistence(timeout: 180))
        save("thermal-video-rendered-share")
    }
    func testQuickControlsWhileFramesUpdate() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-live", "-burstSuperResolution", "NO", "-showMeasurementOverlays", "YES"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let image = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        let spot = app.staticTexts["spotMarkerTemperature"]
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        for fullscreen in [false, true] {
            if fullscreen { app.buttons["toggleFullscreen"].tap() }
            let center = spot.label
            image.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.15)).tap()
            XCTAssertNotEqual(spot.label, center)
            app.buttons["cameraMenu"].tap()
            let recenter = app.buttons["recenterCrosshair"]
            XCTAssertTrue(recenter.waitForExistence(timeout: 3))
            recenter.press(forDuration: 0.3)
            XCTAssertEqual(spot.label, center)
            cameraAction("measurementOverlays", in: app)
            XCTAssertFalse(spot.exists)
            cameraAction("measurementOverlays", in: app)
            XCTAssertTrue(spot.waitForExistence(timeout: 3))
            cameraAction("freeze", in: app)
            XCTAssertTrue((app.buttons["cameraMenu"].value as? String ?? "").contains("Frozen"))
            cameraAction("freeze", in: app)
            XCTAssertTrue((app.buttons["cameraMenu"].value as? String ?? "").contains("Live"))
        }
    }
    func testQuickControlsEnhancementAndCrosshair() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO", "-showMeasurementOverlays", "YES", "-cameraRotation", "0", "-cameraMirrored", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let image = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        let spot = app.staticTexts["spotMarkerTemperature"]
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        cameraAction("freeze", in: app)
        let centeredTemperature = spot.label
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.15)).tap()
        XCTAssertNotEqual(spot.label, centeredTemperature)
        cameraAction("recenterCrosshair", in: app)
        XCTAssertEqual(spot.label, centeredTemperature)

        app.buttons["cameraMenu"].tap()
        let calibration = app.descendants(matching: .any).matching(identifier: "quickAutoCalibration").firstMatch
        XCTAssertTrue(calibration.waitForExistence(timeout: 3))
        XCTAssertFalse(calibration.isEnabled, "Demo must not pretend hardware calibration is available")
        app.descendants(matching: .any).matching(identifier: "quickSuperSampling").firstMatch.tap()
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsProcessing"].tap()
        let sampling = app.switches["burstSuperResolution"]
        XCTAssertTrue(sampling.waitForExistence(timeout: 3))
        XCTAssertEqual(sampling.value as? String, "1")
        sampling.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(sampling.value as? String, "0")
        app.buttons["Close camera controls"].tap()

        app.buttons["mirrorImage"].tap()
        app.buttons["rotateImage"].tap()
        app.buttons["toggleFullscreen"].tap()
        XCTAssertTrue(app.buttons["Exit fullscreen"].waitForExistence(timeout: 3))
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.15)).tap()
        XCTAssertNotEqual(spot.label, centeredTemperature)
        cameraAction("recenterCrosshair", in: app)
        XCTAssertEqual(spot.label, centeredTemperature)
        cameraAction("quickSuperSampling", in: app)
        app.buttons["toggleFullscreen"].tap()
        app.buttons["Camera controls and settings"].tap()
        app.buttons["settingsProcessing"].tap()
        XCTAssertEqual(sampling.value as? String, "1", "Quick toggle shares the current Settings state")
    }
    private func amberPixelCount(_ element: XCUIElement) -> Int {
        guard let image = element.screenshot().image.cgImage else { return 0 }
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let width = image.width, height = image.height
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return stride(from: 0, to: pixels.count, by: 4).filter {
            Double(pixels[$0]) > 180 && Double(pixels[$0+1]) > 90 &&
                Double(pixels[$0+1]) < Double(pixels[$0]) * 0.9 && Double(pixels[$0+2]) < Double(pixels[$0+1]) * 0.8
        }.count
    }
    func testCameraIconsKeepAmberTintWhenSelected() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-cameraMirrored", "NO", "-burstSuperResolution", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["mirrorImage"].waitForExistence(timeout: 10))
        for id in ["rotateImage", "mirrorImage", "toggleFullscreen", "Camera controls and settings", "toggleScaleLock", "editScaleRange"] {
            XCTAssertGreaterThan(amberPixelCount(app.buttons[id]), 8, id)
        }
        app.buttons["mirrorImage"].tap()
        XCTAssertGreaterThan(amberPixelCount(app.buttons["mirrorImage"]), 8)
        save("mirror-selected-amber")
        app.buttons["toggleScaleLock"].tap()
        XCTAssertGreaterThan(amberPixelCount(app.buttons["toggleScaleLock"]), 8)
        app.buttons["editScaleRange"].tap()
        XCTAssertGreaterThan(amberPixelCount(app.buttons["editScaleRange"]), 8)
        app.buttons["toggleFullscreen"].tap()
        XCTAssertTrue(app.buttons["Exit fullscreen"].waitForExistence(timeout: 3))
        XCTAssertGreaterThan(amberPixelCount(app.buttons["mirrorImage"]), 8)
        app.buttons["mirrorImage"].tap()
        XCTAssertGreaterThan(amberPixelCount(app.buttons["mirrorImage"]), 8)
    }
    func testScaleDragTracksFingerAndRecolorsImage() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-reset-palettes", "-burstSuperResolution", "YES", "-fahrenheit", "NO", "-cameraRotation", "0"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["editScaleRange"].waitForExistence(timeout: 10))
        cameraAction("freeze", in: app)
        app.buttons["editScaleRange"].tap()
        enterScale("Low", "10", in: app)
        enterScale("High", "50", in: app)
        let image = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        let scale = app.descendants(matching: .any).matching(identifier: "colorScale").firstMatch
        let grip = app.descendants(matching: .any).matching(identifier: "scaleMidpointDrag").firstMatch
        let rendered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'Color range 10.0 °C to 50.0 °C'"), object: image)
        XCTAssertEqual(XCTWaiter.wait(for: [rendered], timeout: 5), .completed)
        let pixelsBefore = image.screenshot().pngRepresentation
        let measurement = image.label
        let originalY = grip.frame.midY
        // AX bounds exclude the rail's transparent padding. Use the visible
        // endpoint separation to measure temperature units per screen point.
        let highY = app.descendants(matching: .any).matching(identifier: "scaleHighDrag").firstMatch.frame.midY
        let lowY = app.descendants(matching: .any).matching(identifier: "scaleLowDrag").firstMatch.frame.midY
        let expectedShift = 20 / Double(lowY - highY) * 40
        for step in 1...2 {
            let from = grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -20)), withVelocity: XCUIGestureVelocity(rawValue: 60), thenHoldForDuration: 0.4)
            let midText = app.buttons["scaleMidpointValue"].value as? String ?? ""
            let actual = try XCTUnwrap(Double(midText.components(separatedBy: " ")[0]))
            XCTAssertEqual(actual, 30 + Double(step) * expectedShift, accuracy: 0.35)
            XCTAssertEqual(grip.frame.midY, originalY - CGFloat(step) * 20, accuracy: 4, "Handle must stay at the released position")
        }
        let rangeText = try XCTUnwrap(scale.value as? String).components(separatedBy: ". Span ")[0]
        let recolored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "Color range " + rangeText), object: image)
        XCTAssertEqual(XCTWaiter.wait(for: [recolored], timeout: 5), .completed)
        XCTAssertNotEqual(image.screenshot().pngRepresentation, pixelsBefore)
        XCTAssertEqual(image.label, measurement)
        save("stable-slider-recolored-preview")
    }
    func testCompactScaleRetainsLiveRailAndSettlesCompressedRange() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO", "-fahrenheit", "NO", "-cameraRotation", "0"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["editScaleRange"].waitForExistence(timeout: 10))
        let track = app.descendants(matching: .any).matching(identifier: "scaleTrack").firstMatch
        let scale = app.descendants(matching: .any).matching(identifier: "colorScale").firstMatch
        let highLabel = app.staticTexts["scaleHighLabel"]
        XCTAssertTrue(highLabel.exists)
        XCTAssertTrue(app.staticTexts["scaleMidpointLabel"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "scaleHighDrag").firstMatch.exists)
        app.buttons["editScaleRange"].tap()
        enterScale("Low", "10", in: app)
        enterScale("High", "50", in: app)
        let axis = track.value as? String
        let editingWidth = scale.frame.width
        app.buttons["editScaleRange"].tap()
        XCTAssertEqual(track.value as? String, axis, "Closing the editor preserves the live rail's axis")
        XCTAssertEqual(highLabel.value as? String, "50.0 °C")
        XCTAssertEqual(app.staticTexts["scaleMidpointLabel"].value as? String, "30.0 °C")
        XCTAssertLessThan(scale.frame.width, editingWidth)
        let rail = app.descendants(matching: .any).matching(identifier: "scaleColorRail").firstMatch
        let image = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        XCTAssertLessThan(scale.frame.width, 65, "Compact scale should size to its bar and numbers")
        XCTAssertEqual(rail.frame.minX - image.frame.maxX, 12, accuracy: 2, "Keep the rail separate from the preview")
        XCTAssertEqual(highLabel.frame.minX - rail.frame.maxX, 8, accuracy: 2, "Number must sit just after its indicator")
        XCTAssertLessThanOrEqual(scale.frame.maxX - highLabel.frame.maxX, 20, "Only the reserved digit width may trail the number")
        // AX content bounds omit the reserved blank digit space. The centered
        // button and rail identify the actual allocated column's right edge.
        let columnRight = 2 * app.buttons["editScaleRange"].frame.midX - rail.frame.minX
        XCTAssertEqual(app.staticTexts["TEMPERATURE"].frame.minX - 24 - columnRight, 20, accuracy: 2,
                       "Only the reserved digits and normal sidebar gap should follow the numbers")
        save("compact-scale-locked")
        app.buttons["toggleScaleLock"].tap()
        let liveLabel = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != '50.0 °C'"), object: highLabel)
        XCTAssertEqual(XCTWaiter.wait(for: [liveLabel], timeout: 5), .completed)
        XCTAssertEqual(app.buttons["toggleScaleLock"].value as? String, "Automatic")
        save("compact-scale-automatic")
        app.buttons["editScaleRange"].tap()
        enterScale("Low", "10", in: app)
        enterScale("High", "50", in: app)
        let wideAxis = track.value as? String ?? ""
        let high = app.descendants(matching: .any).matching(identifier: "scaleHighDrag").firstMatch
        let low = app.descendants(matching: .any).matching(identifier: "scaleLowDrag").firstMatch
        let distance = (low.frame.midY - high.frame.midY) * 0.85
        let from = high.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: distance)), withVelocity: XCUIGestureVelocity(rawValue: 160), thenHoldForDuration: 0.3)
        let selectedRange = scale.value as? String
        let zoomed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", wideAxis), object: track)
        XCTAssertEqual(XCTWaiter.wait(for: [zoomed], timeout: 5), .completed)
        XCTAssertEqual(scale.value as? String, selectedRange, "Zooming the axis must not change the selected range")
        save("settled-scale-zoom")
        let fittedAxis = track.value as? String
        app.buttons["editScaleRange"].tap()
        XCTAssertEqual(track.value as? String, fittedAxis)
        XCTAssertEqual(scale.value as? String, selectedRange)
        save("compact-scale-after-zoom")
        app.buttons["toggleFullscreen"].tap()
        XCTAssertTrue(highLabel.isHittable)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(highLabel.isHittable)
        XCTAssertTrue(app.staticTexts["scaleLowLabel"].isHittable)
        save("compact-scale-portrait-fullscreen")
    }

    func testScaleMinimumWidthAndExpansionAfterRelease() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO", "-fahrenheit", "NO", "-cameraRotation", "0"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["editScaleRange"].waitForExistence(timeout: 10))
        cameraAction("freeze", in: app)
        let image = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        app.buttons["editScaleRange"].tap()
        enterScale("Low", "10", in: app)
        enterScale("High", "99.9", in: app)
        app.buttons["editScaleRange"].tap()
        waitForStableFrame(app.buttons["editScaleRange"])
        let before = image.frame
        let labelX = app.staticTexts["scaleHighLabel"].frame.minX
        let buttonX = app.buttons["editScaleRange"].frame.midX
        app.buttons["editScaleRange"].tap()
        enterScale("High", "100", in: app)
        app.buttons["editScaleRange"].tap()
        waitForStableFrame(app.buttons["editScaleRange"])
        XCTAssertEqual(app.staticTexts["scaleHighLabel"].frame.minX, labelX, accuracy: 0.5)
        XCTAssertEqual(app.buttons["editScaleRange"].frame.midX, buttonX, accuracy: 0.5)
        XCTAssertEqual(image.frame.minX, before.minX, accuracy: 0.5)
        XCTAssertEqual(image.frame.width, before.width, accuracy: 0.5)
        save("compact-scale-three-digits")

        app.buttons["editScaleRange"].tap()
        enterScale("High", "50", in: app) // axis 0...60, selection 10...50
        let rail = app.descendants(matching: .any).matching(identifier: "scaleColorRail").firstMatch
        let high = app.descendants(matching: .any).matching(identifier: "scaleHighDrag").firstMatch
        let low = app.descendants(matching: .any).matching(identifier: "scaleLowDrag").firstMatch
        let start = high.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -rail.frame.height / 3)),
                    withVelocity: XCUIGestureVelocity(rawValue: 100), thenHoldForDuration: 0.5)
        let highValue = try XCTUnwrap(Double((app.buttons["scaleHighValue"].value as? String ?? "").components(separatedBy: " ")[0]))
        XCTAssertEqual(highValue, 60, accuracy: 0.1, "The axis must stay fixed throughout the first drag and hold")
        XCTAssertEqual(app.buttons["scaleLowValue"].value as? String, "10.0 °C")
        save("scale-expanded-top-after-release")
        let nextHigh = high.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        nextHigh.press(forDuration: 0.1, thenDragTo: nextHigh.withOffset(CGVector(dx: 0, dy: -10)))
        let expandedHigh = try XCTUnwrap(Double((app.buttons["scaleHighValue"].value as? String ?? "").components(separatedBy: " ")[0]))
        XCTAssertGreaterThan(expandedHigh, 60, "The next drag can use the expanded axis")
        // Expansion changes the domain to 0...90; continue below its lower edge.
        let bottom = low.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        bottom.press(forDuration: 0.1, thenDragTo: bottom.withOffset(CGVector(dx: 0, dy: rail.frame.height * 20 / 90)),
                     withVelocity: XCUIGestureVelocity(rawValue: 100), thenHoldForDuration: 0.5)
        let lowValue = try XCTUnwrap(Double((app.buttons["scaleLowValue"].value as? String ?? "").components(separatedBy: " ")[0]))
        XCTAssertEqual(lowValue, 0, accuracy: 0.1, "The lower axis also stays fixed until release")
        let retainedHigh = try XCTUnwrap(Double((app.buttons["scaleHighValue"].value as? String ?? "").components(separatedBy: " ")[0]))
        XCTAssertEqual(retainedHigh, expandedHigh, accuracy: 0.01)
        let nextLow = low.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        nextLow.press(forDuration: 0.1, thenDragTo: nextLow.withOffset(CGVector(dx: 0, dy: 10)))
        let expandedLow = try XCTUnwrap(Double((app.buttons["scaleLowValue"].value as? String ?? "").components(separatedBy: " ")[0]))
        XCTAssertLessThan(expandedLow, 0, "The next drag can use the expanded lower axis")
        save("scale-expanded-bottom-after-release")
    }

    private func waitForStableFrame(_ element: XCUIElement) {
        var previous: CGRect?
        let stable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = element.frame
            defer { previous = frame }
            guard let previous else { return false }
            return abs(frame.minX - previous.minX) < 0.05 && abs(frame.minY - previous.minY) < 0.05 &&
                abs(frame.width - previous.width) < 0.05 && abs(frame.height - previous.height) < 0.05
        }, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [stable], timeout: 5), .completed)
    }

    private func cameraAction(_ identifier: String, in app: XCUIApplication) {
        app.buttons["cameraMenu"].tap()
        let action = app.buttons[identifier]
        XCTAssertTrue(action.waitForExistence(timeout: 3))
        action.tap()
    }
    private func replaceText(_ field: XCUIElement, with text: String) {
        field.tap()
        let clear = XCUIApplication().buttons[field.identifier + "Clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 3))
        clear.tap()
        field.typeText(text + "\n")
        XCTAssertEqual(field.value as? String, text)
    }

    private func enterScale(_ name: String, _ value: String, in app: XCUIApplication, prefix: String = "") {
        app.buttons[prefix + "scale" + name + "Value"].tap()
        let field = app.textFields[prefix + "scale" + name]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        if name == "High" { save("inline-number-keyboard") }
        field.typeText(value + "\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
    }
    func testManualScaleRangeAndMenu() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO", "-fahrenheit", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let scale = app.descendants(matching: .any).matching(identifier: "colorScale").firstMatch
        XCTAssertTrue(scale.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["editScaleRange"].isHittable)
        XCTAssertTrue(app.buttons["toggleScaleLock"].isHittable)
        cameraAction("freeze", in: app)
        let image = app.descendants(matching: .any).matching(identifier: "thermalImage").firstMatch
        let measurement = image.label
        app.buttons["editScaleRange"].tap()
        XCTAssertEqual(app.buttons["toggleScaleLock"].value as? String, "Automatic")
        XCTAssertFalse(app.textFields["scaleLow"].exists)
        save("inline-scale-open")
        enterScale("Low", "10", in: app)
        enterScale("High", "50", in: app)
        XCTAssertEqual(app.buttons["scaleMidpointValue"].value as? String, "30.0 °C")
        enterScale("Midpoint", "40", in: app)
        XCTAssertTrue((scale.value as? String ?? "").contains("20.0 °C to 60.0 °C"))
        XCTAssertEqual(app.buttons["toggleScaleLock"].value as? String, "Locked")
        XCTAssertEqual(image.label, measurement)
        save("inline-scale-edited")
        app.buttons["scaleHighValue"].tap()
        app.textFields["scaleHigh"].typeText("10\n")
        XCTAssertTrue(app.staticTexts["scaleRangeError"].exists)
        XCTAssertTrue((scale.value as? String ?? "").contains("20.0 °C to 60.0 °C"))
        app.buttons["cancelScaleEntry"].tap()
        XCTAssertFalse(app.textFields["scaleHigh"].exists)
        let grip = app.descendants(matching: .any).matching(identifier: "scaleMidpointDrag").firstMatch
        let from = grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -24)))
        XCTAssertTrue((scale.value as? String ?? "").contains("Span 40.0 °C"))
        XCTAssertFalse((scale.value as? String ?? "").contains("20.0 °C to 60.0 °C"))
        let moved = scale.value as? String
        app.buttons["editScaleRange"].tap()
        XCTAssertFalse(app.buttons["scaleLowValue"].exists)
        XCTAssertEqual(scale.value as? String, moved)
        app.buttons["toggleFullscreen"].tap()
        XCTAssertTrue(app.buttons["Exit fullscreen"].waitForExistence(timeout: 3))
        app.buttons["editScaleRange"].tap()
        enterScale("High", "100", in: app)
        save("fullscreen-inline-scale")
        XCUIDevice.shared.orientation = .portrait
        enterScale("High", "110", in: app)
        save("portrait-inline-scale")
        app.buttons["toggleFullscreen"].tap()
        XCTAssertTrue(app.buttons["Enter fullscreen"].waitForExistence(timeout: 3))
        enterScale("High", "120", in: app)
        save("portrait-standard-inline-scale")
        let lower = app.buttons["scaleLowValue"].value as? String
        let highGrip = app.descendants(matching: .any).matching(identifier: "scaleHighDrag").firstMatch
        let start = highGrip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 30)))
        XCTAssertEqual(app.buttons["scaleLowValue"].value as? String, lower)
        XCTAssertNotEqual(app.buttons["scaleHighValue"].value as? String, "120.0 °C")
        app.buttons["editScaleRange"].tap()
        app.buttons["toggleScaleLock"].tap()
        XCTAssertEqual(app.buttons["toggleScaleLock"].value as? String, "Automatic")
        XCTAssertEqual(app.buttons["cameraMenu"].value as? String, "Frozen. Automatic scale")
    }

    func testManualScaleFahrenheitAndAutomaticMode() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-burstSuperResolution", "NO", "-fahrenheit", "YES"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["editScaleRange"].waitForExistence(timeout: 10))
        app.buttons["editScaleRange"].tap()
        enterScale("Low", "32", in: app)
        enterScale("High", "212", in: app)
        XCTAssertEqual(app.buttons["scaleMidpointValue"].value as? String, "122.0 °F")
        enterScale("Midpoint", "140", in: app)
        let scale = app.descendants(matching: .any).matching(identifier: "colorScale").firstMatch
        XCTAssertTrue((scale.value as? String ?? "").contains("50.0 °F to 230.0 °F"))
        app.buttons["fitScaleRange"].tap()
        XCTAssertEqual(app.buttons["toggleScaleLock"].value as? String, "Locked")
        XCTAssertFalse((scale.value as? String ?? "").contains("50.0 °F to 230.0 °F"))
        app.buttons["toggleScaleLock"].tap()
        XCTAssertEqual(app.buttons["toggleScaleLock"].value as? String, "Automatic")
        app.buttons["editScaleRange"].tap()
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
        app.buttons["mirrorImage"].tap()
        app.buttons["rotateImage"].tap()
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
        app.buttons["mirrorImage"].tap()
        XCTAssertEqual(app.buttons["mirrorImage"].label, "Turn off mirroring")
        XCTAssertEqual(thermal.label, measuredPixel)
        thermal.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.15)).tap()
        XCTAssertEqual(thermal.label, measuredPixel)
        XCTAssertFalse(app.staticTexts["Rotate"].exists)
        save("mirrored-standard-camera")
        app.buttons["rotateImage"].tap()
        let quarterTurn = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in thermal.frame.width < thermal.frame.height * 0.9 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [quarterTurn], timeout: 5), .completed)
        XCTAssertEqual(thermal.label, measuredPixel)
        XCTAssertEqual(app.buttons["rotateImage"].label, "Rotate clockwise. Current rotation 90 degrees")
        save("manual-rotation-frozen")
        app.buttons["rotateImage"].tap()
        let halfTurn = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in thermal.frame.width > thermal.frame.height * 1.1 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [halfTurn], timeout: 5), .completed)
        XCTAssertEqual(thermal.label, measuredPixel)
        app.buttons["rotateImage"].tap(); app.buttons["rotateImage"].tap()
        XCTAssertEqual(app.buttons["rotateImage"].label, "Rotate clockwise. Current rotation 0 degrees")
        XCTAssertEqual(thermal.label, measuredPixel)
        app.buttons["Iron"].tap()
        save("iron-blue-cold-end")
        app.buttons["Arctic"].tap()
        app.buttons["toggleScaleLock"].tap()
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
        XCTAssertEqual(app.buttons["mirrorImage"].label, "Turn off mirroring")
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
        app.buttons["mirrorImage"].tap()
        XCTAssertEqual(app.buttons["mirrorImage"].label, "Turn off mirroring")
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.25)).tap()
        XCTAssertEqual(image.label, measurement)
        app.buttons["toggleScaleLock"].tap()
        XCTAssertTrue((app.buttons["cameraMenu"].value as? String ?? "").contains("Scale locked"))
        save("fullscreen-landscape")
        app.buttons["rotateImage"].tap()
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
        app.buttons["toggleScaleLock"].tap()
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
