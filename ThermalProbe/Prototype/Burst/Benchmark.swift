import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

func writePNG(_ values: [Float], width: Int, height: Int, lower: Float, upper: Float, to url: URL) throws {
    let bytes = values.flatMap { value -> [UInt8] in
        let v = UInt8(max(0,min(255,((value-lower)/(upper-lower)*255).rounded())))
        return [v,v,v,255]
    }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let image = CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,
        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
        provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw BurstError.invalidInput("Cannot create PNG") }
    CGImageDestinationAddImage(destination,image,nil)
    guard CGImageDestinationFinalize(destination) else { throw BurstError.invalidInput("Cannot write PNG") }
}
func writeFloatPlane(_ values: [Float], to url: URL) throws {
    var bytes = Data()
    for value in values { var word = value.bitPattern.littleEndian; withUnsafeBytes(of:&word) { bytes.append(contentsOf:$0) } }
    try bytes.write(to:url,options:.atomic)
}
func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
    try encoder.encode(value).write(to:url,options:.atomic)
}

struct CaseReport: Codable {
    var name: String
    var baselineRMSE: Double
    var reconstructionRMSE: Double
    var baselineGrayscaleEquivalentRMSE: Double
    var reconstructionGrayscaleEquivalentRMSE: Double
    var metalFXGrayscaleEquivalentRMSE: Double?
    var improvementPercent: Double
    var alignmentMaxError: Float
    var supportedFraction: Float
    var phaseCount: Int
    var seconds: Double
    var detailMetrics: [String: Double]
    var checks: [String: Bool]
    var alignments: [BurstAlignment]
}
struct BenchmarkReport: Encodable {
    let schemaVersion = 1
    let syntheticOnly = true
    let gpuAvailable = MetalBurstReconstructor.isAvailable
    let realCameraGate = "CPU preview received positive user feedback; GPU path still needs physical iPad quality/performance validation."
    let model = "Independent analytic scene quadrature, thermal quantization and noise; reconstruction assumes translated box-integrating pixels. Not a calibrated camera model."
    let metalFXComparison = "Current application scaler, grayscale 20–40 C, full chronological burst; 8-bit display errors converted to equivalent C, not thermometry."
    var cases: [CaseReport]
    let suiteComplete: Bool
    var passed = false
}

func syntheticScene(_ x: Double, _ y: Double, kind: String, frame: Int) -> Double {
    if kind == "flat" { return 27 }
    let background = 27 + 0.6*sin(x*0.12) + 0.5*cos(y*0.17) + 0.4*sin(x*0.09+y*0.13)
    var value: Double
    if kind.hasSuffix("_edge") {
        value = background + 3*(1+tanh((x-110-0.23*y)/0.32))/2
    } else if kind.hasSuffix("_lines") {
        let envelope = exp(-pow((x-130)/45,8)-pow((y-100)/55,8))
        value = background + 1.5*envelope*cos(2*Double.pi*0.65*x+0.4) + 2*exp(-pow((x-65)/9,2)-pow((y-90)/13,2))
    } else {
        value = background + 2*exp(-pow((x-80)/12,2)-pow((y-50)/9,2))
        if kind.hasSuffix("_object") {
            let center = frame == 7 ? 150.0 : 110.0+Double(frame)*2
            value += 5*(1+tanh((x-center+6)/0.3))/2*(1-tanh((x-center-6)/0.3))/2
                * (1+tanh((y-75)/0.3))/2*(1-tanh((y-115)/0.3))/2
        }
        if kind == "scene_cut" && frame < 7 { value = 32 + 2*sin(x*0.3-y*0.15) }
    }
    if kind == "low_contrast" { return 27+(value-27)*0.025 }
    return value
}

func integrateScene(x: Double, y: Double, size: Double, kind: String, frame: Int) -> Float {
    // Integrate the continuous scene independently of the reconstruction's discrete operator.
    let samples = 6
    var value = 0.0
    for sy in 0..<samples { for sx in 0..<samples {
        value += syntheticScene(x+(Double(sx)+0.5)*size/Double(samples), y+(Double(sy)+0.5)*size/Double(samples),kind:kind,frame:frame)
    } }
    return Float(value/Double(samples*samples))
}

