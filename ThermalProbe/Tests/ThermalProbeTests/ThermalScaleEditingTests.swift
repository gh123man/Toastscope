import XCTest
@testable import ThermalProbeCore

final class ThermalScaleEditingTests: XCTestCase {
    func testCompressedViewportWaitsForStableRangeAndNeverChangesScale() {
        var viewport = ThermalScaleViewport()
        viewport.fit(ThermalScale(minimum: 0, maximum: 100))
        let original = viewport.domain
        let narrow = ThermalScale(minimum: 20, maximum: 30)
        viewport.update(narrow, interacting: false, now: 0)
        viewport.update(narrow, interacting: false, now: 0.24)
        XCTAssertEqual(viewport.domain, original)
        viewport.update(narrow, interacting: false, now: 0.25)
        XCTAssertEqual(viewport.domain, ThermalScale(minimum: 17.5, maximum: 32.5))
        XCTAssertEqual(narrow, ThermalScale(minimum: 20, maximum: 30))
        let zoomed = viewport.domain
        viewport.update(narrow, interacting: false, now: 100)
        XCTAssertEqual(viewport.domain, zoomed, "Do not repeatedly zoom an already readable range")
    }
    func testViewportZoomsEarlierDespiteSmallLiveFluctuations() {
        var viewport = ThermalScaleViewport()
        viewport.fit(ThermalScale(minimum: 0, maximum: 100))
        let original = viewport.domain
        // Forty percent of the axis used to be too wide to trigger any zoom.
        viewport.update(ThermalScale(minimum: 20, maximum: 80), interacting: false, now: 0)
        viewport.update(ThermalScale(minimum: 30, maximum: 90), interacting: false, now: 0.25)
        XCTAssertNotEqual(viewport.domain, original)
        XCTAssertEqual(viewport.domain, ThermalScale(minimum: 15, maximum: 105))
    }
    func testViewportDefersZoomDuringInteractionAndContinuingDrift() {
        var viewport = ThermalScaleViewport()
        viewport.fit(ThermalScale(minimum: 0, maximum: 100))
        let original = viewport.domain
        let narrow = ThermalScale(minimum: 20, maximum: 30)
        viewport.update(narrow, interacting: false, now: 0)
        viewport.update(narrow, interacting: true, now: 2)
        XCTAssertEqual(viewport.domain, original)
        viewport.update(narrow, interacting: false, now: 3)
        viewport.update(narrow, interacting: false, now: 3.24)
        XCTAssertEqual(viewport.domain, original, "Release starts a fresh settling interval")
        viewport.update(narrow, interacting: true, now: 4)
        for step in 0...20 {
            viewport.update(ThermalScale(minimum: 20 + Double(step) * 2, maximum: 30 + Double(step) * 2),
                            interacting: false, now: 4 + Double(step) * 0.05)
        }
        XCTAssertEqual(viewport.domain, original, "Cumulative drift must reset settling")
        viewport.update(ThermalScale(minimum: 60, maximum: 70), interacting: false, now: 11)
        XCTAssertNotEqual(viewport.domain, original)
    }
    func testViewportToleratesNoiseAndFollowsEscapingAutomaticRange() {
        var viewport = ThermalScaleViewport()
        viewport.fit(ThermalScale(minimum: 0, maximum: 100))
        viewport.update(ThermalScale(minimum: 20, maximum: 30), interacting: false, now: 0)
        viewport.update(ThermalScale(minimum: 20.1, maximum: 30.1), interacting: false, now: 0.25)
        XCTAssertEqual(viewport.domain?.lower ?? .nan, 17.6, accuracy: 0.001)
        let original = viewport.domain
        let escaped = ThermalScale(minimum: 40, maximum: 50)
        viewport.update(escaped, interacting: true, now: 2)
        XCTAssertEqual(viewport.domain, original)
        viewport.update(escaped, interacting: false, now: 3)
        XCTAssertEqual(viewport.domain, original, "Escaping ranges also respect the three-second cooldown")
        viewport.update(escaped, interacting: false, now: 3.25)
        XCTAssertEqual(viewport.domain, ThermalScale(minimum: 37.5, maximum: 52.5))
    }

