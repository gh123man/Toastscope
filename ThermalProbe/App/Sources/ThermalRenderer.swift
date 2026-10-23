import UIKit
import ThermalProbeCore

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
    var enhancements = PreviewEnhancements()
    var enhancementStatus = "Filters off"
}

enum ThermalRenderer {
    static func render(_ frame: ThermalFrame, palette: ThermalPalette, scale: ThermalScale?, capturedAt: Date? = nil, extrema: (cold: ThermalPixel, hot: ThermalPixel)? = nil, upscaler: TemporalPreviewUpscaler? = nil, upscalingRequested: Bool = false, enhancer: PreviewEnhancer? = nil, enhancements: PreviewEnhancements = .init()) -> ThermalPicture? {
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
        let enhanced = upscaler?.upscale(rgba: bytes, timestamp: capturedAt ?? frame.receivedAt, palette: palette.rawValue, range: scale.lower...scale.upper)
        let baseImage = enhanced ?? cg
        let filtered = enhancements.isEnabled ? enhancer?.process(baseImage, settings: enhancements) : nil
        var picture = ThermalPicture(image: UIImage(cgImage: filtered ?? baseImage), capturedAt: capturedAt ?? frame.receivedAt, palette: palette, frame: frame, scale: scale,
            cold: extrema?.cold ?? ThermalPixel(normalizedX: Double(cold % 256)/256, normalizedY: Double(cold / 256)/192),
            hot: extrema?.hot ?? ThermalPixel(normalizedX: Double(hot % 256)/256, normalizedY: Double(hot / 256)/192))
        picture.upscalingRequested = upscalingRequested
        if upscalingRequested { picture.upscalingStatus = enhanced == nil ? "MetalFX unavailable · native preview" : upscaler!.status }
        picture.enhancements = enhancements
        if enhancements.isEnabled { picture.enhancementStatus = filtered == nil ? "Filters unavailable · unfiltered preview" : "Display filters active" }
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
    private var enhancements = PreviewEnhancements()
    private var enhancer: PreviewEnhancer?
    private var attemptedEnhancer = false
    private var configurationRevision = 0
    private var resetTemporalHistory = false
    private var upscaler: TemporalPreviewUpscaler?
    private var attemptedUpscaler = false
    var output: ((ThermalPicture) -> Void)?
    func configure(palette: ThermalPalette, scale: ThermalScale?, minimumSpan: Double, smoothing: Double, temporalUpscaling: Bool, enhancements: PreviewEnhancements) {
        lock.lock()
        self.palette = palette; self.scale = scale
        self.minimumSpan = minimumSpan; self.smoothing = smoothing
        if self.temporalUpscaling != temporalUpscaling { resetTemporalHistory = true }
        self.enhancements = enhancements
        self.temporalUpscaling = temporalUpscaling; configurationRevision += 1
        lock.unlock()
    }
    func resetTracking() { queue.async {
        self.tracker = ThermalExtremaTracker(); self.autoScale = ThermalAutoScale(); self.upscaler?.reset()
    } }
    func submit(_ frame: ThermalFrame) {
        lock.lock(); pending = frame
        let launch = !running; running = true; lock.unlock()
        if launch { queue.async { self.drain() } }
    }
    /// Frozen edits have no frame sequence. Use fresh history and keep all GPU work
    /// on the same serial queue as the live preview.
    func renderStill(_ frame: ThermalFrame, palette: ThermalPalette, scale: ThermalScale, capturedAt: Date,
                     extrema: (cold: ThermalPixel, hot: ThermalPixel)?, temporalUpscaling: Bool, enhancements: PreviewEnhancements,
                     completion: @escaping (ThermalPicture?) -> Void) {
        queue.async {
            let scaler = self.scaler(enabled: temporalUpscaling)
            scaler?.reset()
            completion(ThermalRenderer.render(frame, palette: palette, scale: scale, capturedAt: capturedAt,
                extrema: extrema, upscaler: scaler, upscalingRequested: temporalUpscaling,
                enhancer: self.filters(enabled: enhancements.isEnabled), enhancements: enhancements))
            scaler?.reset()
        }
    }
    private func scaler(enabled: Bool) -> TemporalPreviewUpscaler? {
        if !enabled { upscaler = nil; attemptedUpscaler = false; return nil }
        if !attemptedUpscaler { upscaler = TemporalPreviewUpscaler(); attemptedUpscaler = true }
        return upscaler
    }
    private func filters(enabled: Bool) -> PreviewEnhancer? {
        if !enabled { enhancer = nil; attemptedEnhancer = false; return nil }
        if !attemptedEnhancer { enhancer = PreviewEnhancer(); attemptedEnhancer = true }
        return enhancer
    }
    private func drain() {
        lock.lock()
        guard let frame = pending else { running = false; lock.unlock(); return }
        pending = nil
        let palette = palette, locked = scale, minimumSpan = minimumSpan, smoothing = smoothing
        let enhancements = enhancements
        let enabled = temporalUpscaling, revision = configurationRevision, resetHistory = resetTemporalHistory
        resetTemporalHistory = false
        lock.unlock()
        if resetHistory { upscaler?.reset() }
        let scale = autoScale.update(minimum: frame.minimum, maximum: frame.maximum,
            timestamp: ProcessInfo.processInfo.systemUptime, minimumSpan: minimumSpan, smoothing: smoothing, locked: locked)
        let result = autoreleasepool {
            ThermalRenderer.render(frame, palette: palette, scale: scale, extrema: tracker.update(frame.celsius),
                upscaler: scaler(enabled: enabled), upscalingRequested: enabled,
                enhancer: filters(enabled: enhancements.isEnabled), enhancements: enhancements)
        }
        lock.lock(); let current = revision == configurationRevision; lock.unlock()
        if current, let result { output?(result) }
        queue.async { self.drain() }
    }
}
