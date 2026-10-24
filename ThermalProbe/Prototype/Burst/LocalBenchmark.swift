import Foundation

struct LocalCaseReport: Codable {
    let name: String
    let baselineRMSE, translationRMSE, snapshotRMSE: Double
    let seconds: Double
    let supportedFraction, localFraction: Float
    let selected: [Int]
    let checks: [String: Bool]
}

func motionFixture(_ local: Bool, edge: Bool = false, noisy: Bool = false) -> (frames:[BurstPlane],truth:[Float]) {
    let w = 256, h = 192
    let shifts = syntheticBurst("fine_lines").shifts
    var frames: [BurstPlane] = []
    var random: UInt64 = 972315
    let kind = edge ? "slanted_edge" : "fine_lines"
    for i in 0..<24 {
        let phase = shifts[i%8], angle = i == 23 ? 0.0 : sin(Double(i)*1.9)*0.018
        var values: [Float] = []; values.reserveCapacity(w*h)
        for y in 0..<h { for x in 0..<w {
            var sum = 0.0
            for sy in 0..<6 { for sx in 0..<6 {
                let px = Double(x)+(Double(sx)+0.5)/6, py = Double(y)+(Double(sy)+0.5)/6
                let dx = px-128, dy = py-96
                let extra = local && i != 23 ? 0.7*sin(Double(i)*0.7)*(0.5+0.5*tanh((px-128)/12)) : 0
                let rx = 128+cos(angle)*dx-sin(angle)*dy+Double(phase.x)+extra
                let ry = 96+sin(angle)*dx+cos(angle)*dy+Double(phase.y)-extra*0.6
                sum += syntheticScene(rx,ry,kind:kind,frame:7)
            } }
            random = random &* 6364136223846793005 &+ 1
            let noise = noisy ? (Double((random >> 32) & 65535)/65535-0.5)*0.04 : 0
            let raw = ((sum/36+noise+273.15)*64).rounded()
            values.append(Float(raw/64-273.15))
        } }
        frames.append(BurstPlane(width:w,height:h,values:values,time:Double(i)*0.04,sequence:i))
    }
    return (frames,syntheticBurst(kind).truth)
}

func runLocalBenchmark(output: URL, selected: String?) throws -> Bool {
    let names = ["slanted_edge","translated_edge","noisy_edge","fine_lines","moving_object","repeated","flat","scene_cut","low_contrast","large_motion","one_axis","rotation","local_motion","rotation_noisy","rotated_edge","mixed_texture_noise"]
    if let selected, !names.contains(selected) { throw BurstError.invalidInput("Unknown local quality case") }
    var reports: [LocalCaseReport] = []
    for name in names where selected == nil || selected == name {
        print("Local quality: \(name)"); fflush(stdout)
        let fixture: (frames:[BurstPlane],truth:[Float])
        if ["rotation","local_motion","rotation_noisy","rotated_edge"].contains(name) { fixture = motionFixture(name == "local_motion",edge:name == "rotated_edge",noisy:name == "rotation_noisy" || name == "rotated_edge") }
        else { let f = syntheticBurst(name); fixture = (f.frames,f.truth) }
        let translation = try BurstReconstructor().reconstruct(Array(fixture.frames.suffix(8)))
        let snapshot = try LocalBurstReconstructor().reconstruct(fixture.frames)
        let result = snapshot.image
        let base = rmse(result.baseline,fixture.truth,width:512,height:384)
        let old = rmse(translation.values,fixture.truth,width:512,height:384)
        let error = rmse(result.values,fixture.truth,width:512,height:384)
        var checks = ["finite":result.values.allSatisfy{$0.isFinite},
                      "unsupported_exact_fallback":result.support.indices.allSatisfy{result.support[$0] != 0 || result.values[$0] == result.baseline[$0]}]
        if ["repeated","flat","scene_cut","large_motion","one_axis"].contains(name) { checks["exact_fallback"] = result.values == result.baseline }
        else if ["rotation","local_motion","rotation_noisy","rotated_edge"].contains(name) {
            checks["improves_on_translation"] = error < old*0.95
            checks["improves_on_bilinear"] = error < base*0.9
        } else if name == "moving_object" {
            checks["no_motion_regression"] = error <= base*1.05
            checks["no_ghosting_in_motion_region"] = rmse(result.values,fixture.truth,width:512,height:384,region:(200,140,330,240)) <= rmse(result.baseline,fixture.truth,width:512,height:384,region:(200,140,330,240))*1.05
        } else if name == "mixed_texture_noise" {
            checks["whole_frame_nonregression"] = error <= base*1.05
            checks["flat_patch_no_noise_amplification"] = rmse(result.values,fixture.truth,width:512,height:384,region:(32,32,200,340)) <= rmse(result.baseline,fixture.truth,width:512,height:384,region:(32,32,200,340))*1.1
        } else if name == "low_contrast" { checks["no_noise_amplification"] = error <= base*1.1 }
        else { checks["preserves_detail_gain"] = error <= old*1.1 && error < base*0.9 }
        let folder = output.appendingPathComponent(name)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try saveSyntheticBurst(fixture.frames,to:folder)
        for (label,values) in [("truth",fixture.truth),("bilinear",result.baseline),("translation",translation.values),("local",result.values),("support",result.support)] {
            try writeFloatPlane(values,to:folder.appendingPathComponent(label+".f32le"))
            try writePNG(values,width:512,height:384,lower:label == "support" ? 0 : 24,upper:label == "support" ? 1 : 34,to:folder.appendingPathComponent(label+".png"))
        }
        let report = LocalCaseReport(name:name,baselineRMSE:base,translationRMSE:old,snapshotRMSE:error,seconds:result.elapsed,supportedFraction:Float(result.support.filter{$0 > 0.5}.count)/Float(result.support.count),localFraction:snapshot.locallyAlignedFraction,selected:snapshot.selectedSequences,checks:checks)
        reports.append(report); try writeJSON(report,to:folder.appendingPathComponent("metrics.json"))
        print(String(format:"  baseline %.5f translation %.5f local %.5f, %.2fs %@",base,old,error,result.elapsed,checks.values.allSatisfy{$0} ? "PASS" : "FAIL")); fflush(stdout)
    }
    try writeJSON(reports,to:output.appendingPathComponent("local-report.json"))
    return reports.allSatisfy{$0.checks.values.allSatisfy{$0}}
}
