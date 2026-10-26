import XCTest
import ThermalProbeCore
import ThermalBurst

final class ThermalPreviewDenoiserTests: XCTestCase {
    private func noise(_ count: Int, sigma: Float) -> [Float] {
        var state: UInt64 = 731
        return (0..<count).map { _ in
            var sum: Float = 0
            for _ in 0..<12 {
                state = state &* 6364136223846793005 &+ 1
                sum += Float((state >> 32) & 65535)/65535
            }
            return (sum-6)*sigma
        }
    }
    private func rmse(_ values: [Float], _ truth: [Float]) -> Float {
        sqrt(zip(values,truth).reduce(Float(0)) { $0+($1.0-$1.1)*($1.0-$1.1) }/Float(values.count))
    }

    func testQuantizedFlatFieldAndInterpolatedFallbackLoseSnowWithoutBias() {
        let w = 64, h = 48
        let source = noise(w*h,sigma:0.06).map { ((25+$0)*64).rounded()/64 }
        let sigma = ThermalPreviewDenoiser.noiseSigma(source,width:w,height:h)
        XCTAssertEqual(sigma,0.06,accuracy:0.012)
        let doubled = BurstPlane(width:w,height:h,values:source,time:0,sequence:0).doubled()
        for (values,width,height,radius) in [(source,w,h,2),(doubled,w*2,h*2,4)] {
            let truth = [Float](repeating:25,count:values.count)
            let result = ThermalPreviewDenoiser.smooth(values,width:width,height:height,noiseSigma:sigma,radius:radius)
            XCTAssertLessThan(rmse(result,truth),rmse(values,truth)*0.5)
            XCTAssertEqual(result.reduce(0,+)/Float(result.count),25,accuracy:0.005)
            print("Flat field \(width)×\(height): RMSE \(rmse(values,truth)) → \(rmse(result,truth)) °C")
        }
    }

    func testEdgesThinLinesAndSmallHotSpotRetainContrastWithoutOvershoot() {
        let w = 128, h = 96
        var truth = [Float](repeating:25,count:w*h)
        for y in 0..<h { for x in w/2..<w { truth[y*w+x] = 26 } }
        for y in 12..<84 { truth[y*w+20] = 26 }
        truth[48*w+40] = 27
        let source = zip(truth,noise(w*h,sigma:0.04)).map(+)
        let sigma = ThermalPreviewDenoiser.noiseSigma(source,width:w,height:h)
        let result = ThermalPreviewDenoiser.smooth(source,width:w,height:h,noiseSigma:sigma,subsample:2)
        XCTAssertLessThan(rmse(result,truth),rmse(source,truth)*0.65)
        XCTAssertGreaterThan(result[48*w+40]-25,1.8,"Keep the isolated hot spot")
        var lineContrast: Float = 0
        for y in 20..<76 { lineContrast += result[y*w+20]-25 }
        lineContrast /= 56
        XCTAssertGreaterThan(lineContrast,0.9)
        var edgeContrast: Float = 0
        for y in 0..<h { edgeContrast += result[y*w+64]-result[y*w+63] }
        edgeContrast /= Float(h)
        XCTAssertGreaterThan(edgeContrast,0.9)
        XCTAssertGreaterThanOrEqual(result.min()!,source.min()!)
        XCTAssertLessThanOrEqual(result.max()!,source.max()!)
    }

    func testNoiselessFieldsRampsAndInvalidInputsAreUnchanged() {
        let w = 32, h = 32
        let ramp = (0..<w*h).map { Float($0%w)/64+Float($0/w)/32+100 }
        XCTAssertEqual(ThermalPreviewDenoiser.noiseSigma(ramp,width:w,height:h),0)
        XCTAssertEqual(ThermalPreviewDenoiser.smooth(ramp,width:w,height:h,noiseSigma:0),ramp)
        let flat = [Float](repeating:500,count:w*h)
        XCTAssertEqual(ThermalPreviewDenoiser.smooth(flat,width:w,height:h,noiseSigma:0.12),flat)
        XCTAssertEqual(ThermalPreviewDenoiser.noiseSigma([],width:0,height:0),0)
        XCTAssertEqual(ThermalPreviewDenoiser.smooth(ramp,width:0,height:h,noiseSigma:0.1),ramp)
        XCTAssertEqual(ThermalPreviewDenoiser.smooth(ramp,width:w,height:h,noiseSigma:.nan),ramp)
    }

    func testDisplayPlaneRoundTripDoesNotChangeOriginalMeasurements() throws {
        let original = noise(256*192,sigma:0.05).map { $0+25 }
        let copy = original
        let doubled = BurstPlane(width:256,height:192,values:original,time:0,sequence:0).doubled()
        let started = ProcessInfo.processInfo.systemUptime
        let result = ThermalPreviewDenoiser.smooth(doubled,width:512,height:384,
            noiseSigma:ThermalPreviewDenoiser.noiseSigma(original,width:256,height:192),subsample:2)
        print("512×384 preview denoise including noise estimate: \((ProcessInfo.processInfo.systemUptime-started)*1000) ms on test host")
        XCTAssertEqual(try ThermalSuperSampledPlane(celsius:result).values(),result)
        XCTAssertEqual(original,copy)
        XCTAssertNotEqual(result,doubled)
    }
}
