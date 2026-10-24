import XCTest
@testable import ThermalBurst

final class MetalBurstTests: XCTestCase {
    private func fixture(width: Int, height: Int, count: Int) -> [BurstPlane] {
        let phases: [SIMD2<Float>] = [SIMD2(-0.3,0.2), SIMD2(0.25,-0.35), SIMD2(0.4,0.4), .zero]
        return (0..<count).map { f in
            let shift = f == count-1 ? SIMD2<Float>.zero : phases[f % phases.count]
            let values = (0..<width*height).map { i -> Float in
                let x = Float(i%width)+shift.x, y = Float(i/width)+shift.y
                return 27 + sin(x*0.17) + cos(y*0.23) + 0.4*sin(x*0.13+y*0.19)
            }
            return BurstPlane(width:width,height:height,values:values,time:Double(f)*0.04,sequence:f)
        }
    }

    func testMetalReuseAcrossSizesCountsAndIterationParity() throws {
        guard MetalBurstReconstructor.isAvailable else { throw XCTSkip("No Metal device") }
        let gpu = try MetalBurstReconstructor()
        // Grow then shrink the buffers; use both odd/even iterations, odd dimensions,
        // all supported frame-count extremes and a non-divisible dispatch grid.
        var solvedCases = 0
        for (w,h,count,iterations) in [(32,32,2,1),(65,49,12,7),(48,37,8,60),(32,32,8,2)] {
            let frames = fixture(width:w,height:h,count:count)
            let cpu = try BurstReconstructor(iterations:iterations).reconstruct(frames)
            let first = try gpu.reconstruct(frames,iterations:iterations)
            let repeated = try gpu.reconstruct(frames,iterations:iterations)
            XCTAssertEqual(first.backend,"Metal")
            XCTAssertEqual(first.alignments,cpu.alignments)
            XCTAssertEqual(first.support,cpu.support)
            XCTAssertEqual(first.baseline,cpu.baseline)
            XCTAssertEqual(first.values,repeated.values,"Reused buffers must not leak stale data")
            XCTAssertLessThan(zip(first.values,cpu.values).map { abs($0-$1) }.max()!,0.0001)
            if cpu.solveSeconds > 0 {
                solvedCases += 1
                XCTAssertGreaterThan(first.solveSeconds,0,"Exercise the same solver/fallback decision")
            } else { XCTAssertEqual(first.solveSeconds,0) }
            for i in first.support.indices where first.support[i] == 0 { XCTAssertEqual(first.values[i],first.baseline[i]) }
        }
        XCTAssertGreaterThanOrEqual(solvedCases,2,"Exercise both reconstruction and small-image fallback")
    }

    func testPreviewFallsBackOnInitializationAndExecutionFailures() throws {
        enum Failure: Error { case injected }
        let frames = fixture(width:32,height:32,count:8)
        let reference = try BurstReconstructor().reconstruct(frames)
        for failDuringInitialization in [true,false] {
            var initializations = 0, executions = 0
            let preview = AcceleratedBurstReconstructor(factory: {
                initializations += 1
                if failDuringInitialization { throw Failure.injected }
                return { _ in executions += 1; throw Failure.injected }
            })
            for _ in 0..<2 {
                let result = try preview.reconstruct(frames)
                XCTAssertEqual(result.backend,"CPU fallback")
                XCTAssertEqual(result.values,reference.values)
                XCTAssertEqual(result.support,reference.support)
            }
            XCTAssertEqual(initializations,1)
            XCTAssertEqual(executions,failDuringInitialization ? 0 : 1)
        }
    }

    func testSeparableMaskMatchesReferenceIncludingBorders() {
        for (w,h) in [(32,32),(65,49),(256,192)] {
            let mask = (0..<w*h).map { Float(($0*73+19)%101)/100 }
            var reference = mask
            for y in 3..<h-3 { for x in 3..<w-3 {
                var value = mask[y*w+x]
                for ky in -2...2 { for kx in -2...2 { value = min(value,mask[(y+ky)*w+x+kx]) } }
                reference[y*w+x] = value
            } }
            XCTAssertEqual(MetalBurstSolver.erode(mask,width:w,height:h),reference)
        }
    }

    func testPreparedHistoryChecksContentAndEvictsOldFrames() throws {
        guard MetalBurstReconstructor.isAvailable else { throw XCTSkip("No supported Metal device") }
        let solver = try MetalBurstSolver()
        let original = fixture(width:48,height:37,count:8)
        XCTAssertEqual(solver.prepare(original).map(\.values),original.map { $0.blurred().blurred().values })
        var changed = original
        let frame = original[0]
        changed[0] = BurstPlane(width:frame.width,height:frame.height,values:frame.values.map { $0+1 },time:frame.time,sequence:frame.sequence)
        XCTAssertEqual(solver.prepare(changed).map(\.values),changed.map { $0.blurred().blurred().values })
        let smaller = fixture(width:32,height:32,count:2)
        XCTAssertEqual(solver.prepare(smaller).count,2)
        XCTAssertEqual(solver.prepare(original).map(\.values),original.map { $0.blurred().blurred().values })
    }

    func testMetalRejectsInvalidHistoryAndRecovers() throws {
        guard MetalBurstReconstructor.isAvailable else { throw XCTSkip("No Metal device") }
        let gpu = try MetalBurstReconstructor()
        let frames = fixture(width:48,height:37,count:8)
        XCTAssertThrowsError(try gpu.reconstruct([]))
        XCTAssertThrowsError(try gpu.reconstruct([frames[0],frames[0]]))
        XCTAssertThrowsError(try gpu.reconstruct(frames,iterations:0))
        XCTAssertThrowsError(try gpu.reconstruct(frames,iterations:201))
        let invalid = BurstPlane(width:48,height:37,values:Array(repeating:.nan,count:48*37),time:0,sequence:0)
        XCTAssertThrowsError(try gpu.reconstruct([invalid,frames[1]]))
        let good = try gpu.reconstruct(frames)
        XCTAssertEqual(good.backend,"Metal")
        XCTAssertTrue(good.values.allSatisfy(\.isFinite))
    }
}
