import XCTest
@testable import ThermalProbeCore

final class ThermalScaleEditingTests: XCTestCase {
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
