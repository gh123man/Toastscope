import Foundation
import CoreGraphics
import Metal
#if canImport(MetalFX)
import MetalFX

/// Serial-queue owned. Camera video has no depth or controllable subpixel jitter:
/// use a flat depth plane, zero jitter, and conservative image-based motion/rejection.
/// This is a display experiment, never an additional temperature measurement.
final class TemporalPreviewUpscaler {
    static var isSupported: Bool {
        guard #available(iOS 17.4, macOS 14.4, *), let device = MTLCreateSystemDefaultDevice() else { return false }
        return MTLFXTemporalScalerDescriptor.supportsDevice(device)
    }
    private let commandQueue: MTLCommandQueue
    private let scaler: MTLFXTemporalScaler
    private let motionPipeline: MTLComputePipelineState
    private let color: MTLTexture
    private let previous: MTLTexture
    let motion: MTLTexture
    let reactive: MTLTexture
    private let depth: MTLTexture
    private let output: MTLTexture
    private let readback: MTLBuffer
    private var hasHistory = false
    private var lastTime: Date?
    private var lastPalette: String?
    private var lastRange: ClosedRange<Double>?
    private(set) var lastReset = true
    private(set) var status = "MetalFX · starting"

    init?() {
        guard #available(iOS 17.4, macOS 14.4, *), Self.isSupported,
              let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let descriptor = MTLFXTemporalScalerDescriptor()
        descriptor.inputWidth = 256; descriptor.inputHeight = 192
        descriptor.outputWidth = 512; descriptor.outputHeight = 384
        descriptor.colorTextureFormat = .rgba8Unorm; descriptor.outputTextureFormat = .rgba8Unorm
        descriptor.depthTextureFormat = .r32Float; descriptor.motionTextureFormat = .rg16Float
        descriptor.isAutoExposureEnabled = false
        descriptor.isReactiveMaskTextureEnabled = true; descriptor.reactiveMaskTextureFormat = .r8Unorm
        guard let scaler = descriptor.makeTemporalScaler(device: device),
              let library = try? device.makeLibrary(source: Self.shader, options: nil),
              let function = library.makeFunction(name: "estimateMotion"),
              let pipeline = try? device.makeComputePipelineState(function: function) else { return nil }
        func texture(_ format: MTLPixelFormat, _ usage: MTLTextureUsage, width: Int = 256, height: Int = 192, privateStorage: Bool = false) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            d.usage = usage; d.storageMode = privateStorage ? .private : .shared
            return device.makeTexture(descriptor: d)
        }
        guard let color = texture(.rgba8Unorm, scaler.colorTextureUsage.union(.shaderRead)),
              let previous = texture(.rgba8Unorm, .shaderRead),
              let motion = texture(.rg16Float, scaler.motionTextureUsage.union(.shaderWrite)),
              let reactive = texture(.r8Unorm, scaler.reactiveTextureUsage.union(.shaderWrite)),
              let depth = texture(.r32Float, scaler.depthTextureUsage),
              let output = texture(.rgba8Unorm, scaler.outputTextureUsage, width: 512, height: 384, privateStorage: true),
              let readback = device.makeBuffer(length: 512 * 384 * 4, options: .storageModeShared) else { return nil }
        self.commandQueue = queue; self.scaler = scaler; self.motionPipeline = pipeline
        self.color = color; self.previous = previous; self.motion = motion
        self.reactive = reactive; self.depth = depth; self.output = output; self.readback = readback
        let plane = [Float](repeating: 0.5, count: 256 * 192)
        plane.withUnsafeBytes { depth.replace(region: MTLRegionMake2D(0, 0, 256, 192), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 256 * 4) }
        scaler.colorTexture = color; scaler.depthTexture = depth; scaler.motionTexture = motion
        scaler.reactiveMaskTexture = reactive; scaler.outputTexture = output
        scaler.inputContentWidth = 256; scaler.inputContentHeight = 192
        scaler.motionVectorScaleX = 1; scaler.motionVectorScaleY = 1
        scaler.jitterOffsetX = 0; scaler.jitterOffsetY = 0
        scaler.isDepthReversed = false; scaler.preExposure = 1
    }

    func reset() { hasHistory = false; lastTime = nil }

    func upscale(rgba: [UInt8], timestamp: Date, palette: String, range: ClosedRange<Double>) -> CGImage? {
        guard rgba.count == 256 * 192 * 4 else { reset(); return nil }
        // Repeated/frozen frames, reconnects, dropped-frame gaps, palette changes and
        // significant rescaling must not reuse incompatible temporal color history.
        let elapsed = lastTime.map { timestamp.timeIntervalSince($0) } ?? 0
        let span = max(0.001, range.upperBound - range.lowerBound)
        let rangeChanged = lastRange.map {
            max(abs($0.lowerBound - range.lowerBound), abs($0.upperBound - range.upperBound)) > span * 0.02
        } ?? true
        lastReset = !hasHistory || elapsed <= 0 || elapsed > 0.2 || lastPalette != palette || rangeChanged
        rgba.withUnsafeBytes { color.replace(region: MTLRegionMake2D(0, 0, 256, 192), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 1024) }
        if lastReset {
            rgba.withUnsafeBytes { previous.replace(region: MTLRegionMake2D(0, 0, 256, 192), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 1024) }
        }
        guard let commands = commandQueue.makeCommandBuffer(), let compute = commands.makeComputeCommandEncoder() else { reset(); return nil }
        compute.setComputePipelineState(motionPipeline)
        for (index, texture) in [color, previous, motion, reactive].enumerated() { compute.setTexture(texture, index: index) }
        compute.dispatchThreads(MTLSize(width: 256, height: 192, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        compute.endEncoding()
        scaler.reset = lastReset
        scaler.encode(commandBuffer: commands)
        guard let blit = commands.makeBlitCommandEncoder() else { reset(); return nil }
        blit.copy(from: output, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: 512, height: 384, depth: 1), to: readback, destinationOffset: 0, destinationBytesPerRow: 2048, destinationBytesPerImage: 512 * 384 * 4)
        blit.copy(from: color, to: previous)
        blit.endEncoding(); commands.commit(); commands.waitUntilCompleted()
        // Waiting happens only on the bounded display queue. At most one GPU frame
        // and one newest pending camera frame exist; capture/main queues never wait.
        guard commands.status == .completed else { status = "MetalFX unavailable · native preview"; reset(); return nil }
        hasHistory = true; lastTime = timestamp; lastPalette = palette; lastRange = range
        let data = Data(bytes: readback.contents(), count: 512 * 384 * 4)
        guard let provider = CGDataProvider(data: data as CFData) else { reset(); return nil }
        status = "MetalFX · 512 × 384 · experimental"
        return CGImage(width: 512, height: 384, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 2048,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // Backward vectors in input pixels (current → previous, top-left origin).
    // Search only small motion. Reject uncertain, out-of-range and newly exposed
    // pixels instead of trusting a made-up zero vector. No claim of scene depth.
    static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    float errorAt(texture2d<float, access::read> a, texture2d<float, access::sample> b, int2 p, int2 delta) {
        float error = 0;
        for (int y = -2; y <= 2; ++y) for (int x = -2; x <= 2; ++x) {
            int2 q = clamp(p + int2(x, y), int2(0), int2(255, 191));
            int2 r = clamp(p + int2(x, y) + delta, int2(0), int2(255, 191));
            float3 d = a.read(uint2(q)).rgb - b.read(uint2(r)).rgb;
            error += dot(d, d);
        }
        return error / 75.0;
    }
    float subpixelError(texture2d<float, access::read> a, texture2d<float, access::sample> b, int2 p, float2 delta) {
        constexpr sampler linear(coord::pixel, address::clamp_to_edge, filter::linear);
        float error = 0;
        for (int y = -2; y <= 2; ++y) for (int x = -2; x <= 2; ++x) {
            int2 q = clamp(p + int2(x,y), int2(0), int2(255,191));
            float3 d = a.read(uint2(q)).rgb - b.sample(linear, float2(q) + delta + 0.5).rgb;
            error += dot(d,d);
        }
        return error / 75.0;
    }
    kernel void estimateMotion(texture2d<float, access::read> current [[texture(0)]],
                               texture2d<float, access::sample> previous [[texture(1)]],
                               texture2d<half, access::write> motion [[texture(2)]],
                               texture2d<float, access::write> reactive [[texture(3)]],
                               uint2 gid [[thread_position_in_grid]]) {
        int2 p = int2(gid), bestDelta = int2(0), secondDelta = int2(0);
        float stationary = errorAt(current, previous, p, int2(0));
        float best = stationary, second = 1e9;
        // Exact/stable pixels need no search (also avoids arbitrary motion in flat areas).
        if (stationary > 0.00002) {
            for (int y = -4; y <= 4; ++y) for (int x = -4; x <= 4; ++x) {
                if (x == 0 && y == 0) continue;
                int2 delta = int2(x, y), q = p + delta;
                if (any(q < int2(1)) || any(q > int2(254, 190))) continue;
                float e = errorAt(current, previous, p, delta);
                if (e < best) { second = best; secondDelta = bestDelta; best = e; bestDelta = delta; }
                else if (e < second) { second = e; secondDelta = delta; }
            }
        }
        bool ambiguous = stationary > 0.00002 && second - best < 0.00001;
        bool boundary = any(abs(bestDelta) >= int2(4));
        float2 vector = float2(bestDelta);
        // Refine with half- then quarter-pixel samples and verify against history.
        // A wider patch makes weakly textured thermal motion less ambiguous.
        // No artificial camera sampling jitter is introduced.
        if (best > 0.00002 && !boundary && (!ambiguous || all(abs(secondDelta-bestDelta) <= int2(1)))) {
            float refined = best;
            float2 refinedVector = vector;
            for (int level = 0; level < 2; ++level) {
                float step = level == 0 ? 0.5 : 0.25;
                float2 origin = refinedVector;
                for (int y = -1; y <= 1; ++y) for (int x = -1; x <= 1; ++x) {
                    if (x == 0 && y == 0) continue;
                    float2 candidate = origin + float2(x,y)*step;
                    float e = subpixelError(current, previous, p, candidate);
                    if (e < refined) { refined = e; refinedVector = candidate; }
                }
            }
            if (refined < best * 0.8) { vector = refinedVector; best = refined; ambiguous = false; }
        }
        float rejection = (ambiguous || boundary) ? 1.0 : smoothstep(0.0001, 0.0025, best);
        motion.write(half4(half2(vector), 0, 0), gid);
        reactive.write(float4(rejection), gid);
    }
    """
}

#else
// Apple does not ship MetalFX in the iOS Simulator SDK.
final class TemporalPreviewUpscaler {
    static let isSupported = false
    let status = "MetalFX unavailable · native preview"
    init?() { return nil }
    func reset() {}
    func upscale(rgba: [UInt8], timestamp: Date, palette: String, range: ClosedRange<Double>) -> CGImage? { nil }
}
#endif
