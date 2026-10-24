import XCTest
@testable import ThermalProbeCore

final class ThermalDisplayTests: XCTestCase {
    func testTouchesStayInsideSensorIncludingDraggedOutsideImage() {
        XCTAssertEqual(ThermalPixel(normalizedX: 0.5, normalizedY: 0.5).index, 96*256+128)
        XCTAssertEqual(ThermalPixel(normalizedX: 1, normalizedY: 1).index, 49151)
        XCTAssertEqual(ThermalPixel(normalizedX: -0.2, normalizedY: 3).index, 191*256)
        XCTAssertEqual(ThermalPixel(normalizedX: Double.greatestFiniteMagnitude, normalizedY: .nan).x, 255)
        XCTAssertEqual(ThermalPixel(normalizedX: .nan, normalizedY: .infinity).index, 96*256+128)
    }
    func testLockedScaleClipsValuesWithoutChangingMeasurements() {
        let scale = ThermalScale(minimum: 20, maximum: 40)
        XCTAssertEqual(scale.index(for: 10), 0)
        XCTAssertEqual(scale.index(for: 20), 0)
        XCTAssertEqual(scale.index(for: 30), 127)
        XCTAssertEqual(scale.index(for: 40), 255)
        XCTAssertEqual(scale.index(for: 100), 255)
        let flat = ThermalScale(minimum: 22, maximum: 22)
        XCTAssertEqual(flat.upper, 22.5)
        XCTAssertEqual(flat.index(for: 22), 0)
    }
    func testPaletteEndpointsAndGrayscaleOrder() {
        for palette in ThermalPalette.allCases {
            XCTAssertEqual(palette.lookup.count, 256)
            XCTAssertEqual(palette.lookup.first, palette.stops.first)
            XCTAssertEqual(palette.lookup.last, palette.stops.last)
        }
        XCTAssertEqual(ThermalPalette.whiteHot.lookup[128], 0x808080)
        XCTAssertEqual(ThermalPalette.blackHot.lookup[128], 0x7f7f7f)
    }
}

extension ThermalDisplayTests {
    func testEveryRotatedPixelMapsBackToItsOriginalTemperature() {
        for orientation in ThermalOrientation.allCases {
            for y in 0..<192 { for x in 0..<256 {
                let pixel = ThermalPixel(normalizedX: (Double(x)+0.5)/256, normalizedY: (Double(y)+0.5)/192)
                let displayed = orientation.displayPosition(pixel)
                XCTAssertEqual(orientation.sensorPixel(x: displayed.x, y: displayed.y), pixel)
            } }
        }
        let corner = ThermalPixel(normalizedX: 0, normalizedY: 0)
        let rotated = ThermalOrientation.clockwise.displayPosition(corner)
        XCTAssertGreaterThan(rotated.x, 0.99)
        XCTAssertLessThan(rotated.y, 0.01)
        XCTAssertEqual(ThermalOrientation.clockwise.aspectRatio, 0.75)
    }
    func testMirroringIsHorizontalAfterEveryRotationAndPreservesPixelMapping() {
        for orientation in ThermalOrientation.allCases {
            for y in 0..<192 { for x in 0..<256 {
                let pixel = ThermalPixel(normalizedX: (Double(x)+0.5)/256, normalizedY: (Double(y)+0.5)/192)
                let normal = orientation.displayPosition(pixel)
                let mirrored = orientation.displayPosition(pixel, mirrored: true)
                XCTAssertEqual(mirrored.x, 1-normal.x, accuracy: 1e-12)
                XCTAssertEqual(mirrored.y, normal.y, accuracy: 1e-12)
                XCTAssertEqual(orientation.sensorPixel(x: mirrored.x, y: mirrored.y, mirrored: true), pixel)
            } }
        }
    }
    func testExtremaHoldThroughNoiseButFollowRealTemperatureChanges() {
        var tracker = ThermalExtremaTracker()
        var values = [Double](repeating: 25, count: 49152)
        values[100] = 40; values[200] = 10
        let first = tracker.update(values)
        XCTAssertEqual(first.hot.index, 100); XCTAssertEqual(first.cold.index, 200)
        values[40000] = 40.1; values[41000] = 9.9
        let noisy = tracker.update(values)
        XCTAssertEqual(noisy.hot, first.hot); XCTAssertEqual(noisy.cold, first.cold)
        // Do not invent an averaged position or attach the true extreme to the old pixel.
        XCTAssertEqual(values[noisy.hot.index], 40)
        values[40000] = 40.3; values[41000] = 9.7
        let changed = tracker.update(values)
        XCTAssertEqual(changed.hot.index, 40000); XCTAssertEqual(changed.cold.index, 41000)
        // A moving object leaves its old location; the marker must follow immediately.
        values[40000] = 25; values[40100] = 41
        XCTAssertEqual(tracker.update(values).hot.index, 40100)
    }
}
