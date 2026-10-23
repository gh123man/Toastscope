import XCTest
@testable import ThermalProbeCore

final class ThermalAutoScaleTests: XCTestCase {
    func testNarrowSceneGetsCenteredMinimumSpan() {
        let scale = ThermalAutoScale.target(minimum: 22, maximum: 22.2)
        XCTAssertEqual(scale.lower, 20.6, accuracy: 1e-9)
        XCTAssertEqual(scale.upper, 23.6, accuracy: 1e-9)
        XCTAssertLessThan(scale.index(for: 22.2) - scale.index(for: 22), 20)
        let flat = ThermalAutoScale.target(minimum: 22, maximum: 22)
        XCTAssertEqual(flat.index(for: 22), 127)
        let wide = ThermalAutoScale.target(minimum: 10, maximum: 80)
        XCTAssertEqual(wide.lower, 10); XCTAssertEqual(wide.upper, 80)
    }
    func testNewExtremesExpandImmediatelyEvenWithoutElapsedTime() {
        var tracker = ThermalAutoScale()
        _ = tracker.update(minimum: 20, maximum: 21, timestamp: 0)
        let scale = tracker.update(minimum: -10, maximum: 80, timestamp: 0)
        XCTAssertEqual(scale.lower, -10); XCTAssertEqual(scale.upper, 80)
    }
    func testContractionIsGradualAndConverges() {
        var tracker = ThermalAutoScale()
        _ = tracker.update(minimum: 0, maximum: 100, timestamp: 0)
        let first = tracker.update(minimum: 20, maximum: 21, timestamp: 0.04)
        XCTAssertGreaterThan(first.lower, 0); XCTAssertLessThan(first.lower, 19)
        XCTAssertLessThan(first.upper, 100); XCTAssertGreaterThan(first.upper, 22)
        let settled = tracker.update(minimum: 20, maximum: 21, timestamp: 30)
        XCTAssertEqual(settled.lower, 19, accuracy: 1e-6)
        XCTAssertEqual(settled.upper, 22, accuracy: 1e-6)
    }
    func testSmoothingDependsOnTimeNotFrameRate() {
        func run(rate: Int) -> ThermalScale {
            var tracker = ThermalAutoScale()
            var scale = tracker.update(minimum: 0, maximum: 100, timestamp: 0)
            for i in 1...(rate * 2) {
                scale = tracker.update(minimum: 20, maximum: 21, timestamp: Double(i) / Double(rate))
            }
            return scale
        }
        XCTAssertEqual(run(rate: 5).lower, run(rate: 25).lower, accuracy: 1e-9)
        XCTAssertEqual(run(rate: 5).upper, run(rate: 25).upper, accuracy: 1e-9)
    }
    func testLockedScaleIsExactAndUnlockUsesItAsStartingPoint() {
        var tracker = ThermalAutoScale()
        let locked = ThermalScale(minimum: 10, maximum: 40)
        XCTAssertEqual(tracker.update(minimum: -20, maximum: 100, timestamp: 0, locked: locked), locked)
        let unlocked = tracker.update(minimum: 20, maximum: 21, timestamp: 0.04)
        XCTAssertGreaterThan(unlocked.upper, 22); XCTAssertLessThan(unlocked.upper, 40)
        XCTAssertGreaterThan(unlocked.lower, 10); XCTAssertLessThan(unlocked.lower, 19)
    }
    func testOffIsImmediateAndMinimumSpanStillApplies() {
        var tracker = ThermalAutoScale()
        _ = tracker.update(minimum: -10, maximum: 100, timestamp: 0)
        let scale = tracker.update(minimum: 20, maximum: 21, timestamp: 0.04, minimumSpan: 6, smoothing: 0)
        XCTAssertEqual(scale.lower, 17.5); XCTAssertEqual(scale.upper, 23.5)
    }
    func testChangingScenesNeverClipExtremaOrViolateMinimumSpan() {
        var tracker = ThermalAutoScale()
        for i in 0..<2000 {
            let low = 20 + 30 * sin(Double(i) / 70)
            let high = low + Double(i % 91) / 10
            let scale = tracker.update(minimum: low, maximum: high, timestamp: Double(i) / 25, minimumSpan: 3)
            XCTAssertLessThanOrEqual(scale.lower, low + 1e-9)
            XCTAssertGreaterThanOrEqual(scale.upper, high - 1e-9)
            XCTAssertGreaterThanOrEqual(scale.upper - scale.lower, 3 - 1e-9)
        }
    }
    func testNewSessionAndBackwardsClock() {
        var tracker = ThermalAutoScale()
        _ = tracker.update(minimum: 0, maximum: 100, timestamp: 10)
        let backwards = tracker.update(minimum: 20, maximum: 21, timestamp: 9)
        XCTAssertEqual(backwards.lower, 0); XCTAssertEqual(backwards.upper, 100)
        tracker = ThermalAutoScale()
        let fresh = tracker.update(minimum: 20, maximum: 21, timestamp: 11)
        XCTAssertEqual(fresh.lower, 19); XCTAssertEqual(fresh.upper, 22)
    }
}
