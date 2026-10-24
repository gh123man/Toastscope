import Foundation
import XCTest
@testable import ThermalProbeCore

final class ThermalHistogramTests: XCTestCase {
    private func frame(_ rawValue: (Int) -> UInt16) throws -> ThermalFrame {
        var bytes = Data(repeating: 0, count: 196608)
        for index in 0..<(256 * 192) {
            let value = rawValue(index)
            bytes[98304 + index * 2] = UInt8(value & 255)
            bytes[98304 + index * 2 + 1] = UInt8(value >> 8)
        }
        return try ThermalFrame(yuyv: bytes)
    }

    func testIncludesEveryPixelAndBothEndpoints() throws {
        let histogram = ThermalHistogram(frame: try frame { $0 < 32768 ? 19200 : 22272 })
        XCTAssertEqual(histogram.counts.count, 48)
        XCTAssertEqual(histogram.counts.first, 32768)
        XCTAssertEqual(histogram.counts.last, 16384)
        XCTAssertEqual(histogram.counts.reduce(0, +), 49152)
        XCTAssertEqual(histogram.sampleCount, 49152)
        XCTAssertEqual(histogram.peakCount, 32768)
        XCTAssertEqual(histogram.lower, 26.85, accuracy: 0.0001)
        XCTAssertEqual(histogram.upper, 74.85, accuracy: 0.0001)
        XCTAssertEqual(histogram.temperatureDifference, 48, accuracy: 0.0001)
        XCTAssertEqual(histogram.average, 42.85, accuracy: 0.0001)
        XCTAssertEqual(histogram.averagePosition, 1.0 / 3.0, accuracy: 0.0001)
    }

    func testUniformSceneHasFiniteRangeAndOnePopulatedBin() throws {
        let histogram = ThermalHistogram(frame: try frame { _ in 19200 })
        XCTAssertEqual(histogram.upper - histogram.lower, 0.5, accuracy: 0.0001)
        XCTAssertEqual((histogram.upper + histogram.lower) / 2, 26.85, accuracy: 0.0001)
        XCTAssertEqual(histogram.counts.filter { $0 > 0 }, [49152])
        XCTAssertEqual(histogram.peakCount, histogram.sampleCount)
        XCTAssertEqual(histogram.temperatureDifference, 0)
        XCTAssertEqual(histogram.average, 26.85, accuracy: 0.0001)
        XCTAssertEqual(histogram.averagePosition, 0.5)
    }

    func testFullSensorWordRangeDoesNotDropOutliers() throws {
        let histogram = ThermalHistogram(frame: try frame { index in
            index == 0 ? 0 : (index == 1 ? UInt16.max : 19200)
        })
        XCTAssertEqual(histogram.counts.first, 1)
        XCTAssertEqual(histogram.counts.last, 1)
        XCTAssertEqual(histogram.counts.reduce(0, +), 49152)
        XCTAssertEqual(histogram.peakCount, 49150)
    }

    func testSubzeroRangeUsesMeasuredDifferenceAndPixelWeightedAverage() throws {
        let histogram = ThermalHistogram(frame: try frame { $0 < 12288 ? 16000 : 16640 })
        XCTAssertEqual(histogram.minimum, -23.15, accuracy: 0.0001)
        XCTAssertEqual(histogram.maximum, -13.15, accuracy: 0.0001)
        XCTAssertEqual(histogram.temperatureDifference, 10, accuracy: 0.0001)
        XCTAssertEqual(histogram.average, -15.65, accuracy: 0.0001)
        XCTAssertEqual(histogram.averagePosition, 0.75, accuracy: 0.0001)
    }
}
