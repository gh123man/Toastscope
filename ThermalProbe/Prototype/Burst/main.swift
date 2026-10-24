import Foundation

struct BurstManifest: Codable {
    struct Frame: Codable { let file:String; let sequence:Int; let time:Double }
    let schemaVersion: Int
    let width: Int
    let height: Int
    let format: String
    let frames: [Frame]
}
struct ReplayReport: Encodable {
    let source = "input burst; provenance not verified, no high-resolution ground truth"
    let width = 512
    let height = 384
    let outputFormat = "row-major little-endian Float32 Celsius; display reconstruction only"
    let previewLower: Float
    let previewUpper: Float
    let phaseCount:Int
    let seconds:Double
    let alignments:[BurstAlignment]
    let metalFXAvailable:Bool
    let livePreviewGate = "Requires real-scene visual review and detail/motion validation; replay completion is not a pass"
}

func readLimited(_ url:URL, maximum:Int) throws -> Data {
    let handle = try FileHandle(forReadingFrom:url)
    defer { try? handle.close() }
    var data = Data()
    while data.count <= maximum {
        guard let chunk = try handle.read(upToCount:maximum+1-data.count), !chunk.isEmpty else { break }
        data.append(chunk)
    }
    guard data.count <= maximum else { throw BurstError.invalidInput("Input file exceeds size limit") }
    return data
}

func replay(manifestURL:URL, output:URL, localQuality:Bool = false, endFrame:Int? = nil, higherResolution:Bool = false) throws {
    guard localQuality || endFrame == nil else { throw BurstError.invalidInput("Window selection requires --local-quality") }
    let manifest = try JSONDecoder().decode(BurstManifest.self,from:readLimited(manifestURL,maximum:65536))
    guard manifest.schemaVersion == 1, manifest.width == 256, manifest.height == 192,
          manifest.format == "packed-yuyv-256x384", (2...(localQuality ? 250 : 12)).contains(manifest.frames.count) else { throw BurstError.invalidInput("Unsupported manifest; expected 2–\(localQuality ? 250 : 12) original packed frames") }
    let root = manifestURL.deletingLastPathComponent()
    let frames = try manifest.frames.map { entry -> BurstPlane in
        guard !entry.file.isEmpty, URL(fileURLWithPath:entry.file).lastPathComponent == entry.file, entry.file != ".", entry.file != ".." else { throw BurstError.invalidInput("Frame must be a filename within the burst directory") }
        let url = root.appendingPathComponent(entry.file)
        guard url.resolvingSymlinksInPath().deletingLastPathComponent() == root.resolvingSymlinksInPath() else { throw BurstError.invalidInput("Frame symlink leaves burst directory") }
        let data = try readLimited(url,maximum:196608)
        guard data.count == 196608 else { throw BurstError.invalidInput("Expected a complete 196608-byte frame") }
        let thermal = try ThermalFrame(yuyv:data)
        return BurstPlane(width:256,height:192,values:thermal.celsius.map{Float($0)},time:entry.time,sequence:entry.sequence)
    }
    if localQuality {
        guard frames.allSatisfy({$0.sequence >= 0 && $0.time.isFinite}) else { throw BurstError.invalidInput("Invalid recording sequence or timestamp") }
        for i in 1..<frames.count {
            guard frames[i-1].sequence < Int.max, frames[i].sequence == frames[i-1].sequence+1, frames[i].time > frames[i-1].time, frames[i].time-frames[i-1].time <= 0.1 else { throw BurstError.invalidInput("Discontinuous recording") }
        }
        let end = endFrame ?? frames.count
        guard (2...frames.count).contains(end) else { throw BurstError.invalidInput("Invalid window end") }
        let window = Array(frames[max(0,end-24)..<end])
        if higherResolution {
            let result = try HigherResolutionExperiment().reconstruct(window)
            let lower = window.last!.values.min()!, upper = max(lower+0.1,window.last!.values.max()!)
            let report = try writeHigherResolution(result,name:"recording-end-\(end)",lower:lower,upper:upper,output:output)
            print(String(format:"4x replay: %.2fs, support %.1f%%. No ground-truth quality claim.",report.seconds,report.supportedFraction*100))
            return
        }
        let preview = try BurstReconstructor().reconstruct(Array(window.suffix(8)))
        let snapshot = try LocalBurstReconstructor().reconstruct(window)
        let displayed = snapshot.image.support.contains{$0 > 0} ? try snapshot.preservingPreview(preview.values) : preview.values
        let lower = window.last!.values.min()!, upper = max(lower+0.1,window.last!.values.max()!)
        for (name,values) in [("bilinear",snapshot.image.baseline),("translation",preview.values),("local",snapshot.image.values),("snapshot",displayed),("support",snapshot.image.support)] {
            try writeFloatPlane(values,to:output.appendingPathComponent(name+".f32le"))
            try writePNG(values,width:512,height:384,lower:name == "support" ? 0 : lower,upper:name == "support" ? 1 : upper,to:output.appendingPathComponent(name+".png"))
        }
        struct LocalReplay: Encodable {
            let source = "Recorded camera input; no independent high-resolution ground truth"
            let endFrame:Int, candidates:Int, selected:[Int]
            let seconds:Double, localFraction:Float, supportedFraction:Float, previewSupportedFraction:Float
            let lower:Float, upper:Float
        }
        let report = LocalReplay(endFrame:end,candidates:snapshot.candidateCount,selected:snapshot.selectedSequences,seconds:snapshot.image.elapsed,localFraction:snapshot.locallyAlignedFraction,supportedFraction:Float(snapshot.image.support.filter{$0 > 0.5}.count)/Float(snapshot.image.support.count),previewSupportedFraction:Float(preview.support.filter{$0 > 0.5}.count)/Float(preview.support.count),lower:lower,upper:upper)
        try writeJSON(report,to:output.appendingPathComponent("report.json"))
        print(String(format:"Snapshot replay: %d/%d frames, %.2fs, support %.1f%% (preview %.1f%%). No ground-truth quality claim.",snapshot.selectedSequences.count,snapshot.candidateCount,snapshot.image.elapsed,report.supportedFraction*100,report.previewSupportedFraction*100))
        return
    }
    let result = try BurstReconstructor().reconstruct(frames)
    let lower = frames.last!.values.min()!, upper = max(lower+0.1,frames.last!.values.max()!)
    try writeFloatPlane(result.values,to:output.appendingPathComponent("burst-celsius.f32le"))
    for (name,values) in [("bilinear",result.baseline),("burst",result.values)] {
        try writePNG(values,width:512,height:384,lower:lower,upper:upper,to:output.appendingPathComponent(name+".png"))
    }
    try writePNG(result.support,width:512,height:384,lower:0,upper:1,to:output.appendingPathComponent("support.png"))
    let metal = try metalFX(frames,lower:lower,upper:upper)
    if let metal { try writePNG(metal,width:512,height:384,lower:lower,upper:upper,to:output.appendingPathComponent("metalfx.png")) }
    try writeJSON(ReplayReport(previewLower:lower,previewUpper:upper,phaseCount:result.phaseCount,seconds:result.elapsed,alignments:result.alignments,metalFXAvailable:metal != nil),to:output.appendingPathComponent("report.json"))
    print("Replay complete: \(result.phaseCount) sampling phases, \(String(format:"%.2f",result.elapsed)) seconds. Real-camera quality gate requires review.")
}

