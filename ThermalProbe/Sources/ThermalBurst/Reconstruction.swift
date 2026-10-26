import Foundation

// Shared reference solver for offline benchmarks and the experimental background preview.
public struct BurstPlane: Sendable {
    public let width: Int
    public let height: Int
    public let values: [Float]
    public let time: Double
    public let sequence: Int

    public init(width: Int, height: Int, values: [Float], time: Double, sequence: Int) {
        self.width = width; self.height = height; self.values = values; self.time = time; self.sequence = sequence
    }

    public func sample(_ x: Float, _ y: Float) -> Float {
        let x = min(Float(width - 1), max(0, x)), y = min(Float(height - 1), max(0, y))
        let ix = Int(x), iy = Int(y), fx = x - Float(ix), fy = y - Float(iy)
        let jx = min(width - 1, ix + 1), jy = min(height - 1, iy + 1)
        return (values[iy*width+ix]*(1-fx) + values[iy*width+jx]*fx)*(1-fy)
            + (values[jy*width+ix]*(1-fx) + values[jy*width+jx]*fx)*fy
    }
    public func blurred() -> BurstPlane {
        var horizontal = values, output = values
        for y in 0..<height { for x in 0..<width {
            horizontal[y*width+x] = (values[y*width+max(0,x-1)] + 2*values[y*width+x] + values[y*width+min(width-1,x+1)])/4
        } }
        for y in 0..<height { for x in 0..<width {
            output[y*width+x] = (horizontal[max(0,y-1)*width+x] + 2*horizontal[y*width+x] + horizontal[min(height-1,y+1)*width+x])/4
        } }
        return BurstPlane(width: width, height: height, values: output, time: time, sequence: sequence)
    }
    public func doubled() -> [Float] {
        (0..<height*2).flatMap { y in (0..<width*2).map { x in sample((Float(x)+0.5)/2-0.5, (Float(y)+0.5)/2-0.5) } }
    }
}

public struct BurstAlignment: Codable, Sendable, Equatable {
    var dx: Float = 0 // Source pixel cell [x,x+1) maps to reference [x+dx,x+dx+1).
    var dy: Float = 0
    var acceptedFraction: Float = 0
    var reason = "reference"
}
public struct BurstStageTimings: Sendable {
    public var simdAlignment = false
    public var alignment: Double = 0
    public var masks: Double = 0
    public var coverage: Double = 0
    public var solve: Double = 0
    public var blend: Double = 0
}
public struct BurstResult: Sendable {
    public let values: [Float]
    public let baseline: [Float]
    public let support: [Float]
    public let alignments: [BurstAlignment]
    public let phaseCount: Int
    public let elapsed: Double
    public var backend = "CPU"
    public var fallbackReason: String?
    public var solveSeconds: Double = 0
    public var timings = BurstStageTimings()
}
public enum BurstError: Error { case invalidInput(String) }

public struct BurstReconstructor {
    let iterations: Int
    public init(iterations: Int = 60) { self.iterations = iterations }