func syntheticBurst(_ kind: String) -> (frames:[BurstPlane], truth:[Float], shifts:[SIMD2<Float>]) {
    let w = 256, h = 192
    var shifts: [SIMD2<Float>] = [SIMD2(-0.65,0.2),SIMD2(0.12,-0.45),SIMD2(0.55,0.4),SIMD2(-0.3,-0.35),SIMD2(0.8,-0.1),SIMD2(0.25,0.65),SIMD2(-0.55,0.55),SIMD2(0,0)]
    if kind == "translated_edge" {
        shifts = [SIMD2(-2.65,1.2),SIMD2(2.12,-1.45),SIMD2(1.55,2.4),SIMD2(-1.3,-2.35),SIMD2(2.8,-0.1),SIMD2(0.25,-2.65),SIMD2(-2.55,2.55),SIMD2(0,0)]
    }
    if kind.hasPrefix("panning_") {
        shifts = [SIMD2(-6.65,3.2),SIMD2(5.12,-3.45),SIMD2(4.55,5.4),SIMD2(-5.3,-6.35),SIMD2(6.8,-0.1),SIMD2(0.25,-5.65),SIMD2(-5.55,4.55),SIMD2(0,0)]
    }
    if kind == "repeated" || kind == "flat" { shifts = shifts.map { _ in SIMD2(0,0) } }
    if kind == "large_motion" { shifts = shifts.enumerated().map { $0.offset == 7 ? SIMD2(0,0) : SIMD2(Float(12+$0.offset),Float(8+$0.offset)) } }
    if kind == "one_axis" { shifts = shifts.map { SIMD2($0.x,0) } }
    var seed: UInt64 = kind == "noisy_edge" ? 731984 : 20261024
    let frames = shifts.enumerated().map { index,shift -> BurstPlane in
        var values: [Float] = []; values.reserveCapacity(w*h)
        for y in 0..<h { for x in 0..<w {
            let v = integrateScene(x:Double(x)+Double(shift.x),y:Double(y)+Double(shift.y),size:1,kind:kind,frame:index)
            seed = seed &* 6364136223846793005 &+ 1
            let noise = kind == "flat" || kind == "repeated" ? Float(0) : (Float((seed >> 32) & 65535)/65535-0.5)*(kind == "noisy_edge" ? 0.12 : 0.04)
            let raw = ((Double(v+noise)+273.15)*64).rounded()
            values.append(Float(raw/64-273.15))
        } }
        return BurstPlane(width:w,height:h,values:values,time:Double(index)*0.04,sequence:index)
    }
    var truth: [Float] = []; truth.reserveCapacity(w*h*4)
    for y in 0..<h*2 { for x in 0..<w*2 { truth.append(integrateScene(x:Double(x)/2,y:Double(y)/2,size:0.5,kind:kind,frame:7)) } }
    return (frames,truth,shifts)
}

func rmse(_ a:[Float], _ b:[Float], width:Int, height:Int, region: (Int,Int,Int,Int)? = nil) -> Double {
    let bounds = region ?? (16,16,width-16,height-16)
    var sum = 0.0, count = 0.0
    for y in bounds.1..<bounds.3 { for x in bounds.0..<bounds.2 {
        let d = Double(a[y*width+x]-b[y*width+x]); sum += d*d; count += 1
    } }
    return sqrt(sum/count)
}

func metalFX(_ frames:[BurstPlane], lower:Float = 20, upper:Float = 40) throws -> [Float]? {
    guard TemporalPreviewUpscaler.isSupported else { return nil }
    guard let scaler = TemporalPreviewUpscaler() else { throw BurstError.invalidInput("Supported MetalFX device failed to initialize") }
    var last: CGImage?
    for frame in frames {
        let bytes = frame.values.flatMap { v -> [UInt8] in
            let gray = UInt8(max(0,min(255,((v-lower)/(upper-lower)*255).rounded())))
            return [gray,gray,gray,255]
        }
        last = scaler.upscale(rgba:bytes,timestamp:Date(timeIntervalSince1970:frame.time),palette:"benchmark-gray",range:Double(lower)...Double(upper))
        if last == nil { throw BurstError.invalidInput("MetalFX GPU execution failed") }
    }
    guard let data = last?.dataProvider?.data else { throw BurstError.invalidInput("Missing MetalFX output") }
    let bytes = data as Data
    return stride(from:0,to:bytes.count,by:4).map { lower+Float(bytes[$0])/255*(upper-lower) }
}


func edgeWidth(_ values: [Float]) -> Double {
    let plane = BurstPlane(width:512,height:384,values:values,time:0,sequence:0)
    var crossings: [Double] = []
    for threshold in [0.1,0.9] {
        var found = 3.0
        for step in 0...240 {
            let t = -3 + Double(step)*0.025
            var response = 0.0
            for y in stride(from:25.0,to:165.0,by:2) {
                let x = 110+0.23*y+t
                let background = 27+0.6*sin(x*0.12)+0.5*cos(y*0.17)+0.4*sin(x*0.09+y*0.13)
                response += (Double(plane.sample(Float(x*2-0.5),Float(y*2-0.5)))-background)/3
            }
            if response/70 >= threshold { found = t; break }
        }
        crossings.append(found)
    }
    return crossings[1]-crossings[0]
}

