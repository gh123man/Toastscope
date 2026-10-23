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
}

enum ThermalRenderer {
    static func render(_ frame: ThermalFrame, palette: ThermalPalette, scale: ThermalScale?, capturedAt: Date? = nil, extrema: (cold: ThermalPixel, hot: ThermalPixel)? = nil) -> ThermalPicture? {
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
        return ThermalPicture(image: UIImage(cgImage: cg), capturedAt: capturedAt ?? frame.receivedAt, palette: palette, frame: frame, scale: scale,
            cold: extrema?.cold ?? ThermalPixel(normalizedX: Double(cold % 256)/256, normalizedY: Double(cold / 256)/192),
            hot: extrema?.hot ?? ThermalPixel(normalizedX: Double(hot % 256)/256, normalizedY: Double(hot / 256)/192))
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
    var output: ((ThermalPicture) -> Void)?
    func configure(palette: ThermalPalette, scale: ThermalScale?, minimumSpan: Double, smoothing: Double) {
        lock.lock()
        self.palette = palette; self.scale = scale
        self.minimumSpan = minimumSpan; self.smoothing = smoothing
        lock.unlock()
    }
    func resetTracking() { queue.async {
        self.tracker = ThermalExtremaTracker(); self.autoScale = ThermalAutoScale()
    } }
    func submit(_ frame: ThermalFrame) {
        lock.lock(); pending = frame
        let launch = !running; running = true; lock.unlock()
        if launch { queue.async { self.drain() } }
    }
    private func drain() {
        while true {
            lock.lock()
            guard let frame = pending else { running = false; lock.unlock(); return }
            pending = nil
            let palette = palette, locked = scale, minimumSpan = minimumSpan, smoothing = smoothing
            lock.unlock()
            let scale = autoScale.update(minimum: frame.minimum, maximum: frame.maximum,
                timestamp: ProcessInfo.processInfo.systemUptime, minimumSpan: minimumSpan, smoothing: smoothing, locked: locked)
            if let result = ThermalRenderer.render(frame, palette: palette, scale: scale, extrema: tracker.update(frame.celsius)) { output?(result) }
        }
    }
}