    // Low-pass registration suppresses sample aliasing; reconstruction uses the original planes.
    private func align(_ source: BurstPlane, _ reference: BurstPlane) -> BurstAlignment {
        let a = source.blurred().blurred(), b = reference.blurred().blurred()
        let w = a.width, h = a.height
        let span = max(0.1, (b.values.max() ?? 0) - (b.values.min() ?? 0))
        func cost(_ dx: Float, _ dy: Float, stride: Int) -> Float {
            var errors: [Float] = []
            for y in Swift.stride(from: 8, to: h-8, by: stride) {
                for x in Swift.stride(from: 8, to: w-8, by: stride) {
                    let d = a.values[y*w+x] - b.sample(Float(x)+dx, Float(y)+dy)
                    // Cap outliers so a small moving object cannot dominate global alignment.
                    errors.append(min(d*d, span*span*0.01))
                }
            }
            errors.sort()
            let retained = max(1, errors.count*4/5)
            return errors.prefix(retained).reduce(0,+)/Float(retained)
        }
        var dx: Float = 0, dy: Float = 0, best = Float.infinity
        var candidates: [(Float, Float, Float)] = []
        // Search twice as far without quadrupling the cost. The blurred guide
        // supports a sparse coarse pass; all subpixel refinement uses the dense
        // grid. Reset the cost when changing grids so unlike scores never compete.
        for y in -4...4 { for x in -4...4 {
            let tx = Float(x)*2, ty = Float(y)*2
            let c = cost(tx, ty, stride: 6)
            candidates.append((tx,ty,c))
            if c < best { best = c; dx = tx; dy = ty }
        } }
        let coarseBest = best
        best = .infinity
        for step: Float in [1,0.5,0.25,0.125,0.0625,0.03125,0.015625] {
            let cx = dx, cy = dy
            for y in -1...1 { for x in -1...1 {
                let tx = cx + Float(x)*step, ty = cy + Float(y)*step
                let c = cost(tx,ty,stride:3)
                if c < best { best = c; dx = tx; dy = ty }
            } }
        }
        let alternative = candidates.filter { hypot($0.0-dx, $0.1-dy) > 1.5 }.map { $0.2 }.min() ?? .infinity
        if abs(dx) >= 7.9 || abs(dy) >= 7.9 { return BurstAlignment(dx:dx,dy:dy,reason:"motion outside search range") }
        if alternative < max(0.000001, coarseBest*1.15) { return BurstAlignment(dx:dx,dy:dy,reason:"ambiguous or textureless alignment") }
        return BurstAlignment(dx: dx, dy: dy, reason: "aligned")
    }

    private struct Observation {
        let base: Int
        let wx: SIMD3<Float>
        let wy: SIMD3<Float>
        let value: Float
        let weight: Float
        let phase: UInt16
    }

    public func reconstruct(_ frames: [BurstPlane]) throws -> BurstResult {
        try reconstruct(frames, accelerator: nil)
    }