func lineAmplitude(_ values:[Float]) -> Double {
    var cosine = 0.0, sine = 0.0, count = 0.0
    // Ten complete periods at 0.65 cycles per sensor pixel; avoid window leakage.
    let plane = BurstPlane(width:512,height:384,values:values,time:0,sequence:0)
    for y in stride(from:85.0,to:115.0,by:1) { for i in 0..<200 {
        let x = 120+Double(i)/200*(10/0.65)
        let background = 27+0.6*sin(x*0.12)+0.5*cos(y*0.17)+0.4*sin(x*0.09+y*0.13)
        let v = Double(plane.sample(Float(x*2-0.5),Float(y*2-0.5)))-background
        let phase = 2*Double.pi*0.65*x+0.4
        cosine += v*cos(phase); sine += v*sin(phase); count += 1
    } }
    return 2*hypot(cosine,sine)/count
}

func saveSyntheticBurst(_ frames:[BurstPlane], to folder:URL) throws {
    let folder = folder.appendingPathComponent("input-burst")
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    var entries:[BurstManifest.Frame] = []
    for frame in frames {
        var bytes = Data(repeating:0,count:196608)
        for (i,value) in frame.values.enumerated() {
            let raw = UInt16(((value+273.15)*64).rounded())
            bytes[98304+i*2] = UInt8(raw & 255); bytes[98304+i*2+1] = UInt8(raw >> 8)
        }
        let name = String(format:"synthetic-%03d.yuyv",frame.sequence)
        try bytes.write(to:folder.appendingPathComponent(name),options:.atomic)
        entries.append(BurstManifest.Frame(file:name,sequence:frame.sequence,time:frame.time))
    }
    try writeJSON(BurstManifest(schemaVersion:1,width:256,height:192,format:"packed-yuyv-256x384",frames:entries),to:folder.appendingPathComponent("manifest.json"))
}

