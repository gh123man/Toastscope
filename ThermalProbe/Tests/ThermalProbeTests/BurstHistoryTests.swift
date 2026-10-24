import XCTest
import ThermalBurst

final class BurstHistoryTests: XCTestCase {
    private func plane(_ sequence: Int, time: Double? = nil) -> BurstPlane {
        BurstPlane(width:32,height:32,values:Array(repeating:25,count:1024),time:time ?? Double(sequence)*0.04,sequence:sequence)
    }
    func testHistoryRetainsNewestEightAcrossSlowRendering() {
        var history = BurstHistory()
        for i in 0..<8 { history.append(plane(i)) }
        let snapshot = history.frames
        for i in 8..<40 { history.append(plane(i)) }
        XCTAssertEqual(snapshot.map(\.sequence),Array(0..<8))
        XCTAssertEqual(history.frames.map(\.sequence),Array(32..<40))
        XCTAssertEqual(history.frames.last?.values.first,25)
    }
    func testDiscontinuitiesDiscardOldHistory() {
        for next in [plane(3),plane(1),plane(2,time:1),plane(2,time:0.02)] {
            var history = BurstHistory()
            history.append(plane(0)); history.append(plane(1)); history.append(next)
            XCTAssertEqual(history.frames.count,1)
            XCTAssertEqual(history.frames.last?.time,next.time)
        }
    }
    func testResetStartsFreshAndIdenticalFramesDoNotInventDetail() throws {
        var history = BurstHistory()
        for i in 0..<8 { history.append(plane(i)) }
        let result = try BurstReconstructor().reconstruct(history.frames)
        XCTAssertEqual(result.values,result.baseline)
        XCTAssertTrue(result.support.allSatisfy{$0 == 0})
        history.reset()
        history.append(plane(50))
        XCTAssertEqual(history.frames.map(\.sequence),[50])
    }
}
