import XCTest
import ThermalProbeCore
@testable import ThermalBurst

final class ThermalReconstructionQualityTests: XCTestCase {
    func testCubicUpsamplingPreservesBoundsConstantsAndPixelCenters() throws {
        let w = 32, h = 24
        let flat = [Float](repeating: 500, count: w*h)
        XCTAssertEqual(ThermalDisplayResampler.doubled(flat, width: w, height: h), [Float](repeating: 500, count: w*h*4))
        let edge = (0..<w*h).map { Float($0%w < 16 ? 20 : 30) }
        let output = try XCTUnwrap(ThermalDisplayResampler.doubled(edge, width: w, height: h))
        XCTAssertEqual(output.count,w*h*4)
        XCTAssertEqual(output.min(),20); XCTAssertEqual(output.max(),30)
        // A step is narrower than bilinear's 25/75% transition, without overshoot.
        XCTAssertLessThan(output[20*w*2+31],22.5)
        XCTAssertGreaterThan(output[20*w*2+32],27.5)
        let ramp = (0..<w*h).map { Float($0%w) }
        let doubled = try XCTUnwrap(ThermalDisplayResampler.doubled(ramp, width:w,height:h))
        for x in 4..<w*2-4 { XCTAssertEqual(doubled[10*w*2+x],(Float(x)+0.5)/2-0.5,accuracy:0.00001) }
        XCTAssertNil(ThermalDisplayResampler.doubled([.nan],width:1,height:1))
        XCTAssertNil(ThermalDisplayResampler.doubled([],width:Int.max,height:24))
    }

    func testTemporalRejectsTinyInputsWithoutFormingInvalidRanges() {
        let frames = (0..<2).map { BurstPlane(width:3,height:3,values:Array(repeating:25,count:9),time:Double($0)*0.04,sequence:$0) }
        XCTAssertNil(BurstTemporalDenoiser.filter(frames,alignments:[BurstAlignment(),BurstAlignment()],noiseSigma:0.06))
    }

    func testFastFilterBoundsCorrectionAndFallsBackForOddDimensions() {
        let source: [Float] = (0..<32*24).map { $0 == 300 ? 28 : 25+Float($0%7)*0.01 }
        let output = ThermalPreviewDenoiser.smooth(source,width:32,height:24,noiseSigma:0.05,subsample:2)
        XCTAssertTrue(zip(source,output).allSatisfy { abs($0-$1) <= 0.050002 })
        let flat = Array(repeating:Float(500),count:32*24)
        XCTAssertEqual(ThermalPreviewDenoiser.smooth(flat,width:32,height:24,noiseSigma:0.1,subsample:2),flat)
        let odd = Array(source.prefix(31*23))
        XCTAssertEqual(ThermalPreviewDenoiser.smooth(odd,width:31,height:23,noiseSigma:0.05,subsample:2),
                       ThermalPreviewDenoiser.smooth(odd,width:31,height:23,noiseSigma:0.05))
    }

    private func burst() -> [BurstPlane] {
        var seed: UInt64 = 81
        return (0..<4).map { frame in
            let values: [Float] = (0..<64*48).map { _ in
                var noise: Float = 0
                for _ in 0..<12 { seed = seed &* 6364136223846793005 &+ 1; noise += Float((seed >> 32)&65535)/65535 }
                return 25+(noise-6)*0.06
            }
            return BurstPlane(width:64,height:48,values:values,time:Double(frame)*0.04,sequence:frame)
        }
    }
    private var alignments: [BurstAlignment] { (0..<4).map { _ in BurstAlignment(reason:"ambiguous or textureless alignment") } }
    func testTemporalAveragingReducesFlatNoiseWithoutBias() throws {
        let frames = burst()
        let result = try XCTUnwrap(BurstTemporalDenoiser.filter(frames,alignments:alignments,noiseSigma:0.06))
        let indices = (4..<44).flatMap { y in (4..<60).map { y*64+$0 } }
        func error(_ values: [Float]) -> Float { sqrt(indices.reduce(Float(0)) { $0+pow(values[$1]-25,2) }/Float(indices.count)) }
        XCTAssertLessThan(error(result),error(frames.last!.values)*0.65)
        XCTAssertEqual(result.reduce(0,+)/Float(result.count),25,accuracy:0.005)
    }
    func testTemporalRejectsCutsAndMovingThinHotspotsAndDuplicateEvidence() throws {
        var frames = burst()
        let last = frames.last!
        let cut = BurstPlane(width:64,height:48,values:last.values.map { $0+2 },time:last.time,sequence:last.sequence)
        frames[3] = cut
        XCTAssertEqual(BurstTemporalDenoiser.filter(frames,alignments:alignments,noiseSigma:0.06),cut.values)
        frames = burst()
        var values = last.values
        values[24*64+32] = 27
        frames[3] = BurstPlane(width:64,height:48,values:values,time:last.time,sequence:last.sequence)
        let filtered = try XCTUnwrap(BurstTemporalDenoiser.filter(frames,alignments:alignments,noiseSigma:0.06))
        for y in 23...25 { for x in 31...33 { XCTAssertEqual(filtered[y*64+x],values[y*64+x]) } }
        frames = (0..<4).map { BurstPlane(width:64,height:48,values:last.values,time:Double($0)*0.04,sequence:$0) }
        XCTAssertEqual(BurstTemporalDenoiser.filter(frames,alignments:alignments,noiseSigma:0.06),last.values)
        frames[2] = BurstPlane(width:64,height:48,values:last.values,time:0.5,sequence:2)
        XCTAssertNil(BurstTemporalDenoiser.filter(frames,alignments:alignments,noiseSigma:0.06))
    }
    func testTemporalRejectsBadAlignmentAndSupportsSignedTranslation() throws {
        let w = 64, h = 48
        let reference = (0..<w*h).map { 25+Float($0%w)*0.005 }
        let source: [Float] = (0..<w*h).map { i in
            let x = min(w-1, i%w+1)
            return Float(25)+Float(x)*Float(0.005)
        }
        let frames = [BurstPlane(width:w,height:h,values:source,time:0,sequence:0), BurstPlane(width:w,height:h,values:reference,time:0.04,sequence:1)]
        let filtered = try XCTUnwrap(BurstTemporalDenoiser.filter(frames,alignments:[BurstAlignment(dx:1,reason:"aligned"),BurstAlignment()],noiseSigma:0.06))
        for y in 4..<h-4 { for x in 4..<w-4 { XCTAssertEqual(filtered[y*w+x],reference[y*w+x],accuracy:0.00001) } }
        XCTAssertEqual(BurstTemporalDenoiser.filter(frames,alignments:[BurstAlignment(reason:"inconsistent scene"),BurstAlignment()],noiseSigma:0.06),reference)
    }
}