    func testAutomaticZoomHasThreeSecondCooldownWithoutDelayingReadyRangeAgain() {
        var viewport = ThermalScaleViewport()
        viewport.fit(ThermalScale(minimum: 0, maximum: 100))
        let first = ThermalScale(minimum: 20, maximum: 30)
        viewport.update(first, interacting: false, now: 0)
        viewport.update(first, interacting: false, now: 0.25)
        let firstDomain = viewport.domain
        let narrower = ThermalScale(minimum: 23, maximum: 26)
        viewport.update(narrower, interacting: false, now: 0.5)
        viewport.update(narrower, interacting: false, now: 0.75)
        viewport.update(narrower, interacting: false, now: 3.24)
        XCTAssertEqual(viewport.domain, firstDomain)
        viewport.update(narrower, interacting: false, now: 3.25)
        XCTAssertEqual(viewport.domain, ThermalScale(minimum: 22, maximum: 27))
        let secondDomain = viewport.domain
        let escaped = ThermalScale(minimum: 50, maximum: 60)
        viewport.update(escaped, interacting: false, now: 6.24)
        XCTAssertEqual(viewport.domain, secondDomain)
        viewport.update(escaped, interacting: false, now: 6.25)
        XCTAssertEqual(viewport.domain, ThermalScale(minimum: 47.5, maximum: 62.5))
        // Explicit numeric edits and Fit scene remain immediate during cooldown.
        viewport.fit(ThermalScale(minimum: 10, maximum: 20))
        XCTAssertEqual(viewport.domain, ThermalScale(minimum: 7.5, maximum: 22.5))
    }

    func testDraggingAtEitherEdgeExpandsOnlyThatSideWithoutChangingSelection() throws {
        var viewport = ThermalScaleViewport()
        let initial = ThermalScale(minimum: 20, maximum: 40)
        viewport.fit(initial) // 15...45
        let high = try XCTUnwrap(initial.setting(.high, celsius: 45))
        XCTAssertTrue(viewport.expandAfterDrag(high, handle: .high, direction: 1, now: 0))
        XCTAssertEqual(viewport.domain, ThermalScale(minimum: 15, maximum: 60))
        XCTAssertEqual(high, ThermalScale(minimum: 20, maximum: 45))
        XCTAssertFalse(viewport.expandAfterDrag(high, handle: .high, direction: 0, now: 0.1))
        XCTAssertFalse(viewport.expandAfterDrag(high, handle: .high, direction: 1, now: 0.2))
        XCTAssertEqual(high.setting(.high, celsius: 50, clamped: true, within: viewport.domain)?.upper, 50)
        let low = try XCTUnwrap(high.setting(.low, celsius: 15))
        XCTAssertTrue(viewport.expandAfterDrag(low, handle: .low, direction: -1, now: 0.3))
        XCTAssertEqual(viewport.domain, ThermalScale(minimum: -7.5, maximum: 60))
        XCTAssertEqual(low.lower, 15)
    }
    func testEdgeExpansionSupportsMidpointAndHonorsHardLimitsAndCooldown() {
        var viewport = ThermalScaleViewport()
        viewport.fit(ThermalScale(minimum: 20, maximum: 40))
        let shifted = ThermalScale(minimum: 25, maximum: 45)
        XCTAssertTrue(viewport.expandAfterDrag(shifted, handle: .midpoint, direction: 5, now: 1))
        let expanded = viewport.domain
        let compressed = ThermalScale(minimum: 25, maximum: 26)
        viewport.update(compressed, interacting: false, now: 1.1)
        viewport.update(compressed, interacting: false, now: 3.99)
        XCTAssertEqual(viewport.domain, expanded)
        viewport.update(compressed, interacting: false, now: 4)
        XCTAssertNotEqual(viewport.domain, expanded)
        viewport.fit(ThermalScale(minimum: 1900, maximum: 1980)) // upper 2000
        XCTAssertFalse(viewport.expandAfterDrag(ThermalScale(minimum: 1900, maximum: 2000), handle: .high, direction: 10, now: 5))
        viewport.fit(ThermalScale(minimum: -980, maximum: -900)) // lower -1000
        XCTAssertFalse(viewport.expandAfterDrag(ThermalScale(minimum: -1000, maximum: -900), handle: .low, direction: -10, now: 6))
    }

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
