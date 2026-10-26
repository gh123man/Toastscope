import SwiftUI

import AVFoundation
import UIKit
import ThermalProbeCore
import ThermalBurst

enum VideoScaleMode: Sendable { case recorded, automatic, locked }

struct VideoRenderOptions: Sendable, Equatable {
    var superSampling: Bool
    var overlays: Bool
    var recordedPalette = true
    var scaleMode: VideoScaleMode = .recorded
    var palette: ThermalPalette
    var scale: ThermalScale
    var point: ThermalPixel?
    func hasSameAppearance(as other: Self) -> Bool {
        recordedPalette == other.recordedPalette && (recordedPalette || palette == other.palette) &&
            scaleMode == other.scaleMode && (scaleMode != .locked || scale == other.scale)
    }
    func hasSamePixels(as other: Self) -> Bool {
        superSampling == other.superSampling && hasSameAppearance(as: other)
    }

}
struct RenderedVideoFrame: @unchecked Sendable {
    let picture: ThermalPicture
    let presentation: CapturePresentation
    let time: Double
}

/// Playback, settled seeks, and export share this reconstruction path. Seeking
/// rebuilds the preceding eight-frame history instead of treating a frame as an
/// isolated still. Gaps reset history just as they do in the live pipeline.
actor ThermalVideoRenderWorker {
    let reader: ThermalVideoReader
    private var history = BurstHistory()
    private var lastIndex = -2
    private var cached: (index: Int, sampling: Bool, interactive: Bool, frame: RenderedVideoFrame)?
    private let reconstructor = AcceleratedBurstReconstructor()
    private let highResolution: Bool
    init(url: URL, highResolution: Bool = false) throws { reader = try ThermalVideoReader(url: url); self.highResolution = highResolution }
    func timing() -> [Double] { reader.times }
    func duration() -> Double { reader.duration }
    func render(index: Int, options: VideoRenderOptions, interactive: Bool = false) throws -> RenderedVideoFrame {
        try Task.checkCancellation()
        let cachedFrame = cached.flatMap { $0.index == index && $0.sampling == options.superSampling && $0.interactive == interactive ? $0.frame : nil }
        let sample = try reader.sample(at: index)
        var state = sample.presentation
        state.usesSuperSampling = options.superSampling; state.showOverlays = options.overlays
        if let point = options.point { state.spotIndex = point.index }
        if !options.recordedPalette { state.setPalette(options.palette) }
        let scale: ThermalScale
        switch options.scaleMode {
        case .recorded: scale = state.scale
        case .automatic: scale = ThermalAutoScale.target(minimum: sample.frame.minimum, maximum: sample.frame.maximum)
        case .locked: scale = options.scale
        }
        state.lower = scale.lower; state.upper = scale.upper
        state.isScaleLocked = options.scaleMode == .locked
        if let cachedFrame {
            let palette = state.resolvedPalette ?? .iron
            let picture = cachedFrame.picture.palette == palette && cachedFrame.picture.scale == state.scale
                ? cachedFrame.picture : ThermalRenderer.recolor(cachedFrame.picture, palette: palette, scale: state.scale)
            guard let picture else { throw ThermalVideoError.invalid }
            return RenderedVideoFrame(picture: picture, presentation: state, time: sample.time)
        }
        var enhanced: [Float]?, status: String?
        if options.superSampling && interactive {
            // Keep pointer-driven seeks independent of the eight-frame reconstruction queue.
            // Full reconstruction replaces this immediate 2× preview after release.
            enhanced = BurstPlane(width: 256, height: 192, values: sample.frame.celsius.map(Float.init), time: sample.time, sequence: index).doubled()
            status = "Super sampling · refining after scrub"
        } else if options.superSampling {
            let start: Int
            if lastIndex == index - 1 { start = index }
            else { history.reset(); start = max(0, index - 7) }
            for position in start...index {
                try Task.checkCancellation()
                let source = position == index ? sample : try reader.sample(at: position)
                history.append(BurstPlane(width: 256, height: 192, values: source.frame.celsius.map(Float.init), time: source.time, sequence: position))
            }
            var reconstruction: [Float]?
            var burstResult: BurstResult?
            if history.frames.count == 8 {
                let result = try reconstructor.reconstruct(history.frames)
                burstResult = result
                reconstruction = result.values; status = "Super sampling · \(result.backend)"
            } else { status = "Super sampling · collecting \(history.frames.count)/8 frames" }
            try Task.checkCancellation()
            enhanced = ThermalRenderer.denoisedPreview(sample.frame, reconstruction: reconstruction, history: history.frames, result: burstResult)
            lastIndex = index
        } else { history.reset(); lastIndex = -2 }
        guard let picture = ThermalRenderer.render(sample.frame, palette: state.resolvedPalette ?? .iron,
            scale: state.scale, capturedAt: sample.frame.receivedAt, burstRequested: options.superSampling,
            reconstructedTemperatures: enhanced, burstStatus: status, highResolution: highResolution && !interactive) else { throw ThermalVideoError.invalid }
        let result = RenderedVideoFrame(picture: picture, presentation: state, time: sample.time)
        cached = (index, options.superSampling, interactive, result)
        return result
    }
}