func checkInvalidInputs() throws {
    let values = [Float](repeating:25,count:32*32)
    let a = BurstPlane(width:32,height:32,values:values,time:0,sequence:0)
    var nonfinite = values; nonfinite[50] = .nan
    let invalid = [
        [a],
        [a,BurstPlane(width:32,height:32,values:nonfinite,time:0.04,sequence:1)],
        [a,BurstPlane(width:32,height:32,values:values,time:.infinity,sequence:1)],
        [a,BurstPlane(width:32,height:32,values:values,time:0.04,sequence:0)],
        Array(repeating:a,count:13),
        [a,BurstPlane(width:32,height:32,values:values,time:0,sequence:1)],
        [a,BurstPlane(width:32,height:32,values:values,time:0.04,sequence:2)],
        [a,BurstPlane(width:32,height:32,values:values,time:1,sequence:1)],
        [a,BurstPlane(width:32,height:32,values:[.nan],time:0.04,sequence:1)]
    ]
    for frames in invalid {
        do { _ = try BurstReconstructor().reconstruct(frames); throw BurstError.invalidInput("Invalid input was accepted") }
        catch BurstError.invalidInput(let message) where message != "Invalid input was accepted" { }
    }
    print("PASS: malformed, nonfinite, duplicate, missing and stale input rejection")
}

let args = Array(CommandLine.arguments.dropFirst())
func argument(_ name:String) -> String? { guard let i = args.firstIndex(of:name), i+1 < args.count else { return nil }; return args[i+1] }
do {
    guard let outputPath = argument("--output"), args.contains("--synthetic") || argument("--manifest") != nil else {
        print("Usage: ./run.sh --burst-prototype --synthetic [--local-quality | --higher-resolution] [--case NAME] --output DIRECTORY\n       ./run.sh --burst-prototype --manifest burst/manifest.json [--local-quality | --higher-resolution] [--end-frame N] --output DIRECTORY")
        exit(2)
    }
    if args.contains("--require-gpu"), !MetalBurstReconstructor.isAvailable {
        throw BurstError.invalidInput("This validation requires an available Metal GPU")
    }
    let output = URL(fileURLWithPath:outputPath).standardizedFileURL
    guard !FileManager.default.fileExists(atPath:output.path) else { throw BurstError.invalidInput("Output directory already exists; choose a new directory to preserve prior results") }
    try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
    try checkInvalidInputs()
    if args.contains("--synthetic") {
        if args.contains("--higher-resolution") { exit(try runHigherResolutionBenchmark(output:output,selected:argument("--case")) ? 0 : 1) }
        if args.contains("--local-quality") { exit(try runLocalBenchmark(output:output,selected:argument("--case")) ? 0 : 1) }
        let report = try runBenchmark(output:output,selected:argument("--case"))
        print(report.passed ? "Selected synthetic checks passed. GPU iPad performance/quality validation remains outstanding." : "Synthetic quality gate FAILED.")
        exit(report.passed ? 0 : 1)
    } else if let path = argument("--manifest") {
        if let end = argument("--end-frame"), Int(end) == nil { throw BurstError.invalidInput("Invalid window end") }
        try replay(manifestURL:URL(fileURLWithPath:path).standardizedFileURL,output:output,localQuality:args.contains("--local-quality") || args.contains("--higher-resolution"),endFrame:argument("--end-frame").flatMap(Int.init),higherResolution:args.contains("--higher-resolution"))
    }
} catch { fputs("Burst prototype: \(error)\n",stderr); exit(1) }
