import UIKit
import ThermalProbeCore
import ThermalBurst

struct ThermalPicture: @unchecked Sendable {
    var image: UIImage
    let capturedAt: Date
    var palette: ThermalPalette
    let frame: ThermalFrame
    let histogram: ThermalHistogram
    var scale: ThermalScale
    let cold: ThermalPixel
    let hot: ThermalPixel
    var upscalingStatus = "Native · 256 × 192"
    var upscalingRequested = false
    var burstRequested = false
    var burstReconstructed = false
    var burstProcessingSeconds: Double?
    var burstBackend: String?
    var burstFailureReason: String?
    var displayProcessingSeconds = 0.0
    var extremaProcessingSeconds = 0.0
    var burstStageTimings: BurstStageTimings?
    var reconstructedTemperatures: [Float]?
    var processingRevision = 0
}

enum ThermalRenderer {
    /// Scale gestures only remap the already displayed temperature plane. They do
    /// not need another burst reconstruction, denoise pass or histogram scan.
    static func recolor(_ source: ThermalPicture, palette: ThermalPalette, scale: ThermalScale) -> ThermalPicture? {
        let enhanced = source.reconstructedTemperatures?.count == 512 * 384
        let highResolution = enhanced && source.image.cgImage?.width == 1024
        let display = highResolution ? ThermalDisplayResampler.doubled(source.reconstructedTemperatures!, width: 512, height: 384) : source.reconstructedTemperatures
        let bytes = enhanced ? ThermalColorizer.rgba(display!, palette: palette, scale: scale)
            : ThermalColorizer.rgba(source.frame.celsius, palette: palette, scale: scale)
        let width = enhanced ? (highResolution ? 1024 : 512) : 256, height = enhanced ? (highResolution ? 768 : 384) : 192
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: enhanced || source.upscalingRequested, intent: .defaultIntent) else { return nil }
        var result = source
        result.image = UIImage(cgImage: image); result.palette = palette; result.scale = scale
        // Optional MetalFX is restored by the full render at the end of the gesture.
        if !enhanced && source.upscalingRequested { result.upscalingStatus = "Adjusting scale · native preview" }
        return result
    }
    /// Prepare once per acquired frame, before palette mapping. Retain this display
    /// plane for freeze, recoloring and capture so those paths never filter twice.
    static func denoisedPreview(_ frame: ThermalFrame, reconstruction: [Float]?, history: [BurstPlane] = [], result: BurstResult? = nil) -> [Float] {
        let native = frame.celsius.map(Float.init)
        let sigma = ThermalPreviewDenoiser.noiseSigma(native, width: 256, height: 192)
        var values = reconstruction ?? BurstPlane(width: 256, height: 192, values: native,
            time: 0, sequence: 0).doubled()
        if let result {
            values = BurstTemporalDenoiser.displayValues(result, frames: history, noiseSigma: sigma)
        }
        return ThermalPreviewDenoiser.smooth(values, width: 512, height: 384, noiseSigma: sigma, subsample: 2)
    }

    static func render(_ frame: ThermalFrame, palette: ThermalPalette, scale: ThermalScale?, capturedAt: Date? = nil, extrema: (cold: ThermalPixel, hot: ThermalPixel)? = nil, upscaler: TemporalPreviewUpscaler? = nil, upscalingRequested: Bool = false, burstRequested: Bool = false, reconstructedTemperatures: [Float]? = nil, burstStatus: String? = nil, highResolution: Bool = false) -> ThermalPicture? {
        let scale = scale ?? ThermalAutoScale.target(minimum: frame.minimum, maximum: frame.maximum)
        func image(_ data: Data, width: Int, height: Int, interpolate: Bool) -> CGImage? {
            guard let provider = CGDataProvider(data: data as CFData) else { return nil }
            return CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
                provider:provider,decode:nil,shouldInterpolate:interpolate,intent:.defaultIntent)
        }
        let reconstructedImage = reconstructedTemperatures.flatMap { temperatures -> CGImage? in
            guard temperatures.count == 512*384 else { return nil }
            let display = highResolution ? (ThermalDisplayResampler.doubled(temperatures, width: 512, height: 384) ?? temperatures) : temperatures
            let width = display.count == 1024*768 ? 1024 : 512
            return image(ThermalColorizer.rgba(display,palette:palette,scale:scale),width:width,height:width*3/4,interpolate:true)
        }
        // Successful reconstruction already supplies the displayed pixels. Do not also
        // colorize, allocate and construct a native image that will immediately be discarded.
        var nativeImage: CGImage?, enhanced: CGImage?
        if reconstructedImage == nil {
            let bytes = ThermalColorizer.rgba(frame.celsius,palette:palette,scale:scale)
            nativeImage = image(bytes,width:256,height:192,interpolate:false)
            if let upscaler {
                enhanced = upscaler.upscale(rgba:Array(bytes),timestamp:capturedAt ?? frame.receivedAt,
                    palette:palette.rawValue,range:scale.lower...scale.upper)
            }
        }
        guard let displayed = reconstructedImage ?? enhanced ?? nativeImage else { return nil }
        var cold = 0, hot = 0
        if extrema == nil {
            for (i,value) in frame.celsius.enumerated() {
                if value < frame.celsius[cold] { cold = i }
                if value > frame.celsius[hot] { hot = i }
            }
        }
        var picture = ThermalPicture(image: UIImage(cgImage: displayed), capturedAt: capturedAt ?? frame.receivedAt, palette: palette, frame: frame, histogram: ThermalHistogram(frame: frame), scale: scale,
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
    private let colorQueue = DispatchQueue(label: "thermal.scale-preview", qos: .userInteractive)
    private var pendingColor: (() -> Void)?
    private var coloring = false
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
    /// One running recolor and at most one replacement, independent of expensive
    /// camera reconstruction. Intermediate completed previews may be displayed.
    func recolor(_ source: ThermalPicture, palette: ThermalPalette, scale: ThermalScale,
                 completion: @escaping (ThermalPicture?) -> Void) {
        lock.lock()
        pendingColor = { completion(ThermalRenderer.recolor(source, palette: palette, scale: scale)) }
        let start = !coloring; coloring = true
        lock.unlock()
        if start { colorQueue.async { self.drainColors() } }
    }
    private func drainColors() {
        lock.lock()
        guard let work = pendingColor else { coloring = false; lock.unlock(); return }
        pendingColor = nil; lock.unlock()
        autoreleasepool { work() }
        colorQueue.async { self.drainColors() }
    }
    func configure(palette: ThermalPalette, scale: ThermalScale?, minimumSpan: Double, smoothing: Double, temporalUpscaling: Bool, burstSuperResolution: Bool = false) {
        lock.lock()
        // Custom palettes retain their identity when edited; reset color history
        // when their contents change as well as when switching palettes.
        if self.palette != palette { resetTemporalHistory = true }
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
            let temperatures = burstSuperResolution
                ? (reconstructedTemperatures ?? ThermalRenderer.denoisedPreview(frame, reconstruction: nil)) : nil
            completion(ThermalRenderer.render(frame, palette: palette, scale: scale, capturedAt: capturedAt,
                extrema: extrema, upscaler: scaler, upscalingRequested: temporalUpscaling,
                burstRequested: burstSuperResolution, reconstructedTemperatures: temperatures, burstStatus: burstStatus))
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
            var stages: BurstStageTimings?
            var failureReason: String?
            var hasDetail = false
            var burstResult: BurstResult?
            if burstEnabled {
                status = "Multi-frame SR · collecting \(burst.count)/8 frames"
                if burst.count == 8 && !paused {
                    do {
                        let reconstructed = try burstReconstructor.reconstruct(burst)
                        temperatures = reconstructed.values
                        burstResult = reconstructed
                        processingSeconds = reconstructed.elapsed; backend = reconstructed.backend; stages = reconstructed.timings; failureReason = reconstructed.fallbackReason
                        let supported = reconstructed.support.contains { $0 > 0.5 }
                        hasDetail = supported
                        let backend = reconstructed.backend == "Metal" ? "GPU" : reconstructed.backend
                        status = String(format:"Multi-frame SR · %@ · %@ · %.0f ms", supported ? "512 × 384" : "single-frame fallback", backend, reconstructed.elapsed*1000)
                    } catch { status = "Multi-frame SR · native fallback" }
                }
            }
            let extremaStart = ProcessInfo.processInfo.systemUptime
            let extrema = tracker.update(frame.celsius)
            let renderStart = ProcessInfo.processInfo.systemUptime
            if burstEnabled { temperatures = ThermalRenderer.denoisedPreview(frame, reconstruction: temperatures, history: burst, result: burstResult) }
            var rendered = ThermalRenderer.render(frame, palette: palette, scale: scale, extrema: extrema,
                upscaler: scaler(enabled: enabled), upscalingRequested: enabled,
                burstRequested: burstEnabled, reconstructedTemperatures: temperatures, burstStatus: status)
            rendered?.burstProcessingSeconds = processingSeconds; rendered?.burstBackend = backend
            rendered?.extremaProcessingSeconds = renderStart-extremaStart
            rendered?.displayProcessingSeconds = ProcessInfo.processInfo.systemUptime-renderStart
            rendered?.burstStageTimings = stages
            rendered?.burstFailureReason = failureReason
            rendered?.burstReconstructed = hasDetail
            return rendered
        }
        result?.processingRevision = revision
        lock.lock(); let current = revision == configurationRevision; lock.unlock()
        if current, let result { output?(result) }
        queue.async { self.drain() }
    }
}