    // GPU and reference share registration, rejection and final blending.
    func reconstruct(_ frames: [BurstPlane], accelerator: MetalBurstSolver?) throws -> BurstResult {
        let started = Date()
        guard (2...12).contains(frames.count), let ref = frames.last,
              ref.width >= 32, ref.height >= 32, ref.width <= 256, ref.height <= 192,
              iterations > 0, iterations <= 200 else { throw BurstError.invalidInput("Expected 2–12 planes, dimensions 32...256 × 32...192, and 1–200 iterations") }
        for (i,f) in frames.enumerated() {
            guard f.width == ref.width, f.height == ref.height, f.values.count == ref.width*ref.height,
                  f.values.allSatisfy({ $0.isFinite }), f.time.isFinite, f.sequence >= 0 else { throw BurstError.invalidInput("Invalid plane dimensions or nonfinite values") }
            if i > 0 {
                let previous = frames[i-1]
                guard previous.sequence < Int.max, f.sequence == previous.sequence + 1, f.time > previous.time, f.time-previous.time <= 0.1 else {
                    throw BurstError.invalidInput("Burst has duplicate, missing, reordered, or stale frames")
                }
            }
        }
        let w = ref.width, h = ref.height, ow = w*2, oh = h*2
        let baseline = ref.doubled()
        let prepared = accelerator?.prepare(frames)
        let blurredRef = prepared?.last ?? ref.blurred().blurred()
        let span = max(0.1, ref.values.max()! - ref.values.min()!)
        let alignmentStart = ProcessInfo.processInfo.systemUptime
        let acceleratedAlignments: [BurstAlignment]?
        if let accelerator, let prepared { acceleratedAlignments = try accelerator.align(prepared) }
        else { acceleratedAlignments = nil }
        var timings = BurstStageTimings()
        timings.simdAlignment = accelerator?.usesSIMDSort ?? false
        timings.alignment = ProcessInfo.processInfo.systemUptime-alignmentStart
        let masksStart = ProcessInfo.processInfo.systemUptime
        var alignments: [BurstAlignment] = [], masks: [[Float]] = []
        var phases: [SIMD2<Float>] = [SIMD2(0,0)], phaseIDs: [Int] = []
        for (index, frame) in frames.enumerated() {
            let isReference = index == frames.count-1
            var motion = isReference ? BurstAlignment() : (acceleratedAlignments?[index] ?? align(frame, ref))
            var mask = [Float](repeating: isReference ? 1 : 0, count:w*h)
            if !isReference && motion.reason == "aligned" {
                let blurred = prepared?[index] ?? frame.blurred().blurred()
                for y in 4..<h-4 { for x in 4..<w-4 {
                    let rx = Float(x)+motion.dx, ry = Float(y)+motion.dy
                    guard rx >= 4, ry >= 4, rx < Float(w-4), ry < Float(h-4) else { continue }
                    let residual = abs(blurred.values[y*w+x] - blurredRef.sample(rx,ry))
                    let gx = abs(blurredRef.sample(rx+1,ry)-blurredRef.sample(rx-1,ry))/2
                    let gy = abs(blurredRef.sample(rx,ry+1)-blurredRef.sample(rx,ry-1))/2
                    let tolerance = 0.04 + span*0.008 + (gx+gy)*0.15
                    mask[y*w+x] = residual < tolerance ? pow(1-pow(residual/tolerance,2),2) : 0
                } }
                // Expand rejection around moving edges so neighboring footprints cannot leave trails.
                if accelerator != nil {
                    mask = MetalBurstSolver.erode(mask,width:w,height:h)
                } else {
                let original = mask
                for y in 3..<h-3 { for x in 3..<w-3 {
                    var minimum = original[y*w+x]
                    for ky in -2...2 { for kx in -2...2 { minimum = min(minimum,original[(y+ky)*w+x+kx]) } }
                    mask[y*w+x] = minimum
                } }
                }
                motion.acceptedFraction = Float(mask.filter { $0 > 0.25 }.count)/Float(w*h)
                if motion.acceptedFraction < 0.45 { mask = mask.map { _ in 0 }; motion.reason = "inconsistent scene" }
            } else if isReference { motion.acceptedFraction = 1 }
            let phase = SIMD2(motion.dx - floor(motion.dx), motion.dy - floor(motion.dy))
            func distance(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
                let x = abs(a.x-b.x), y = abs(a.y-b.y)
                return hypot(min(x,1-x),min(y,1-y))
            }
            var phaseID = 0
            if motion.reason == "aligned" {
                if let p = phases.firstIndex(where: { distance($0,phase) < 0.18 }) { phaseID = p }
                else { phaseID = phases.count; phases.append(phase) }
            }
            phaseIDs.append(phaseID); alignments.append(motion); masks.append(mask)
        }
        // Require genuinely different sampling positions in both axes, not just repeated frames.
        let px = phases.map { $0.x > 0.5 ? $0.x-1 : $0.x }, py = phases.map { $0.y > 0.5 ? $0.y-1 : $0.y }
        var area: Float = 0
        for i in phases.indices { for j in phases.indices { area = max(area,abs(px[i]*py[j]-px[j]*py[i])) } }
        timings.masks = ProcessInfo.processInfo.systemUptime-masksStart
        guard phases.count >= 3, area > 0.04 else {
            return BurstResult(values:baseline,baseline:baseline,support:baseline.map{_ in 0},alignments:alignments,phaseCount:phases.count,elapsed:Date().timeIntervalSince(started),backend: accelerator == nil ? "CPU" : "Metal", timings:timings)
        }
        // Conservative prototype: any accepted frame that disagrees locally vetoes
        // reconstruction there. This prevents a few matching phases from hiding an occlusion.
        let coverageStart = ProcessInfo.processInfo.systemUptime
        var consistent = [Float](repeating:1,count:w*h)
        for f in 0..<frames.count-1 where alignments[f].reason == "aligned" {
            let plane = BurstPlane(width:w,height:h,values:masks[f],time:0,sequence:0)
            for y in 0..<h { for x in 0..<w {
                if plane.sample(Float(x)-alignments[f].dx,Float(y)-alignments[f].dy) < 0.25 { consistent[y*w+x] = 0 }
            } }
        }
        let consistentHigh = BurstPlane(width:w,height:h,values:consistent,time:0,sequence:0).doubled()
        var observations: [Observation] = []
        if accelerator == nil { observations.reserveCapacity(frames.count*w*h) }
        var normalization = [Float](repeating:0,count:ow*oh)
        var coverage = [UInt16](repeating:0,count:ow*oh)
        for (f,frame) in frames.enumerated() {
            let motion = alignments[f]
            for y in 0..<h { for x in 0..<w {
                let weight = masks[f][y*w+x]
                if weight < 0.05 { continue }
                let sx = 2*(Float(x)+motion.dx), sy = 2*(Float(y)+motion.dy)
                let ix = Int(floor(sx)), iy = Int(floor(sy)), fx = sx-Float(ix), fy = sy-Float(iy)
                if ix < 0 || iy < 0 || ix+2 >= ow || iy+2 >= oh { continue }
                // Exact area overlap of a translated unit sensor pixel with 2× grid cells.
                let wx = SIMD3<Float>(1-fx,1,fx)/2, wy = SIMD3<Float>(1-fy,1,fy)/2
                let phase = UInt16(1) << phaseIDs[f]
                let sample = Observation(base:iy*ow+ix,wx:wx,wy:wy,value:frame.values[y*w+x],weight:weight,phase:phase)
                if accelerator == nil { observations.append(sample) }
                for ky in 0..<3 { for kx in 0..<3 {
                    let i = sample.base+ky*ow+kx, a = wx[kx]*wy[ky]
                    normalization[i] += weight*a
                    if weight > 0.25 && a > 0.02 { coverage[i] |= phase }
                } }
            } }
        }
        timings.coverage = ProcessInfo.processInfo.systemUptime-coverageStart
        let solveStarted = ProcessInfo.processInfo.systemUptime
        var output: [Float]
        if let accelerator {
            output = try accelerator.solve(frames: frames, alignments: alignments, masks: masks,
                baseline: baseline, normalization: normalization, iterations: iterations)
        } else {
            output = solveCPU(observations: observations, baseline: baseline,
                normalization: normalization, width: ow, height: oh)
        }
        let solveSeconds = ProcessInfo.processInfo.systemUptime - solveStarted
        let blendStart = ProcessInfo.processInfo.systemUptime
        timings.solve = solveSeconds
        var support = [Float](repeating:0,count:output.count)
        for i in output.indices { support[i] = coverage[i].nonzeroBitCount >= 3 && consistentHigh[i] > 0.99 ? 1 : 0 }
        // Feather the eligibility mask inward; pixels with insufficient history remain exact fallback.
        let maskPlane = BurstPlane(width:ow,height:oh,values:support,time:0,sequence:0).blurred().blurred()
        for i in output.indices {
            support[i] *= maskPlane.values[i]
            output[i] = baseline[i] + support[i]*(output[i]-baseline[i])
        }
        timings.blend = ProcessInfo.processInfo.systemUptime-blendStart
        return BurstResult(values:output,baseline:baseline,support:support,alignments:alignments,phaseCount:phases.count,elapsed:Date().timeIntervalSince(started),
            backend: accelerator == nil ? "CPU" : "Metal", solveSeconds: solveSeconds, timings:timings)
    }

