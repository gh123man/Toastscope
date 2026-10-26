import Foundation
import Metal

/// Retain one instance per serial processing queue. Initialization compiles the kernels once;
/// the bounded shared buffers are reused for subsequent bursts. Calls are also serialized here
/// so a caller cannot overwrite a buffer while a command buffer is using it.
public final class MetalBurstReconstructor {
    public static var isAvailable: Bool {
        guard let device = MTLCreateSystemDefaultDevice() else { return false }
        return device.maxThreadgroupMemoryLength >= 8192*MemoryLayout<Float>.stride
    }
    private let solver: MetalBurstSolver
    private let lock = NSLock()
    public init() throws { solver = try MetalBurstSolver() }

    public func reconstruct(_ frames: [BurstPlane], iterations: Int = 60) throws -> BurstResult {
        lock.lock(); defer { lock.unlock() }
        return try BurstReconstructor(iterations: iterations).reconstruct(frames, accelerator: solver)
    }
}

enum MetalBurstError: Error {
    case unavailable, allocation, execution(String)
}

final class MetalBurstSolver {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let predict: MTLComputePipelineState
    private let update: MTLComputePipelineState
    private let alignmentCost: MTLComputePipelineState
    private let alignmentChoose: MTLComputePipelineState
    private var buffers: [String: MTLBuffer] = [:]
    let usesSIMDSort: Bool
    private var preparedHistory: [(source: BurstPlane, blurred: BurstPlane)] = []

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.maxThreadgroupMemoryLength >= 8192*MemoryLayout<Float>.stride, let queue = device.makeCommandQueue() else {
            throw MetalBurstError.unavailable
        }
        self.device = device; self.queue = queue
        let options = MTLCompileOptions()
        // Match the reference's Float arithmetic, including accumulation order. In particular,
        // avoid relaxed math/reassociation across the data consistency and regularization terms.
        if #available(iOS 18, macOS 15, *) { options.mathMode = .safe }
        else { options.fastMathEnabled = false }
        let library = try device.makeLibrary(source: Self.source, options: options)
        guard let predict = library.makeFunction(name: "burstResidual"),
              let update = library.makeFunction(name: "burstUpdate"),
              let choose = library.makeFunction(name: "alignmentChoose") else { throw MetalBurstError.unavailable }
        self.predict = try device.makeComputePipelineState(function: predict)
        self.update = try device.makeComputePipelineState(function: update)
        func registrationPipeline(optimized: Bool) throws -> MTLComputePipelineState {
            let constants = MTLFunctionConstantValues()
            var enabled = optimized
            constants.setConstantValue(&enabled,type:.bool,index:0)
            let function = try library.makeFunction(name:"alignmentCost",constantValues:constants)
            return try device.makeComputePipelineState(function:function)
        }
        var cost = try registrationPipeline(optimized:true)
        // Some simulator/device compilers implement SIMD exchange using additional
        // threadgroup scratch. Retain the original exact sort when that would exceed
        // the budget for a full 256×192 registration job.
        if cost.staticThreadgroupMemoryLength + 8192*MemoryLayout<Float>.stride > device.maxThreadgroupMemoryLength || cost.maxTotalThreadsPerThreadgroup < 256 {
            cost = try registrationPipeline(optimized:false)
            usesSIMDSort = false
        } else { usesSIMDSort = true }
        alignmentCost = cost
        alignmentChoose = try device.makeComputePipelineState(function: choose)
        guard alignmentCost.staticThreadgroupMemoryLength <= device.maxThreadgroupMemoryLength,
              alignmentCost.maxTotalThreadsPerThreadgroup >= 256,
              alignmentChoose.maxTotalThreadsPerThreadgroup >= 32,
              self.predict.maxTotalThreadsPerThreadgroup >= 128,
              self.update.maxTotalThreadsPerThreadgroup >= 128 else {
            throw MetalBurstError.execution("Unsupported GPU limits: memory \(alignmentCost.staticThreadgroupMemoryLength)/\(device.maxThreadgroupMemoryLength), threads \(alignmentCost.maxTotalThreadsPerThreadgroup)/\(alignmentChoose.maxTotalThreadsPerThreadgroup)/\(self.predict.maxTotalThreadsPerThreadgroup)/\(self.update.maxTotalThreadsPerThreadgroup)")
        }
    }

    private func buffer(_ name: String, bytes: Int) throws -> MTLBuffer {
        if let existing = buffers[name], existing.length >= bytes { return existing }
        guard let buffer = device.makeBuffer(length: bytes, options: .storageModeShared) else { throw MetalBurstError.allocation }
        buffer.label = "Burst SR \(name)"
        buffers[name] = buffer
        return buffer
    }
    private func upload<T>(_ values: [T], name: String) throws -> MTLBuffer {
        let bytes = values.count * MemoryLayout<T>.stride
        let target = try buffer(name, bytes: bytes)
        values.withUnsafeBytes { source in target.contents().copyMemory(from: source.baseAddress!, byteCount: bytes) }
        return target
    }

    // The live ring usually shares seven planes with the previous burst. Compare
    // content as well as metadata, so resets/replays with reused sequence IDs cannot
    // reuse an incompatible prefilter. Cache size never exceeds the validated burst.
    func prepare(_ frames: [BurstPlane]) -> [BurstPlane] {
        preparedHistory = frames.map { frame in
            if let previous = preparedHistory.first(where: {
                $0.source.sequence == frame.sequence && $0.source.time == frame.time &&
                $0.source.width == frame.width && $0.source.height == frame.height && $0.source.values == frame.values
            }) { return previous }
            return (source:frame,blurred:frame.blurred().blurred())
        }
        return preparedHistory.map(\.blurred)
    }

    // A rectangular minimum filter is separable. Preserve the reference's exact
    // interior/border behavior while using ten comparisons per pixel instead of 25.
    static func erode(_ original: [Float], width w: Int, height h: Int) -> [Float] {
        var horizontal = original, output = original
        for y in 1..<h-1 { for x in 3..<w-3 {
            var minimum = original[y*w+x]
            for kx in -2...2 { minimum = min(minimum,original[y*w+x+kx]) }
            horizontal[y*w+x] = minimum
        } }
        for y in 3..<h-3 { for x in 3..<w-3 {
            var minimum = horizontal[y*w+x]
            for ky in -2...2 { minimum = min(minimum,horizontal[(y+ky)*w+x]) }
            output[y*w+x] = minimum
        } }
        return output
    }

    func align(_ planes: [BurstPlane]) throws -> [BurstAlignment] {
        let width = planes[0].width, height = planes[0].height, count = planes.count-1
        let samples = ((width-16+2)/3)*((height-16+2)/3)
        var padded = 1
        while padded < samples { padded *= 2 }
        let scratchBytes = padded * MemoryLayout<Float>.stride
        guard scratchBytes + alignmentCost.staticThreadgroupMemoryLength <= device.maxThreadgroupMemoryLength else {
            throw MetalBurstError.execution("Registration scratch requires \(scratchBytes + alignmentCost.staticThreadgroupMemoryLength) bytes; device allows \(device.maxThreadgroupMemoryLength)")
        }
        let reference = planes.last!.values
        var cap = max(0.1, reference.max()! - reference.min()!)
        cap = cap*cap*0.01
        let input = try upload(planes.flatMap(\.values), name: "registration planes")
        let shifts = try buffer("registration shifts", bytes: count * MemoryLayout<SIMD4<Float>>.stride)
        let coarse = try buffer("registration coarse", bytes: count * 81 * MemoryLayout<Float>.stride)
        let fine = try buffer("registration fine", bytes: count * 9 * MemoryLayout<Float>.stride)
        guard let command = queue.makeCommandBuffer() else { throw MetalBurstError.allocation }
        command.label = "Burst SR registration"
        for (stage, stepValue) in ([Float(2),1,0.5,0.25,0.125,0.0625,0.03125,0.015625]).enumerated() {
            let candidates = stage == 0 ? 81 : 9
            let costs = stage == 0 ? coarse : fine
            var dims = SIMD4<UInt32>(UInt32(width),UInt32(height),UInt32(count),UInt32(stage))
            var step = stepValue
            guard let cost = command.makeComputeCommandEncoder() else { throw MetalBurstError.allocation }
            cost.setComputePipelineState(alignmentCost)
            cost.setThreadgroupMemoryLength(scratchBytes,index:0)
            for (index, buffer) in [input,shifts,costs].enumerated() { cost.setBuffer(buffer, offset:0, index:index) }
            cost.setBytes(&dims,length:MemoryLayout.size(ofValue:dims),index:3)
            cost.setBytes(&cap,length:MemoryLayout.size(ofValue:cap),index:4)
            cost.setBytes(&step,length:MemoryLayout.size(ofValue:step),index:5)
            cost.dispatchThreadgroups(MTLSize(width:candidates,height:count,depth:1),
                threadsPerThreadgroup:MTLSize(width:256,height:1,depth:1))
            cost.endEncoding()
            guard let choose = command.makeComputeCommandEncoder() else { throw MetalBurstError.allocation }
            choose.setComputePipelineState(alignmentChoose)
            choose.setBuffer(costs,offset:0,index:0)
            choose.setBuffer(shifts,offset:0,index:1)
            choose.setBytes(&dims,length:MemoryLayout.size(ofValue:dims),index:2)
            choose.setBytes(&step,length:MemoryLayout.size(ofValue:step),index:3)
            choose.dispatchThreads(MTLSize(width:count,height:1,depth:1),
                threadsPerThreadgroup:MTLSize(width:32,height:1,depth:1))
            choose.endEncoding()
        }
        command.commit(); command.waitUntilCompleted()
        guard command.status == .completed else {
            throw MetalBurstError.execution(command.error?.localizedDescription ?? "GPU registration did not complete")
        }
        let results = shifts.contents().assumingMemoryBound(to:SIMD4<Float>.self)
        let candidates = coarse.contents().assumingMemoryBound(to:Float.self)
        return (0..<count).map { f in
            let m = results[f]
            var alternative = Float.infinity
            for y in -4...4 { for x in -4...4 where hypot(Float(x)*2-m.x,Float(y)*2-m.y) > 1.5 {
                alternative = min(alternative,candidates[f*81+(y+4)*9+x+4])
            } }
            let reason: String
            if abs(m.x) >= 7.9 || abs(m.y) >= 7.9 { reason = "motion outside search range" }
            else if alternative < max(0.000001,m.w*1.15) { reason = "ambiguous or textureless alignment" }
            else { reason = "aligned" }
            return BurstAlignment(dx:m.x,dy:m.y,reason:reason)
        }
    }

    func solve(frames: [BurstPlane], alignments: [BurstAlignment], masks: [[Float]],
               baseline: [Float], normalization: [Float], iterations: Int) throws -> [Float] {
        let width = frames[0].width, height = frames[0].height, count = frames.count
        let pixels = width * height, highPixels = pixels * 4
        // Dense observation slots allow each high-resolution pixel to gather its own gradient.
        // This needs no floating-point atomics, scatter races, or large adjacency table.
        var observations = [SIMD2<Float>](repeating: .zero, count: pixels * count)
        for f in frames.indices { for i in 0..<pixels {
            observations[f*pixels+i] = SIMD2(frames[f].values[i], masks[f][i])
        } }
        let offsets = alignments.map { motion -> SIMD4<Float> in
            let x = 2*motion.dx, y = 2*motion.dy
            return SIMD4(floor(x), floor(y), x-floor(x), y-floor(y))
        }
        let input = try upload(observations, name: "observations")
        let motion = try upload(offsets, name: "motion")
        let prior = try upload(baseline, name: "baseline")
        let normal = try upload(normalization, name: "normalization")
        var current = try upload(baseline, name: "iterate A")
        var next = try buffer("iterate B", bytes: highPixels * MemoryLayout<Float>.stride)
        let residual = try buffer("residual", bytes: pixels * count * MemoryLayout<Float>.stride)
        var dimensions = SIMD4<UInt32>(UInt32(width), UInt32(height), UInt32(count), 0)
        guard let command = queue.makeCommandBuffer() else { throw MetalBurstError.allocation }
        command.label = "Burst SR data consistency"
        // Separate serial encoders give Metal explicit producer/consumer dependencies for
        // every iteration. The final wait occurs only on the background processing queue.
        for _ in 0..<iterations {
            guard let encoder = command.makeComputeCommandEncoder() else { throw MetalBurstError.allocation }
            encoder.setComputePipelineState(predict)
            for (index, buffer) in [current,input,motion,residual].enumerated() { encoder.setBuffer(buffer, offset: 0, index: index) }
            encoder.setBytes(&dimensions, length: MemoryLayout.size(ofValue: dimensions), index: 4)
            encoder.dispatchThreads(MTLSize(width:pixels*count,height:1,depth:1),
                threadsPerThreadgroup:MTLSize(width:128,height:1,depth:1))
            encoder.endEncoding()
            guard let encoder = command.makeComputeCommandEncoder() else { throw MetalBurstError.allocation }
            encoder.setComputePipelineState(update)
            for (index, buffer) in [current,next,residual,motion,prior,normal].enumerated() { encoder.setBuffer(buffer, offset: 0, index: index) }
            encoder.setBytes(&dimensions, length: MemoryLayout.size(ofValue: dimensions), index: 6)
            encoder.dispatchThreads(MTLSize(width:highPixels,height:1,depth:1),
                threadsPerThreadgroup:MTLSize(width:128,height:1,depth:1))
            encoder.endEncoding()
            swap(&current, &next)
        }
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else {
            throw MetalBurstError.execution(command.error?.localizedDescription ?? "GPU command did not complete")
        }
        let output = Array(UnsafeBufferPointer(start:current.contents().assumingMemoryBound(to:Float.self), count:highPixels))
        guard output.allSatisfy({ $0.isFinite }) else { throw MetalBurstError.execution("Nonfinite GPU output") }
        return output
    }

    // Embedded source keeps the SwiftPM, standalone benchmark, and static Xcode library
    // on exactly the same kernels without relying on a main-bundle metallib resource.
    private static let source = #"""
    #include <metal_stdlib>
    using namespace metal;

    constant bool optimizedSort [[function_constant(0)]];

    inline float samplePlane(device const float *plane, float2 position, uint2 size) {
        float2 p = clamp(position,float2(0),float2(size-1));
        uint2 a = uint2(p), b = min(a+1,size-1);
        float2 f = p-float2(a);
        return (plane[a.y*size.x+a.x]*(1-f.x) + plane[a.y*size.x+b.x]*f.x)*(1-f.y)
             + (plane[b.y*size.x+a.x]*(1-f.x) + plane[b.y*size.x+b.x]*f.x)*f.y;
    }
    kernel void alignmentCost(device const float *planes [[buffer(0)]],
                              device const float4 *shifts [[buffer(1)]],
                              device float *costs [[buffer(2)]],
                              constant uint4 &dims [[buffer(3)]],
                              constant float &cap [[buffer(4)]],
                              constant float &step [[buffer(5)]],
                              uint2 group [[threadgroup_position_in_grid]],
                              uint lane [[thread_index_in_threadgroup]],
                              uint simdWidth [[threads_per_simdgroup]],
                              threadgroup float *errors [[threadgroup(0)]]) {
        uint stride = dims.w == 0 ? 6 : 3;
        uint columns = (dims.x-16+stride-1)/stride, rows = (dims.y-16+stride-1)/stride;
        // SIMD exchange reads all 32 lanes even for the smallest coarse grid.
        uint samples = columns*rows, padded = 32;
        while (padded < samples) padded *= 2;
        uint side = dims.w == 0 ? 9 : 3, candidates = side*side;
        float2 center = dims.w == 0 ? float2(0) : shifts[group.y].xy;
        float2 delta = float2(int(group.x%side)-int(side/2),int(group.x/side)-int(side/2))*step;
        float2 offset = center+delta;
        uint n = dims.x*dims.y;
        device const float *source = planes+group.y*n, *reference = planes+dims.z*n;
        for (uint i=lane; i<padded; i+=256) {
            float value = INFINITY;
            if (i<samples) {
                uint2 p = uint2(8+stride*(i%columns),8+stride*(i/columns));
                float d = source[p.y*dims.x+p.x]-samplePlane(reference,float2(p)+offset,dims.xy);
                value = min(d*d,cap);
            }
            errors[i] = value;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        // Exact bitonic sorting with the same final ordering. On 32-wide SIMD
        // hardware, exchange the low five index bits in registers instead of making
        // every comparator round-trip through threadgroup memory and a full barrier.
        // Other SIMD widths retain the general shared-memory implementation.
        if (optimizedSort && simdWidth == 32) {
            for (uint i=lane; i<padded; i+=256) {
                float value=errors[i];
                for (uint length=2; length<=32; length*=2) {
                    for (uint distance=length/2; distance>0; distance/=2) {
                        float other=simd_shuffle_xor(value,distance);
                        bool takeMinimum=((i&length)==0)==((i&distance)==0);
                        value=takeMinimum ? min(value,other) : max(value,other);
                    }
                }
                errors[i]=value;
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
        for (uint length=(optimizedSort && simdWidth==32) ? 64 : 2; length<=padded; length*=2) {
            for (uint distance=length/2; distance>0; distance/=2) {
                if (optimizedSort && simdWidth==32 && distance<32) {
                    for (uint i=lane; i<padded; i+=256) {
                        float value=errors[i];
                        for (uint local=distance; local>0; local/=2) {
                            float other=simd_shuffle_xor(value,local);
                            bool takeMinimum=((i&length)==0)==((i&local)==0);
                            value=takeMinimum ? min(value,other) : max(value,other);
                        }
                        errors[i]=value;
                    }
                    threadgroup_barrier(mem_flags::mem_threadgroup);
                    break;
                }
                for (uint i=lane; i<padded; i+=256) {
                    uint j=i^distance;
                    if (j>i) {
                        float a=errors[i], b=errors[j];
                        bool ascending=(i&length)==0;
                        errors[i]=ascending ? min(a,b) : max(a,b);
                        errors[j]=ascending ? max(a,b) : min(a,b);
                    }
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);
            }
        }
        if (lane==0) {
            uint retained=max(1u,samples*4/5);
            float sum=0;
            for (uint i=0; i<retained; ++i) sum+=errors[i];
            costs[group.y*candidates+group.x]=sum/float(retained);
        }
    }
    kernel void alignmentChoose(device const float *costs [[buffer(0)]],
                                device float4 *shifts [[buffer(1)]],
                                constant uint4 &dims [[buffer(2)]],
                                constant float &step [[buffer(3)]], uint f [[thread_position_in_grid]]) {
        if (f>=dims.z) return;
        uint side=dims.w==0 ? 9 : 3, candidates=side*side;
        float4 best=dims.w==0 ? float4(0,0,INFINITY,0) : shifts[f];
        float2 center=best.xy;
        if (dims.w==1) best.z=INFINITY; // Dense and sparse costs are not comparable.
        for (uint i=0; i<candidates; ++i) {
            float c=costs[f*candidates+i];
            if (c<best.z) {
                best.xy=center+float2(int(i%side)-int(side/2),int(i/side)-int(side/2))*step;
                best.z=c;
            }
        }
        if (dims.w==0) best.w=best.z;
        shifts[f]=best;
    }

    inline float3 weights(float fraction) { return float3(1-fraction, 1, fraction)/2; }
    inline bool valid(int2 base, int2 size) {
        return all(base >= int2(0)) && all(base + 2 < size);
    }
    kernel void burstResidual(device const float *current [[buffer(0)]],
                              device const float2 *samples [[buffer(1)]],
                              device const float4 *motion [[buffer(2)]],
                              device float *residual [[buffer(3)]],
                              constant uint4 &dims [[buffer(4)]], uint i [[thread_position_in_grid]]) {
        uint n = dims.x*dims.y;
        if (i >= n*dims.z) return;
        uint f = i/n, p = i%n;
        float4 m = motion[f];
        int2 size = int2(dims.xy)*2;
        int2 base = int2(p%dims.x, p/dims.x)*2 + int2(m.xy);
        if (samples[i].y < 0.05f || !valid(base,size)) { residual[i] = 0; return; }
        float3 wx = weights(m.z), wy = weights(m.w);
        float predicted = 0;
        for (int y=0; y<3; ++y) for (int x=0; x<3; ++x)
            predicted += current[(base.y+y)*size.x+base.x+x]*wx[x]*wy[y];
        residual[i] = (samples[i].x-predicted)*samples[i].y;
    }
    kernel void burstUpdate(device const float *current [[buffer(0)]],
                            device float *next [[buffer(1)]],
                            device const float *residual [[buffer(2)]],
                            device const float4 *motion [[buffer(3)]],
                            device const float *baseline [[buffer(4)]],
                            device const float *normal [[buffer(5)]],
                            constant uint4 &dims [[buffer(6)]], uint i [[thread_position_in_grid]]) {
        int2 size = int2(dims.xy)*2;
        if (i >= uint(size.x*size.y)) return;
        int2 pixel = int2(i%size.x, i/size.x);
        float gradient = 0;
        for (uint f=0; f<dims.z; ++f) {
            float4 m = motion[f];
            // floor division matters at the negative motion border (C division truncates).
            int2 last = int2(floor(float2(pixel-int2(m.xy))/2));
            float3 wx = weights(m.z), wy = weights(m.w);
            for (int y=last.y-1; y<=last.y; ++y) for (int x=last.x-1; x<=last.x; ++x) {
                if (x<0 || y<0 || x>=int(dims.x) || y>=int(dims.y)) continue;
                int2 base = int2(x,y)*2 + int2(m.xy), k = pixel-base;
                if (!valid(base,size) || any(k<0) || any(k>2)) continue;
                gradient += residual[f*dims.x*dims.y+y*dims.x+x]*wx[k.x]*wy[k.y];
            }
        }
        int x=pixel.x, y=pixel.y, w=size.x, h=size.y;
        float neighbors = current[y*w+max(0,x-1)] + current[y*w+min(w-1,x+1)]
                        + current[max(0,y-1)*w+x] + current[min(h-1,y+1)*w+x];
        gradient += 0.05f*(neighbors-4*current[i]);
        next[i] = current[i] + 0.9f*(gradient + 0.015f*(baseline[i]-current[i]))/(normal[i]+0.015f+4*0.05f);
    }
    """#
}