/// The MP4 uses recorded presentation timestamps, not processing speed. Slow
/// reconstruction can lengthen export time but never drops or retimes frames.
enum ThermalVideoExporter {
    static func export(url: URL, options: VideoRenderOptions, progress: @escaping @Sendable (Double) async -> Void) async throws -> URL {
        let worker = try ThermalVideoRenderWorker(url: url, highResolution: true)
        let times = await worker.timing(), duration = await worker.duration()
        let first = try await worker.render(index: 0, options: options)
        let landscape = first.presentation.orientation.aspectRatio > 1
        let width = landscape ? 1024 : 768, height = landscape ? 768 : 1024
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ThermalExports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = folder.appendingPathComponent("Toastscope-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000]])
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = 60000
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true])
        guard writer.canAdd(input) else { throw ThermalVideoError.invalid }
        writer.add(input)
        do {
            guard writer.startWriting() else { throw writer.error ?? ThermalVideoError.invalid }
            writer.startSession(atSourceTime: .zero)
            for index in times.indices {
                try Task.checkCancellation()
                let frame = index == 0 ? first : try await worker.render(index: index, options: options)
                let buffer = try await rasterize(frame, width: width, height: height, pool: adaptor.pixelBufferPool)
                let waitStart = ProcessInfo.processInfo.systemUptime
                while !input.isReadyForMoreMediaData {
                    try Task.checkCancellation()
                    guard writer.status == .writing, ProcessInfo.processInfo.systemUptime - waitStart < 30 else { throw writer.error ?? ThermalVideoError.invalid }
                    try await Task.sleep(for: .milliseconds(5))
                }
                guard adaptor.append(buffer, withPresentationTime: CMTime(seconds: times[index], preferredTimescale: 60000)) else { throw writer.error ?? ThermalVideoError.invalid }
                await progress(Double(index + 1) / Double(times.count))
            }
            writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 60000))
            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? ThermalVideoError.invalid }
            return output
        } catch { writer.cancelWriting(); try? FileManager.default.removeItem(at: output); throw error }
    }

    @MainActor private static func rasterize(_ frame: RenderedVideoFrame, width: Int, height: Int, pool: CVPixelBufferPool?) throws -> CVPixelBuffer {
        try autoreleasepool {
            let state = frame.presentation, picture = frame.picture
            let contentWidth = min(Double(width), Double(height) * state.orientation.aspectRatio)
            let contentHeight = contentWidth / state.orientation.aspectRatio
            let canvas = ThermalCanvas(image: picture.image, picture: picture, orientation: state.orientation,
                point: state.point, showExtrema: state.showExtrema, fahrenheit: state.fahrenheit,
                size: CGSize(width: contentWidth, height: contentHeight), region: state.region, mirrored: state.mirrored,
                showOverlays: state.showOverlays, areaStatistics: state.region?.statistics(in: picture.frame))
                .frame(width: Double(width), height: Double(height)).background(Color.black)
            let renderer = ImageRenderer(content: canvas); renderer.scale = 1
            guard let image = renderer.cgImage, let pool else { throw ThermalVideoError.invalid }
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { throw ThermalVideoError.invalid }
            CVPixelBufferLockBaseAddress(buffer, []); defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { throw ThermalVideoError.invalid }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return buffer
        }
    }
}
