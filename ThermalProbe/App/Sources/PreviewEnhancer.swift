import Foundation
import CoreGraphics
import Metal

struct PreviewEnhancements: Equatable, Sendable {
    var noiseReduction: Double = 0
    var sharpness: Double = 0
    var isEnabled: Bool { noiseReduction > 0 || sharpness > 0 }
}

/// Display-only GPU filters, applied after temporal reconstruction. Filtered pixels
/// never feed motion estimation/history or replace the original temperature plane.
final class PreviewEnhancer {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let denoise: MTLComputePipelineState
    private let sharpen: MTLComputePipelineState
    private var input: MTLTexture?
    private var intermediate: MTLTexture?
    private var output: MTLTexture?
    private var readback: MTLBuffer?

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shader, options: nil),
              let noiseFunction = library.makeFunction(name: "reduceNoise"),
              let sharpFunction = library.makeFunction(name: "sharpenEdges"),
              let denoise = try? device.makeComputePipelineState(function: noiseFunction),
              let sharpen = try? device.makeComputePipelineState(function: sharpFunction) else { return nil }
        self.device = device; self.queue = queue; self.denoise = denoise; self.sharpen = sharpen
    }

    func process(_ image: CGImage, settings: PreviewEnhancements) -> CGImage? {
        guard settings.isEnabled else { return image }
        let width = image.width, height = image.height
        guard (width == 256 && height == 192) || (width == 512 && height == 384),
              image.bitsPerPixel == 32, image.bytesPerRow == width * 4,
              let data = image.dataProvider?.data, CFDataGetLength(data) == width * height * 4 else { return nil }
        if input?.width != width {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
            descriptor.storageMode = .shared; descriptor.usage = [.shaderRead, .shaderWrite]
            input = device.makeTexture(descriptor: descriptor)
            intermediate = device.makeTexture(descriptor: descriptor)
            output = device.makeTexture(descriptor: descriptor)
            readback = device.makeBuffer(length: width * height * 4, options: .storageModeShared)
        }
        guard let input, let intermediate, let output, let readback,
              let commands = queue.makeCommandBuffer() else { return nil }
        input.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                      withBytes: CFDataGetBytePtr(data)!, bytesPerRow: width * 4)
        func encode(_ pipeline: MTLComputePipelineState, from source: MTLTexture, to target: MTLTexture, strength: Double) -> Bool {
            guard let encoder = commands.makeComputeCommandEncoder() else { return false }
            var amount = Float(min(1, max(0, strength.isFinite ? strength : 0)))
            encoder.setComputePipelineState(pipeline)
            encoder.setTexture(source, index: 0); encoder.setTexture(target, index: 1)
            encoder.setBytes(&amount, length: MemoryLayout<Float>.size, index: 0)
            encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            encoder.endEncoding()
            return true
        }
        guard encode(denoise, from: input, to: intermediate, strength: settings.noiseReduction),
              encode(sharpen, from: intermediate, to: output, strength: settings.sharpness),
              let blit = commands.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: output, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: width, height: height, depth: 1), to: readback, destinationOffset: 0, destinationBytesPerRow: width * 4, destinationBytesPerImage: width * height * 4)
        blit.endEncoding(); commands.commit(); commands.waitUntilCompleted()
        guard commands.status == .completed,
              let provider = CGDataProvider(data: Data(bytes: readback.contents(), count: width * height * 4) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: width > 256, intent: .defaultIntent)
    }

    static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    kernel void reduceNoise(texture2d<float, access::read> source [[texture(0)]],
                            texture2d<float, access::write> target [[texture(1)]],
                            constant float &amount [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
        float3 center = source.read(gid).rgb;
        if (amount == 0) { target.write(float4(center, 1), gid); return; }
        int2 size = int2(source.get_width(), source.get_height());
        int radius = source.get_width() == 512 ? 2 : 1;
        float3 sum = float3(0); float total = 0;
        // Bilateral weights: smooth similar colors, preserve strong boundaries.
        float sigma = mix(0.025, 0.10, amount);
        for (int y = -radius; y <= radius; ++y) for (int x = -radius; x <= radius; ++x) {
            float3 sample = source.read(uint2(clamp(int2(gid) + int2(x,y), int2(0), size-1))).rgb;
            float3 difference = sample - center;
            float distance = float(x*x+y*y) / float(radius*radius);
            float weight = exp(-0.5 * distance - dot(difference,difference)/(2*sigma*sigma));
            sum += sample * weight; total += weight;
        }
        target.write(float4(mix(center, sum/total, amount), 1), gid);
    }
    float luminance(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
    kernel void sharpenEdges(texture2d<float, access::read> source [[texture(0)]],
                             texture2d<float, access::write> target [[texture(1)]],
                             constant float &amount [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
        float3 center = source.read(gid).rgb;
        if (amount == 0) { target.write(float4(center, 1), gid); return; }
        int2 p = int2(gid), size = int2(source.get_width(), source.get_height());
        float3 low = center, high = center, blur = float3(0);
        float samples[9]; int index = 0;
        for (int y = -1; y <= 1; ++y) for (int x = -1; x <= 1; ++x) {
            float3 c = source.read(uint2(clamp(p + int2(x,y), int2(0), size-1))).rgb;
            low = min(low, c); high = max(high, c);
            blur += c * float((x == 0 ? 2 : 1) * (y == 0 ? 2 : 1)) / 16.0;
            samples[index++] = luminance(c);
        }
        // Sobel edge strength gates the unsharp mask, suppressing flat-area noise.
        float gx = samples[2]+2*samples[5]+samples[8]-samples[0]-2*samples[3]-samples[6];
        float gy = samples[6]+2*samples[7]+samples[8]-samples[0]-2*samples[1]-samples[2];
        float edge = smoothstep(0.025, 0.15, length(float2(gx,gy)));
        float3 detail = center - blur;
        detail = sign(detail) * max(abs(detail) - 0.003, 0.0);
        // Do not overshoot local colors: limits bright/dark ringing at strong edges.
        float3 result = clamp(center + detail * (amount * 2.0 * edge), low, high);
        target.write(float4(clamp(result, 0.0, 1.0), 1), gid);
    }
    """
}