func runBenchmark(output:URL, selected:String?) throws -> BenchmarkReport {
    let names = ["slanted_edge","translated_edge","noisy_edge","fine_lines","moving_object","repeated","flat","scene_cut","low_contrast","large_motion","one_axis","panning_edge","panning_lines","panning_object"]
    if let selected, !names.contains(selected) { throw BurstError.invalidInput("Unknown synthetic case") }
    var report = BenchmarkReport(cases:[],suiteComplete:selected == nil)
    let gpu = MetalBurstReconstructor.isAvailable ? try MetalBurstReconstructor() : nil
    for name in names where selected == nil || name == selected {
        print("Running \(name)..."); fflush(stdout)
        let fixture = syntheticBurst(name)
        let result = try BurstReconstructor().reconstruct(fixture.frames)
        let accelerated = try gpu?.reconstruct(fixture.frames)
        var cpuTimings: [Double] = [], gpuTimings: [Double] = []
        if selected != nil, let gpu {
            // Three additional paired runs after initialization/cache warmup. Artifact
            // generation and MetalFX work happen later, outside these timings.
            for _ in 0..<3 {
                cpuTimings.append(try BurstReconstructor().reconstruct(fixture.frames).elapsed)
                gpuTimings.append(try gpu.reconstruct(fixture.frames).elapsed)
            }
        }
        let baselineError = rmse(result.baseline,fixture.truth,width:512,height:384)
        let error = rmse(result.values,fixture.truth,width:512,height:384)
        let sigma = ThermalPreviewDenoiser.noiseSigma(fixture.frames.last!.values,width:256,height:192)
        let temporal = BurstTemporalDenoiser.displayValues(result,frames:fixture.frames,noiseSigma:sigma)
        let display = ThermalPreviewDenoiser.smooth(temporal,width:512,height:384,noiseSigma:sigma,subsample:2)
        let displayError = rmse(display,fixture.truth,width:512,height:384)
        let metal = try metalFX(fixture.frames)
        var alignmentError: Float = 0
        for i in 0..<7 where result.alignments[i].reason == "aligned" {
            alignmentError = max(alignmentError,hypot(result.alignments[i].dx-fixture.shifts[i].x,result.alignments[i].dy-fixture.shifts[i].y))
        }
        var detail: [String:Double] = ["cpu_solve_seconds": result.solveSeconds, "display_rmse": displayError]
        if !cpuTimings.isEmpty {
            detail["cpu_warm_median_seconds"] = cpuTimings.sorted()[1]
            detail["gpu_warm_median_seconds"] = gpuTimings.sorted()[1]
            detail["warm_median_speedup"] = cpuTimings.sorted()[1]/gpuTimings.sorted()[1]
        }
        if let accelerated {
            detail["gpu_total_seconds"] = accelerated.elapsed
            detail["gpu_solve_seconds"] = accelerated.solveSeconds
            detail["gpu_simd_sort"] = accelerated.timings.simdAlignment ? 1 : 0
            detail["gpu_alignment_seconds"] = accelerated.timings.alignment
            detail["gpu_masks_seconds"] = accelerated.timings.masks
            detail["gpu_coverage_seconds"] = accelerated.timings.coverage
            detail["gpu_blend_seconds"] = accelerated.timings.blend
            detail["gpu_total_speedup"] = result.elapsed/accelerated.elapsed
            detail["gpu_max_abs_difference"] = Double(zip(result.values,accelerated.values).map { abs($0-$1) }.max() ?? 0)
            detail["gpu_reconstruction_rmse"] = rmse(accelerated.values,fixture.truth,width:512,height:384)
        }
        if name.hasSuffix("_edge") {
            detail["truth_edge_width_sensor_pixels"] = edgeWidth(fixture.truth)
            detail["bilinear_edge_width_sensor_pixels"] = edgeWidth(result.baseline)
            detail["burst_edge_width_sensor_pixels"] = edgeWidth(result.values)
        }
        if name.hasSuffix("_lines") {
            detail["truth_line_amplitude"] = lineAmplitude(fixture.truth)
            detail["bilinear_line_amplitude"] = lineAmplitude(result.baseline)
            detail["burst_line_amplitude"] = lineAmplitude(result.values)
        }
        var checks: [String:Bool] = ["finite":result.values.allSatisfy{$0.isFinite},
            "display_no_more_than_5_percent_rmse_regression": displayError <= error*1.05]
        // Frozen pre-change display baselines from the same deterministic fixtures.
        // Includes the prior spatial filter, rather than comparing only to raw SR.
        let previousDisplayRMSE: [String: Double] = [
            "slanted_edge": 0.011816, "translated_edge": 0.011988,
            "noisy_edge": 0.023020, "fine_lines": 0.086707,
            "moving_object": 0.032694, "repeated": 0.0033035,
            "flat": 0.0062504, "scene_cut": 0.007835,
            "low_contrast": 0.002621, "large_motion": 0.007835, "one_axis": 0.007835]
        if let previous = previousDisplayRMSE[name] {
            detail["previous_display_rmse"] = previous
            checks["display_within_5_percent_of_previous_pipeline"] = displayError <= previous*1.05+0.000001
        }
        if name == "slanted_edge" || name.hasSuffix("_lines") {
            let high = ThermalDisplayResampler.doubled(display,width:512,height:384)!
            let linear = BurstPlane(width:512,height:384,values:display,time:0,sequence:0).doubled()
            let truth = (0..<768).flatMap { y in (0..<1024).map { x in
                integrateScene(x:Double(x)/4,y:Double(y)/4,size:0.25,kind:name,frame:7)
            } }
            let highError = rmse(high,truth,width:1024,height:768)
            let linearError = rmse(linear,truth,width:1024,height:768)
            detail["display_1024_rmse"] = highError; detail["bilinear_1024_rmse"] = linearError
            checks["bounded_cubic_within_5_percent_of_bilinear"] = highError <= linearError*1.05
        }
        if let accelerated {
            checks["gpu_matches_cpu_within_0_0001_C"] = detail["gpu_max_abs_difference"]! < 0.0001
            checks["gpu_rmse_matches_cpu_within_0_00001_C"] = abs(detail["gpu_reconstruction_rmse"]! - error) < 0.00001
            checks["gpu_support_identical"] = accelerated.support == result.support
            checks["gpu_alignment_identical"] = accelerated.alignments == result.alignments
            checks["gpu_baseline_identical"] = accelerated.baseline == result.baseline
            checks["gpu_executed_when_eligible"] = result.solveSeconds == 0 || accelerated.backend == "Metal"
            checks["gpu_exact_fallback"] = zip(accelerated.support.indices,accelerated.support).allSatisfy { i, weight in
                weight != 0 || accelerated.values[i] == accelerated.baseline[i]
            }
        }
        if name.hasSuffix("_edge") || name.hasSuffix("_lines") {
            checks["rmse_gain_at_least_10_percent"] = error < baselineError*0.9
            checks["alignment_error_below_0_15_sensor_pixels"] = alignmentError < 0.15
            checks["sufficient_phase_diversity"] = result.phaseCount >= 3
        } else if ["repeated","flat","scene_cut","large_motion","one_axis"].contains(name) {
            checks["exact_single_frame_fallback"] = result.values == result.baseline
        } else if name.hasSuffix("_object") {
            let region = (200,140,330,240)
            checks["whole_frame_not_worse_than_baseline"] = error <= baselineError*1.05
            checks["alignment_error_below_0_15_sensor_pixels"] = alignmentError < 0.15
            checks["moving_region_not_worse_than_baseline"] = rmse(result.values,fixture.truth,width:512,height:384,region:region) <= rmse(result.baseline,fixture.truth,width:512,height:384,region:region)*1.05
        } else if name == "low_contrast" { checks["no_noise_amplification"] = error <= baselineError*1.1 }
        if name.hasSuffix("_edge") {
            let truth = detail["truth_edge_width_sensor_pixels"]!
            checks["edge_width_closer_to_truth"] = abs(detail["burst_edge_width_sensor_pixels"]!-truth) < abs(detail["bilinear_edge_width_sensor_pixels"]!-truth)
        }
        if name.hasSuffix("_lines") {
            let truth = detail["truth_line_amplitude"]!
            checks["resolved_frequency_closer_to_truth"] = abs(detail["burst_line_amplitude"]!-truth) < abs(detail["bilinear_line_amplitude"]!-truth)*0.5
        }
        func quantized(_ values:[Float]) -> [Float] {
            values.map { 20+max(0,min(255,(($0-20)/20*255).rounded()))/255*20 }
        }
        let caseReport = CaseReport(name:name,baselineRMSE:baselineError,reconstructionRMSE:error,baselineGrayscaleEquivalentRMSE:rmse(quantized(result.baseline),fixture.truth,width:512,height:384),reconstructionGrayscaleEquivalentRMSE:rmse(quantized(result.values),fixture.truth,width:512,height:384),metalFXGrayscaleEquivalentRMSE:metal.map{rmse($0,fixture.truth,width:512,height:384)},improvementPercent:100*(1-error/max(baselineError,1e-10)),alignmentMaxError:alignmentError,supportedFraction:Float(result.support.filter{$0>0.5}.count)/Float(result.support.count),phaseCount:result.phaseCount,seconds:result.elapsed,detailMetrics:detail,checks:checks,alignments:result.alignments)
        report.cases.append(caseReport)
        let folder = output.appendingPathComponent(name)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try saveSyntheticBurst(fixture.frames,to:folder)
        for (label,values) in [("truth",fixture.truth),("bilinear",result.baseline),("burst",result.values),("display",display),("support",result.support)] {
            try writeFloatPlane(values,to:folder.appendingPathComponent(label+".f32le"))
            try writePNG(values,width:512,height:384,lower:label == "support" ? 0 : 24,upper:label == "support" ? 1 : 34,to:folder.appendingPathComponent(label+".png"))
        }
        if let accelerated {
            try writeFloatPlane(accelerated.values,to:folder.appendingPathComponent("gpu-celsius.f32le"))
            try writePNG(accelerated.values,width:512,height:384,lower:24,upper:34,to:folder.appendingPathComponent("gpu.png"))
            print(String(format:"  Metal total %.1f ms, solve %.1f ms (CPU solve %.1f ms), max difference %.8f C", accelerated.elapsed*1000,accelerated.solveSeconds*1000,result.solveSeconds*1000,detail["gpu_max_abs_difference"]!))
        }
        if let metal { try writePNG(metal,width:512,height:384,lower:24,upper:34,to:folder.appendingPathComponent("metalfx.png")) }
        try writeFloatPlane(result.values,to:folder.appendingPathComponent("burst-celsius.f32le"))
        try writeJSON(caseReport,to:folder.appendingPathComponent("metrics.json"))
        print(String(format:"%@ RMSE %.4f -> %.4f C, gain %.1f%%, alignment %.3f px, support %.1f%%, %.2fs %@",name,baselineError,error,caseReport.improvementPercent,alignmentError,caseReport.supportedFraction*100,result.elapsed,checks.values.allSatisfy{$0} ? "PASS" : "FAIL"))
    }
    report.passed = report.cases.allSatisfy { $0.checks.values.allSatisfy { $0 } }
    try writeJSON(report,to:output.appendingPathComponent("report.json"))
    return report
}