    private func solveCPU(observations: [Observation], baseline: [Float], normalization: [Float],
                          width ow: Int, height oh: Int) -> [Float] {
        // Solve weighted data consistency with a weak prior to the newest bilinear frame.
        // This inverts shifted pixel integration; it is not sharpen-after-upscale or warp-and-average.
        let prior: Float = 0.015
        let smoothness: Float = 0.05
        var output = baseline
        for _ in 0..<iterations {
            var gradient = [Float](repeating:0,count:output.count)
            for sample in observations {
                var predicted: Float = 0
                for ky in 0..<3 { for kx in 0..<3 { predicted += output[sample.base+ky*ow+kx]*sample.wx[kx]*sample.wy[ky] } }
                let residual = (sample.value-predicted)*sample.weight
                for ky in 0..<3 { for kx in 0..<3 { gradient[sample.base+ky*ow+kx] += residual*sample.wx[kx]*sample.wy[ky] } }
            }
            // Weak spatial regularization prevents inversion from amplifying sensor noise.
            // It belongs to the data-consistency solve, not a post-processing sharpening pass.
            for y in 0..<oh { for x in 0..<ow {
                let i = y*ow+x
                let neighbors = output[y*ow+max(0,x-1)] + output[y*ow+min(ow-1,x+1)]
                    + output[max(0,y-1)*ow+x] + output[min(oh-1,y+1)*ow+x]
                gradient[i] += smoothness*(neighbors-4*output[i])
            } }
            for i in output.indices {
                output[i] += 0.9*(gradient[i] + prior*(baseline[i]-output[i]))/(normalization[i]+prior+4*smoothness)
            }
        }
        return output
    }
}
