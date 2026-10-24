import XCTest
@testable import ThermalBurst

final class LocalBurstTests: XCTestCase {
    private func scene(_ x: Float, _ y: Float) -> Float {
        25 + sin(x*0.25) + 0.7*cos(y*0.29) + 0.5*sin(x*0.14+y*0.16)
    }
    private func frames(_ count: Int = 24, flat: Bool = false) -> [BurstPlane] {
        let shifts: [SIMD2<Float>] = [SIMD2(-0.6,0.2),SIMD2(0.1,-0.45),SIMD2(0.55,0.4),SIMD2(-0.3,-0.35),SIMD2(0.8,-0.1),SIMD2(0.25,0.65),SIMD2(-0.55,0.55),SIMD2(0,0)]
        return (0..<count).map { i in
            let d = shifts[i%8]
            let values = (0..<64*64).map { p -> Float in
                if flat { return 25 }
                let x = Float(p%64), y = Float(p/64)
                return (scene(x+d.x+0.25,y+d.y+0.25)+scene(x+d.x+0.75,y+d.y+0.25)+scene(x+d.x+0.25,y+d.y+0.75)+scene(x+d.x+0.75,y+d.y+0.75))/4
            }
            return BurstPlane(width:64,height:64,values:values,time:Double(i)*0.04,sequence:i)
        }
    }
    func testSelectsBoundedDiverseFramesAndPreservesReference() throws {
        let input = frames(), copy = input.map(\.values)
        let result = try LocalBurstReconstructor(iterations:20,maximumFrames:4).reconstruct(input)
        XCTAssertEqual(result.candidateCount,24)
        XCTAssertEqual(result.selectedSequences.count,4)
        XCTAssertEqual(result.selectedSequences.last,23)
        XCTAssertTrue(result.selectedSequences.contains{$0 < 16},"Selection should be able to use older useful phases")
        XCTAssertEqual(input.map(\.values),copy)
        XCTAssertEqual(result.image.baseline,input.last!.doubled())
        XCTAssertTrue(result.image.support.contains{$0 > 0.5})
        XCTAssertTrue(result.image.values.allSatisfy(\.isFinite))
    }
    func testExactFallbackPreservesThePreviouslyDisplayedPlane() throws {
        let result = try LocalBurstReconstructor().reconstruct(frames(8,flat:true))
        XCTAssertEqual(result.image.values,result.image.baseline)
        XCTAssertTrue(result.image.support.allSatisfy{$0 == 0})
        let preview = result.image.values.indices.map { Float($0%8192)/67 - 20 }
        XCTAssertEqual(try result.preservingPreview(preview).map(\.bitPattern),preview.map(\.bitPattern))
        XCTAssertThrowsError(try result.preservingPreview([0]))
        var invalid = preview; invalid[0] = .nan
        XCTAssertThrowsError(try result.preservingPreview(invalid))
    }
    func testRejectsDiscontinuousStaleNonfiniteAndUnboundedInputs() throws {
        let valid = frames(8)
        var invalid = valid; invalid.remove(at:3)
        XCTAssertThrowsError(try LocalBurstReconstructor().reconstruct(invalid))
        XCTAssertThrowsError(try LocalBurstReconstructor().reconstruct(frames(25)))
        XCTAssertThrowsError(try LocalBurstReconstructor(iterations:201).reconstruct(valid))
        XCTAssertThrowsError(try LocalBurstReconstructor(maximumFrames:13).reconstruct(valid))
        invalid = valid; invalid[4] = BurstPlane(width:64,height:64,values:valid[4].values,time:2,sequence:4)
        XCTAssertThrowsError(try LocalBurstReconstructor().reconstruct(invalid))
        var pixels = valid[4].values; pixels[3] = .infinity
        invalid = valid; invalid[4] = BurstPlane(width:64,height:64,values:pixels,time:0.16,sequence:4)
        XCTAssertThrowsError(try LocalBurstReconstructor().reconstruct(invalid))
    }
}
