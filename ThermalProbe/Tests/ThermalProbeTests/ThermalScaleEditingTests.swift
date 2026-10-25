import XCTest
@testable import ThermalProbeCore

final class ThermalScaleEditingTests: XCTestCase {
    func testSliderKeepsItsDomainAndClampsAtVisibleEnds() throws {
        let scale = ThermalScale(minimum: 20, maximum: 40)
        let domain = ThermalScale(minimum: 10, maximum: 50)
        let moved = try XCTUnwrap(scale.setting(.midpoint, celsius: 35, clamped: true, within: domain))
        XCTAssertEqual(moved.lower, 25)
        XCTAssertEqual(moved.upper, 45)
        let second = try XCTUnwrap(moved.setting(.midpoint, celsius: 40, clamped: true, within: domain))
        XCTAssertEqual(second.lower, 30)
        XCTAssertEqual(second.upper, 50)
        XCTAssertEqual(second.setting(.midpoint, celsius: 41, clamped: true, within: domain), second)
        XCTAssertEqual(scale.setting(.low, celsius: -100, clamped: true, within: domain)?.lower, 10)
        XCTAssertEqual(scale.setting(.high, celsius: 100, clamped: true, within: domain)?.upper, 50)
    }
    func testShiftingScaleChangesColorsWithoutChangingTemperatures() throws {
        let values: [Double] = [20, 30, 40]
        let scale = ThermalScale(minimum: 20, maximum: 40)
        let moved = try XCTUnwrap(scale.setting(.midpoint, celsius: 40))
        let before = Array(ThermalColorizer.rgba(values, palette: .whiteHot, scale: scale))
        let after = Array(ThermalColorizer.rgba(values, palette: .whiteHot, scale: moved))
        XCTAssertEqual(before[0], 0); XCTAssertEqual(before[8], 255)
        XCTAssertGreaterThan(before[4], after[4])
        XCTAssertEqual(after[4], 0)
        XCTAssertEqual(after[8], before[4])
        XCTAssertEqual(values, [20, 30, 40])
    }
    func testMidpointMovesBothEndsWithoutChangingSpan() throws {
        let scale = ThermalScale(minimum: 20, maximum: 40)
        let moved = try XCTUnwrap(scale.setting(.midpoint, celsius: 50))
        XCTAssertEqual(moved.lower, 40)
        XCTAssertEqual(moved.upper, 60)
        XCTAssertEqual(moved.upper - moved.lower, scale.upper - scale.lower)
        XCTAssertEqual(scale.setting(.low, celsius: 10)?.upper, 40)
        XCTAssertEqual(scale.setting(.high, celsius: 50)?.lower, 20)
    }
    func testTypedEndpointsCannotCrossOrProduceInvalidTemperatures() {
        let scale = ThermalScale(minimum: 20, maximum: 40)
        XCTAssertNil(scale.setting(.low, celsius: 40))
        XCTAssertNil(scale.setting(.high, celsius: 20.49))
        XCTAssertEqual(scale.setting(.high, celsius: 20.5)?.upper, 20.5)
        XCTAssertEqual(scale.setting(.high, celsius: (68.9 - 32) / 1.8)?.upper ?? .nan, 20.5, accuracy: 1e-9)
        XCTAssertNil(scale.setting(.low, celsius: -1001))
        XCTAssertNil(scale.setting(.high, celsius: 2001))
        for field in ThermalScale.Handle.allCases {
            XCTAssertNil(scale.setting(field, celsius: .nan, clamped: true))
            XCTAssertNil(scale.setting(field, celsius: .infinity))
        }
    }
    func testDraggingClampsEndpointsAndPreservesSpanAtBounds() throws {
        let scale = ThermalScale(minimum: 20, maximum: 40)
        XCTAssertEqual(scale.setting(.low, celsius: 100, clamped: true)?.lower, 39.5)
        XCTAssertEqual(scale.setting(.high, celsius: -100, clamped: true)?.upper, 20.5)
        let moved = try XCTUnwrap(scale.setting(.midpoint, celsius: 3000, clamped: true))
        XCTAssertEqual(moved.upper, 2000)
        XCTAssertEqual(moved.lower, 1980)
        XCTAssertEqual(scale.setting(.midpoint, celsius: -3000, clamped: true)?.lower, -1000)
        XCTAssertNil(scale.setting(.midpoint, celsius: 2000))
    }
}
