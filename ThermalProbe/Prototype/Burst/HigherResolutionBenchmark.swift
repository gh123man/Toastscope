import Foundation

struct HigherResolutionReport: Encodable {
    let name: String
    let width = 1024, height = 768
    let seconds: Double
    let candidates, iterations: Int
    let supportedFraction: Float
    let lower, upper: Float
    let resized2xRMSE, cubic2xRMSE, direct4xRMSE: Double?
    let improvesByFivePercent: Bool?
    let estimatedNoise: Float
    let fallbackReason: String?
    let checks: [String:Bool]
    let limitation = "Offline uncalibrated experiment; synthetic improvements are not measured optical resolution. Real recordings have no high-resolution ground truth."
}

func writeHigherResolution(_ result: HigherResolutionResult, name: String, truth: [Float]? = nil,
                           lower: Float, upper: Float, output: URL) throws -> HigherResolutionReport {
    var checks = ["finite":result.values.allSatisfy(\.isFinite),
                  "unsupported_exact_fallback":result.support.indices.allSatisfy { result.support[$0] != 0 || result.values[$0].bitPattern == result.resizedSnapshot[$0].bitPattern }]
    var resizedError: Double?, cubicError: Double?, directError: Double?
    if let truth {
        // Same 8-sensor-pixel border exclusion at both resolutions.
        resizedError = rmse(result.resizedSnapshot,truth,width:1024,height:768,region:(32,32,992,736))
        cubicError = rmse(result.cubicSnapshot,truth,width:1024,height:768,region:(32,32,992,736))
        directError = rmse(result.values,truth,width:1024,height:768,region:(32,32,992,736))
        checks["whole_frame_nonregression"] = directError! <= resizedError!*1.05
        if result.support.contains(where:{$0 > 0.5}) {
            checks["nonregression_against_bicubic"] = directError! <= cubicError!*1.05
        }
        if ["flat","repeated","one_axis","scene_cut","large_motion"].contains(name) {
            checks["exact_fallback"] = result.values == result.resizedSnapshot
        }
        if name == "mixed_texture_noise" {
            checks["flat_patch_no_noise_amplification"] = rmse(result.values,truth,width:1024,height:768,region:(64,64,400,680)) <= rmse(result.resizedSnapshot,truth,width:1024,height:768,region:(64,64,400,680))*1.1
        }
        if name == "moving_object" {
            checks["motion_region_nonregression"] = rmse(result.values,truth,width:1024,height:768,region:(400,280,660,480)) <= rmse(result.resizedSnapshot,truth,width:1024,height:768,region:(400,280,660,480))*1.05
        }
    }
    var outputs = [("resized-2x",result.resizedSnapshot),("bicubic-2x",result.cubicSnapshot),("direct-4x",result.values),("support",result.support)]
    if let truth { outputs.append(("truth",truth)) }
    for (label,values) in outputs {
        try writeFloatPlane(values,to:output.appendingPathComponent(label+".f32le"))
        try writePNG(values,width:1024,height:768,lower:label == "support" ? 0 : lower,upper:label == "support" ? 1 : upper,to:output.appendingPathComponent(label+".png"))
    }
    let report = HigherResolutionReport(name:name,seconds:result.seconds,candidates:result.candidateCount,iterations:result.iterations,
        supportedFraction:Float(result.support.filter{$0 > 0.5}.count)/Float(result.support.count),lower:lower,upper:upper,
        resized2xRMSE:resizedError,cubic2xRMSE:cubicError,direct4xRMSE:directError,improvesByFivePercent:resizedError.map{directError! < min($0,cubicError!)*0.95},estimatedNoise:result.estimatedNoise,fallbackReason:result.fallbackReason,checks:checks)
    try writeJSON(report,to:output.appendingPathComponent("report.json"))
    return report
}

func higherResolutionFixture(_ name: String) -> (frames:[BurstPlane],truth:[Float]) {
    let kind = name == "rotation" ? "fine_lines" : name
    var frames: [BurstPlane] = []
    var random: UInt64 = 193751
    for i in 0..<24 {
        let cell = (i*7+1)%16
        var dx = i == 23 ? 0.0 : Double(cell%4)/4-0.5
        var dy = i == 23 ? 0.0 : Double(cell/4)/4-0.5
        if name == "flat" || name == "repeated" { dx = 0; dy = 0 }
        if name == "one_axis" { dy = 0 }
        if name == "large_motion" && i != 23 { dx = 12+Double(i); dy = 8+Double(i) }
        let angle = name == "rotation" && i != 23 ? sin(Double(i)*1.9)*0.012 : 0
        var values: [Float] = []; values.reserveCapacity(256*192)
        for y in 0..<192 { for x in 0..<256 {
            var sum = 0.0
            // Independent continuous-scene quadrature, not samples from the
            // discrete 4x forward model. New noise seed is held apart from 2x tests.
            for sy in 0..<8 { for sx in 0..<8 {
                let px = Double(x)+(Double(sx)+0.5)/8, py = Double(y)+(Double(sy)+0.5)/8
                let rx = 128+cos(angle)*(px-128)-sin(angle)*(py-96)+dx
                let ry = 96+sin(angle)*(px-128)+cos(angle)*(py-96)+dy
                sum += syntheticScene(rx,ry,kind:kind,frame:i == 23 ? 7 : i%7)
            } }
            random = random &* 6364136223846793005 &+ 1
            let noiseScale = ["flat","repeated"].contains(name) ? 0 : (name == "noisy_edge" ? 0.12 : 0.04)
            let noise = (Double((random >> 32)&65535)/65535-0.5)*noiseScale
            values.append(Float(((sum/64+noise+273.15)*64).rounded()/64-273.15))
        } }
        frames.append(BurstPlane(width:256,height:192,values:values,time:Double(i)*0.04,sequence:i))
    }
    let truth = (0..<768).flatMap { y in (0..<1024).map { x in integrateScene(x:Double(x)/4,y:Double(y)/4,size:0.25,kind:kind,frame:7) } }
    return (frames,truth)
}

func runHigherResolutionBenchmark(output: URL, selected: String?) throws -> Bool {
    let names = ["slanted_edge","fine_lines","above_2x_nyquist","noisy_edge","rotation","mixed_texture_noise","moving_object","flat","repeated","one_axis","scene_cut","large_motion","low_contrast"]
    if let selected, !names.contains(selected) { throw BurstError.invalidInput("Unknown 4x quality case") }
    var reports: [HigherResolutionReport] = []
    for name in names where selected == nil || selected == name {
        print("4x experiment: \(name)"); fflush(stdout)
        let fixture = higherResolutionFixture(name)
        let result = try HigherResolutionExperiment().reconstruct(fixture.frames)
        let folder = output.appendingPathComponent(name)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try saveSyntheticBurst(fixture.frames,to:folder)
        let report = try writeHigherResolution(result,name:name,truth:fixture.truth,lower:24,upper:34,output:folder)
        reports.append(report)
        print(String(format:"  resized 2x %.5f cubic %.5f direct 4x %.5f, %.2fs, support %.1f%% %@, improvement %@",report.resized2xRMSE!,report.cubic2xRMSE!,report.direct4xRMSE!,report.seconds,100*report.supportedFraction,report.checks.values.allSatisfy{$0} ? "PASS" : "FAIL",report.improvesByFivePercent == true ? "YES" : "NO")); fflush(stdout)
    }
    try writeJSON(reports,to:output.appendingPathComponent("higher-resolution-report.json"))
    return reports.allSatisfy{$0.checks.values.allSatisfy{$0}}
}
