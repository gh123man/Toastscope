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
