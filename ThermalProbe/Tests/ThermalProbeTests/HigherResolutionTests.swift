import XCTest
@testable import ThermalBurst

final class HigherResolutionTests: XCTestCase {
    func testFourTimesFallbackUsesThePinnedPreviewAndRejectsInvalidInput() throws {
        let frames = (0..<8).map { BurstPlane(width:32,height:32,values:[Float](repeating:25,count:1024),time:Double($0)*0.04,sequence:$0) }
        let preview = (0..<64*64).map { Float($0%128)/67-20 }
        let result = try HigherResolutionExperiment().reconstruct(frames,preview:preview)
        let expected = BurstPlane(width:64,height:64,values:preview,time:0,sequence:0).doubled()
        XCTAssertEqual(result.values.map(\.bitPattern),expected.map(\.bitPattern))
        XCTAssertEqual(result.values.count,128*128)
        XCTAssertTrue(result.support.allSatisfy{$0 == 0})
        XCTAssertNotNil(result.fallbackReason)
        XCTAssertThrowsError(try HigherResolutionExperiment().reconstruct(frames,preview:[1]))
        var invalid = preview; invalid[1] = .nan
        XCTAssertThrowsError(try HigherResolutionExperiment().reconstruct(frames,preview:invalid))
        XCTAssertThrowsError(try HigherResolutionExperiment(iterations:481).reconstruct(frames))
        XCTAssertThrowsError(try HigherResolutionExperiment().reconstruct(Array(repeating:frames[0],count:25)))
    }
}
