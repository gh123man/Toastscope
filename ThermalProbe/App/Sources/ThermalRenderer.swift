import UIKit
import ThermalProbeCore
import ThermalBurst

struct ThermalPicture: @unchecked Sendable {
    let image: UIImage
    let capturedAt: Date
    let palette: ThermalPalette
    let frame: ThermalFrame
    let scale: ThermalScale
    let cold: ThermalPixel
    let hot: ThermalPixel
    var upscalingStatus = "Native · 256 × 192"
    var upscalingRequested = false
    var burstRequested = false
    var burstProcessingSeconds: Double?
    var burstBackend: String?
    var reconstructedTemperatures: [Float]?
    var processingRevision = 0
}

enum ThermalRenderer {
    static func render(_ frame: ThermalFrame, palette: ThermalPalette, scale: ThermalScale?, capturedAt: Date? = nil, extrema: (cold: ThermalPixel, hot: ThermalPixel)? = nil, upscaler: TemporalPreviewUpscaler? = nil, upscalingRequested: Bool = false, burstRequested: Bool = false, reconstructedTemperatures: [Float]? = nil, burstStatus: String? = nil) -> ThermalPicture? {
        let scale = scale ?? ThermalAutoScale.target(minimum: frame.minimum, maximum: frame.maximum)
        let lut = palette.lookup
        var bytes = [UInt8](repeating: 255, count: 256 * 192 * 4)
        var cold = 0, hot = 0
        for (i, value) in frame.celsius.enumerated() {
            let color = lut[scale.index(for: value)]
            bytes[i*4] = UInt8((color >> 16) & 255)
            bytes[i*4+1] = UInt8((color >> 8) & 255)
            bytes[i*4+2] = UInt8(color & 255)
            if value < frame.celsius[cold] { cold = i }
            if value > frame.celsius[hot] { hot = i }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(width: 256, height: 192, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 1024,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        let reconstructedImage = reconstructedTemperatures.flatMap { temperatures -> CGImage? in
            guard temperatures.count == 512*384 else { return nil }
            var pixels = [UInt8](repeating:255,count:temperatures.count*4)
            for (i,value) in temperatures.enumerated() {
                let color = lut[scale.index(for:Double(value))]
                pixels[i*4] = UInt8((color >> 16) & 255)
                pixels[i*4+1] = UInt8((color >> 8) & 255)
                pixels[i*4+2] = UInt8(color & 255)
            }
            guard let provider = CGDataProvider(data:Data(pixels) as CFData) else { return nil }
            return CGImage(width:512,height:384,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:2048,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
                provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
        }
        let enhanced = upscaler?.upscale(rgba: bytes, timestamp: capturedAt ?? frame.receivedAt, palette: palette.rawValue, range: scale.lower...scale.upper)
        var picture = ThermalPicture(image: UIImage(cgImage: reconstructedImage ?? enhanced ?? cg), capturedAt: capturedAt ?? frame.receivedAt, palette: palette, frame: frame, scale: scale,
            cold: extrema?.cold ?? ThermalPixel(normalizedX: Double(cold % 256)/256, normalizedY: Double(cold / 256)/192),
            hot: extrema?.hot ?? ThermalPixel(normalizedX: Double(hot % 256)/256, normalizedY: Double(hot / 256)/192))
        picture.upscalingRequested = upscalingRequested
        if upscalingRequested { picture.upscalingStatus = enhanced == nil ? "MetalFX unavailable · native preview" : upscaler!.status }
        picture.burstRequested = burstRequested
        picture.reconstructedTemperatures = reconstructedImage == nil ? nil : reconstructedTemperatures
        if burstRequested { picture.upscalingStatus = burstStatus ?? "Multi-frame SR · resume to gather frames" }
        return picture
    }
}

/// A serial, bounded renderer: keeps only the newest waiting frame when busy.
final class DisplayPipeline: @unchecked Sendable {
    private let queue = DispatchQueue(label: "thermal.display", qos: .userInitiated)
    private let lock = NSLock()
    private var pending: ThermalFrame?
    private var running = false
    private var palette: ThermalPalette = .iron
    private var tracker = ThermalExtremaTracker()
    private var scale: ThermalScale?
    private var minimumSpan = 3.0
    private var smoothing = 1.2
    private var autoScale = ThermalAutoScale()
    private var temporalUpscaling = false
    private var burstSuperResolution = false
    private var burstPaused = false
    private var burstHistory = BurstHistory()
    private var fallbackSequence = 0
    private var configurationRevision = 0
    private var resetTemporalHistory = false
    private var upscaler: TemporalPreviewUpscaler?
    private var attemptedUpscaler = false
    // Created lazily on the processing queue, never the UI/capture queues.
    private let burstReconstructor = AcceleratedBurstReconstructor()
    var output: ((ThermalPicture) -> Void)?
    func configure(palette: ThermalPalette, scale: ThermalScale?, minimumSpan: Double, smoothing: Double, temporalUpscaling: Bool, burstSuperResolution: Bool = false) {
        lock.lock()
        self.palette = palette; self.scale = scale
        self.minimumSpan = minimumSpan; self.smoothing = smoothing
        if self.temporalUpscaling != temporalUpscaling { resetTemporalHistory = true }
        if self.burstSuperResolution != burstSuperResolution { burstHistory.reset() }
        self.burstSuperResolution = burstSuperResolution
        self.temporalUpscaling = temporalUpscaling; configurationRevision += 1
        lock.unlock()
    }
    func isCurrent(_ picture: ThermalPicture) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return picture.processingRevision == configurationRevision
    }
    func setBurstPaused(_ paused: Bool) {
        lock.lock(); burstPaused = paused; configurationRevision += 1; lock.unlock()
    }
    func resetTracking() {
        lock.lock(); pending = nil; burstHistory.reset(); configurationRevision += 1; lock.unlock()
        queue.async {
            self.tracker = ThermalExtremaTracker(); self.autoScale = ThermalAutoScale(); self.upscaler?.reset()
        }
    }
    func submit(_ frame: ThermalFrame) {
        lock.lock()
        if burstSuperResolution {
            // Preserve acquisition history before coalescing display requests.
            fallbackSequence = fallbackSequence == Int.max ? 0 : fallbackSequence + 1
            let sequence = frame.transportMetadata["sequence"].flatMap(Int.init) ?? fallbackSequence
            burstHistory.append(BurstPlane(width:256,height:192,values:frame.celsius.map(Float.init),
                time:frame.receivedAt.timeIntervalSince1970,sequence:sequence))
        }
        pending = frame
        let launch = !running; running = true; lock.unlock()
        if launch { queue.async { self.drain() } }
    }
    /// Frozen edits have no frame sequence. Use fresh history and keep all GPU work
    /// on the same serial queue as the live preview.
    func renderStill(_ frame: ThermalFrame, palette: ThermalPalette, scale: ThermalScale, capturedAt: Date,
                     extrema: (cold: ThermalPixel, hot: ThermalPixel)?, temporalUpscaling: Bool,
                     burstSuperResolution: Bool = false, reconstructedTemperatures: [Float]? = nil, burstStatus: String? = nil,
                     completion: @escaping (ThermalPicture?) -> Void) {
        queue.async {
            let scaler = self.scaler(enabled: temporalUpscaling)
            scaler?.reset()
            completion(ThermalRenderer.render(frame, palette: palette, scale: scale, capturedAt: capturedAt,
                extrema: extrema, upscaler: scaler, upscalingRequested: temporalUpscaling,
                burstRequested: burstSuperResolution, reconstructedTemperatures: burstSuperResolution ? reconstructedTemperatures : nil, burstStatus: burstStatus))
            scaler?.reset()
        }
    }
    private func scaler(enabled: Bool) -> TemporalPreviewUpscaler? {
        if !enabled { upscaler = nil; attemptedUpscaler = false; return nil }
        if !attemptedUpscaler { upscaler = TemporalPreviewUpscaler(); attemptedUpscaler = true }
        return upscaler
    }
    private func drain() {
        lock.lock()
        guard let frame = pending else { running = false; lock.unlock(); return }
        pending = nil
        let palette = palette, locked = scale, minimumSpan = minimumSpan, smoothing = smoothing
        let enabled = temporalUpscaling, revision = configurationRevision, resetHistory = resetTemporalHistory
        let burstEnabled = burstSuperResolution, paused = burstPaused
        let burst = burstHistory.frames
        resetTemporalHistory = false
        lock.unlock()
        if resetHistory { upscaler?.reset() }
        let scale = autoScale.update(minimum: frame.minimum, maximum: frame.maximum,
            timestamp: ProcessInfo.processInfo.systemUptime, minimumSpan: minimumSpan, smoothing: smoothing, locked: locked)
        var result = autoreleasepool { () -> ThermalPicture? in
            var temperatures: [Float]?, status: String?
            var processingSeconds: Double?, backend: String?
            if burstEnabled {
                status = "Multi-frame SR · collecting \(burst.count)/8 frames"
                if burst.count == 8 && !paused {
                    do {
                        let reconstructed = try burstReconstructor.reconstruct(burst)
                        temperatures = reconstructed.values
                        processingSeconds = reconstructed.elapsed; backend = reconstructed.backend
                        let supported = reconstructed.support.contains { $0 > 0.5 }
                        let backend = reconstructed.backend == "Metal" ? "GPU" : reconstructed.backend
                        status = String(format:"Multi-frame SR · %@ · %@ · %.0f ms", supported ? "512 × 384" : "single-frame fallback", backend, reconstructed.elapsed*1000)
                    } catch { status = "Multi-frame SR · native fallback" }
                }
            }
            var rendered = ThermalRenderer.render(frame, palette: palette, scale: scale, extrema: tracker.update(frame.celsius),
                upscaler: scaler(enabled: enabled), upscalingRequested: enabled,
                burstRequested: burstEnabled, reconstructedTemperatures: temperatures, burstStatus: status)
            rendered?.burstProcessingSeconds = processingSeconds; rendered?.burstBackend = backend
            return rendered
        }
        result?.processingRevision = revision
        lock.lock(); let current = revision == configurationRevision; lock.unlock()
        if current, let result { output?(result) }
        queue.async { self.drain() }
    }
}
