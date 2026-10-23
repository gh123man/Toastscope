import Foundation
import XCTest
@testable import ThermalProbeCore

final class ThermalDecoderTests: XCTestCase {
    func testLittleEndianBottomHalfWithPadding() throws {
        let stride = 528
        var data = Data(repeating: 0xff, count: stride * 384)
        for y in 192..<384 { for x in 0..<256 {
            let i = y * stride + x * 2
            data[i] = 0x00; data[i+1] = 0x4b // 19200 / 64 K = 26.85 C
        } }
        let center = (192 + 96) * stride + 128 * 2
        data[center] = 0x40; data[center+1] = 0x4b
        let frame = try ThermalFrame(yuyv: data, bytesPerRow: stride)
        XCTAssertEqual(frame.celsius.count, 49152)
        XCTAssertEqual(frame.minimum, 26.85, accuracy: 0.0001)
        XCTAssertEqual(frame.maximum, 27.85, accuracy: 0.0001)
        XCTAssertEqual(frame.center, 27.85, accuracy: 0.0001)
    }
    func testRejectsTruncatedOrInvalidStride() {
        XCTAssertThrowsError(try ThermalFrame(yuyv: Data(count: 196607)))
        XCTAssertThrowsError(try ThermalFrame(yuyv: Data(count: 196608), bytesPerRow: 511))
        XCTAssertThrowsError(try ThermalFrame(yuyv: Data(), bytesPerRow: Int.max))
    }
}
