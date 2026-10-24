import XCTest
import ThermalProbeCore

final class ThermalColorizerTests: XCTestCase {
    private func reference(_ values: [Double], palette: ThermalPalette, scale: ThermalScale) -> Data {
        let lut = palette.lookup
        var bytes = [UInt8](repeating:255,count:values.count*4)
        for (i,value) in values.enumerated() {
            let color = lut[scale.index(for:value)]
            bytes[i*4] = UInt8((color >> 16) & 255)
            bytes[i*4+1] = UInt8((color >> 8) & 255)
            bytes[i*4+2] = UInt8(color & 255)
        }
        return Data(bytes)
    }
    func testColorBytesMatchOriginalAtEveryPaletteBoundary() {
        for scale in [ThermalScale(minimum:20,maximum:40),ThermalScale(minimum:-10.1,maximum:-9.4),ThermalScale(minimum:27,maximum:27)] {
            var values = [scale.lower-100,scale.upper+100]
            for i in 0...255 {
                let boundary = scale.lower+Double(i)/255*(scale.upper-scale.lower)
                values += [boundary.nextDown,boundary,boundary.nextUp]
            }
            for palette in ThermalPalette.allCases {
                XCTAssertEqual(ThermalColorizer.rgba(values,palette:palette,scale:scale),reference(values,palette:palette,scale:scale))
                let floats = values.map(Float.init)
                XCTAssertEqual(ThermalColorizer.rgba(floats,palette:palette,scale:scale),reference(floats.map(Double.init),palette:palette,scale:scale))
            }
        }
    }
    func testImageBytesOwnStorageAcrossLaterRenders() {
        let scale = ThermalScale(minimum:20,maximum:40)
        let values = (0..<512*384).map { 20+Double($0%256)/255*20 }
        let first = ThermalColorizer.rgba(values,palette:.iron,scale:scale)
        _ = ThermalColorizer.rgba(values.map(Float.init),palette:.arctic,scale:scale)
        XCTAssertEqual(first,reference(values,palette:.iron,scale:scale))
        XCTAssertEqual(ThermalColorizer.rgba([Float](),palette:.iron,scale:scale),Data())
    }
}
