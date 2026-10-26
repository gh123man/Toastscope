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
    let previewDenoiseSigma: Float?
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

func replay(manifestURL:URL, output:URL, denoisePreview: Bool = false) throws {
    let manifest = try JSONDecoder().decode(BurstManifest.self,from:readLimited(manifestURL,maximum:65536))
    guard manifest.schemaVersion == 1, manifest.width == 256, manifest.height == 192,
          manifest.format == "packed-yuyv-256x384", (2...12).contains(manifest.frames.count) else { throw BurstError.invalidInput("Unsupported manifest; expected 2–12 original packed frames") }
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
    try replayFrames(frames, output: output, denoisePreview: denoisePreview)
}

func replayFrames(_ frames: [BurstPlane], output: URL, denoisePreview: Bool) throws {
    let result = try BurstReconstructor().reconstruct(frames)
    let lower = frames.last!.values.min()!, upper = max(lower+0.1,frames.last!.values.max()!)
    try writeFloatPlane(result.values,to:output.appendingPathComponent("burst-celsius.f32le"))
    for (name,values) in [("bilinear",result.baseline),("burst",result.values)] {
        try writePNG(values,width:512,height:384,lower:lower,upper:upper,to:output.appendingPathComponent(name+".png"))
    }
    try writePNG(result.support,width:512,height:384,lower:0,upper:1,to:output.appendingPathComponent("support.png"))
    var denoiseSigma: Float?
    if denoisePreview {
        let sigma = ThermalPreviewDenoiser.noiseSigma(frames.last!.values,width:256,height:192)
        let started = ProcessInfo.processInfo.systemUptime
        let temporal = BurstTemporalDenoiser.displayValues(result, frames: frames, noiseSigma: sigma)
        let denoised = ThermalPreviewDenoiser.smooth(temporal,width:512,height:384,noiseSigma:sigma,subsample:2)
        print("Display denoise: \((ProcessInfo.processInfo.systemUptime-started)*1000) ms on test host")
        let display = ThermalDisplayResampler.doubled(denoised,width:512,height:384)!
        try writePNG(display,width:1024,height:768,lower:lower,upper:upper,to:output.appendingPathComponent("display-1024.png"))
        try writeFloatPlane(denoised,to:output.appendingPathComponent("denoised-celsius.f32le"))
        try writePNG(denoised,width:512,height:384,lower:lower,upper:upper,to:output.appendingPathComponent("denoised.png"))
        denoiseSigma = sigma
    }
    let metal = try metalFX(frames,lower:lower,upper:upper)
    if let metal { try writePNG(metal,width:512,height:384,lower:lower,upper:upper,to:output.appendingPathComponent("metalfx.png")) }
    try writeJSON(ReplayReport(previewLower:lower,previewUpper:upper,phaseCount:result.phaseCount,seconds:result.elapsed,alignments:result.alignments,metalFXAvailable:metal != nil,previewDenoiseSigma:denoiseSigma),to:output.appendingPathComponent("report.json"))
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
    guard let outputPath = argument("--output"), args.contains("--synthetic") || argument("--manifest") != nil || argument("--video") != nil else {
        print("Usage: ./run.sh --burst-prototype --synthetic [--case NAME] --output DIRECTORY\n       ./run.sh --burst-prototype --manifest burst/manifest.json [--denoise-preview] --output DIRECTORY\n       ./run.sh --burst-prototype --video recording.thermalvideo --frame INDEX --output DIRECTORY")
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
        let report = try runBenchmark(output:output,selected:argument("--case"))
        print(report.passed ? "Selected synthetic checks passed. GPU iPad performance/quality validation remains outstanding." : "Synthetic quality gate FAILED.")
        exit(report.passed ? 0 : 1)
    } else if let path = argument("--video") {
        let reader = try ThermalVideoReader(url: URL(fileURLWithPath:path))
        guard let index = argument("--frame").flatMap(Int.init), index >= 7, index < reader.times.count else {
            throw BurstError.invalidInput("--video requires --frame INDEX with at least seven preceding frames")
        }
        let frames = try (index-7...index).map { i -> BurstPlane in
            let sample = try reader.sample(at:i)
            return BurstPlane(width:256,height:192,values:sample.frame.celsius.map(Float.init),time:sample.time,sequence:i)
        }
        try replayFrames(frames,output:output,denoisePreview:true)
    } else if let path = argument("--manifest") { try replay(manifestURL:URL(fileURLWithPath:path).standardizedFileURL,output:output,denoisePreview:args.contains("--denoise-preview")) }
} catch { fputs("Burst prototype: \(error)\n",stderr); exit(1) }
