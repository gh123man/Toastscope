import Foundation

// Experimental still-capture path; never used by the live renderer.
// Reconstruct directly from original sensor integrals onto a 4x grid. A resized
// 2x local snapshot is the prior and exact fallback, not the input observations.
public struct HigherResolutionResult: Sendable {
    public let values, resizedSnapshot, cubicSnapshot, support: [Float]
    public let seconds: Double
    public let candidateCount: Int
    public let iterations: Int
    public let estimatedNoise: Float
    public let fallbackReason: String?
}

public struct HigherResolutionExperiment: Sendable {
    public let iterations: Int
    public init(iterations: Int = 240) { self.iterations = iterations }
    struct Observation {
        let base: Int
        let wx, wy: SIMD8<Float>
        let value, weight: Float
    }
    struct Candidate {
        let frame: BurstPlane
        let field: LocalBurstReconstructor.Field
        let mask: [Float]
    }

    // Stronger resize control: separable Catmull–Rom interpolation of the same
    // saved 2x image. It is a comparison only, never an observation or extra frame.
    private func cubicDouble(_ values: [Float], width: Int, height: Int) -> [Float] {
        func cubic(_ a: Float, _ b: Float, _ c: Float, _ d: Float, _ t: Float) -> Float {
            b + 0.5*t*(c-a+t*(2*a-5*b+4*c-d+t*(3*(b-c)+d-a)))
        }
        func sample(_ x: Int, _ y: Int) -> Float { values[min(height-1,max(0,y))*width+min(width-1,max(0,x))] }
        var output = [Float](repeating:0,count:width*height*4)
        for y in 0..<height*2 { for x in 0..<width*2 {
            let sx = (Float(x)+0.5)/2-0.5, sy = (Float(y)+0.5)/2-0.5
            let ix = Int(floor(sx)), iy = Int(floor(sy)), fx = sx-Float(ix), fy = sy-Float(iy)
            var rows = SIMD4<Float>(repeating:0)
            for r in 0..<4 { rows[r] = cubic(sample(ix-1,iy+r-1),sample(ix,iy+r-1),sample(ix+1,iy+r-1),sample(ix+2,iy+r-1),fx) }
            output[y*width*2+x] = cubic(rows[0],rows[1],rows[2],rows[3],fy)
        } }
        return output
    }

    // Robust spatial estimate in low-gradient regions. This is deliberately
    // conservative and uncalibrated: no inference of real sensor NETD is made.
    private func noiseEstimate(_ plane: BurstPlane) -> Float {
        let smooth = plane.blurred().blurred(), w = plane.width, h = plane.height
        var residuals: [Float] = []
        for y in stride(from:4,to:h-4,by:2) { for x in stride(from:4,to:w-4,by:2) {
            let i = y*w+x
            let gradient = abs(smooth.values[i+1]-smooth.values[i-1])+abs(smooth.values[i+w]-smooth.values[i-w])
            if gradient > 0.1 { continue }
            residuals.append(abs(plane.values[i]-(plane.values[i-1]+plane.values[i+1]+plane.values[i-w]+plane.values[i+w])/4))
        } }
        guard residuals.count >= 32 else { return .infinity }
        residuals.sort()
        return residuals[residuals.count/2]/(0.67449*sqrt(1.25))
    }

    public func reconstruct(_ frames: [BurstPlane], preview: [Float]? = nil) throws -> HigherResolutionResult {
        guard (1...480).contains(iterations) else { throw BurstError.invalidInput("4x iteration count must be 1–480") }
        let started = Date()
        // This validates dimensions, continuity, counts and finite samples first.
        let local = LocalBurstReconstructor()
        let snapshot = try local.reconstruct(frames)
        let reference = frames.last!, w = reference.width, h = reference.height, ow = w*4, oh = h*4
        let displayed = try preview ?? BurstReconstructor().reconstruct(Array(frames.suffix(8))).values
        let saved2x = try snapshot.preservingPreview(displayed)
        let fallback = BurstPlane(width:w*2,height:h*2,values:saved2x,time:0,sequence:0).doubled()
        let cubic = cubicDouble(saved2x,width:w*2,height:h*2)
        let noise = noiseEstimate(reference)
        func result(_ values: [Float], _ support: [Float], _ count: Int, reason: String? = nil) -> HigherResolutionResult {
            HigherResolutionResult(values:values,resizedSnapshot:fallback,cubicSnapshot:cubic,support:support,seconds:Date().timeIntervalSince(started),candidateCount:count,iterations:iterations,estimatedNoise:noise.isFinite ? noise : -1,fallbackReason:reason)
        }
        let zero = [Float](repeating:0,count:ow*oh)
        guard snapshot.image.support.contains(where:{$0 > 0.5}) else { return result(fallback,zero,0,reason:"No confident 2x reconstruction") }
        // More output unknowns amplify noise. Above about 1.5 native quantization
        // steps of estimated sigma, retain 2x until a calibrated noise model exists.
        guard noise <= 1.5/64 else { return result(fallback,zero,0,reason:"Noise too high or insufficient smooth samples for 4x") }
        let prepared = frames.map{$0.blurred().blurred()}, ref = prepared.last!
        let span = max(0.1,reference.values.max()!-reference.values.min()!)
        let registration = BurstReconstructor()
        var candidates: [Candidate] = []
        for (i,source) in frames.enumerated() {
            let isReference = i == frames.count-1
            let seed = isReference ? BurstAlignment() : registration.align(source,reference)
            if !isReference && seed.reason != "aligned" { continue }
            let field = local.field(prepared[i],ref,seed:seed)
            var mask = [Float](repeating:isReference ? 1 : 0,count:w*h)
            if !isReference {
                for y in 4..<h-4 { for x in 4..<w-4 {
                    let d = field.offset(Float(x),Float(y)), rx = Float(x)+d.x, ry = Float(y)+d.y
                    guard rx >= 4, ry >= 4, rx < Float(w-4), ry < Float(h-4) else { continue }
                    let residual = abs(prepared[i].values[y*w+x]-ref.sample(rx,ry))
                    let gradient = abs(ref.sample(rx+1,ry)-ref.sample(rx-1,ry))+abs(ref.sample(rx,ry+1)-ref.sample(rx,ry-1))
                    let ratio = residual/(0.04+span*0.008+gradient*0.075)
                    mask[y*w+x] = ratio < 1 ? pow(1-ratio*ratio,2) : 0
                } }
                mask = MetalBurstSolver.erode(mask,width:w,height:h)
            }
            if Float(mask.filter{$0 > 0.25}.count)/Float(w*h) >= 0.35 {
                candidates.append(Candidate(frame:source,field:field,mask:mask))
            }
        }
        // At 4x, three phases are inadequate. Require at least eight observed
        // quarter-pixel bins, spread across at least three rows and columns.
        guard candidates.count >= 8 else { return result(fallback,zero,candidates.count,reason:"Fewer than eight consistent frames") }
        var observations: [Observation] = []
        observations.reserveCapacity(candidates.count*w*h)
        var normalization = zero
        var coverage = [UInt32](repeating:0,count:ow*oh)
        for (f,candidate) in candidates.enumerated() {
            for y in 0..<h { for x in 0..<w {
                let weight = candidate.mask[y*w+x]
                if weight < 0.05 { continue }
                let d = candidate.field.offset(Float(x),Float(y))
                let sx = 4*(Float(x)+d.x), sy = 4*(Float(y)+d.y)
                let ix = Int(floor(sx)), iy = Int(floor(sy)), fx = sx-Float(ix), fy = sy-Float(iy)
                if ix < 0 || iy < 0 || ix+4 >= ow || iy+4 >= oh { continue }
                let wx = SIMD8<Float>(1-fx,1,1,1,fx,0,0,0)/4
                let wy = SIMD8<Float>(1-fy,1,1,1,fy,0,0,0)/4
                let sample = Observation(base:iy*ow+ix,wx:wx,wy:wy,value:candidate.frame.values[y*w+x],weight:weight)
                observations.append(sample)
                for ky in 0..<5 { for kx in 0..<5 {
                    let index = sample.base+ky*ow+kx, a = wx[kx]*wy[ky]
                    normalization[index] += weight*a
                    if weight > 0.25 && a > 0.005 { coverage[index] |= UInt32(1)<<f }
                } }
            } }
        }
        var support = zero
        for y in 0..<oh { for x in 0..<ow {
            let i = y*ow+x
            let lowerSupport = snapshot.image.support[(y/2)*(w*2)+x/2]
            guard lowerSupport > 0.5, coverage[i].nonzeroBitCount >= 8 else { continue }
            let rx = (Float(x)+0.5)/4-0.5, ry = (Float(y)+0.5)/4-0.5
            var bins: UInt16 = 0, columns: UInt8 = 0, rows: UInt8 = 0, veto = false
            for (f,candidate) in candidates.enumerated() {
                let p = candidate.field.sourcePoint(rx,ry)
                if p.x >= 4 && p.y >= 4 && p.x < Float(w-4) && p.y < Float(h-4),
                   candidate.mask[Int(p.y.rounded())*w+Int(p.x.rounded())] < 0.1 { veto = true; break }
                guard coverage[i] & (UInt32(1)<<f) != 0 else { continue }
                let d = candidate.field.offset(p.x,p.y)
                let bx = Int((d.x*4).rounded()).quotientAndRemainder(dividingBy:4).remainder
                let by = Int((d.y*4).rounded()).quotientAndRemainder(dividingBy:4).remainder
                let cx = (bx+4)%4, cy = (by+4)%4
                bins |= UInt16(1)<<(cy*4+cx); columns |= UInt8(1)<<cx; rows |= UInt8(1)<<cy
            }
            if !veto && bins.nonzeroBitCount >= 8 && columns.nonzeroBitCount >= 3 && rows.nonzeroBitCount >= 3 { support[i] = lowerSupport }
        } }
        guard support.contains(where:{$0 > 0}) else { return result(fallback,support,candidates.count,reason:"Insufficient quarter-pixel sampling coverage") }
        // Feather over the same physical width as the 2x solver (twice as many pixels).
        var feather = BurstPlane(width:ow,height:oh,values:support,time:0,sequence:0)
        for _ in 0..<8 { feather = feather.blurred() }
        for i in support.indices { support[i] *= feather.values[i] }
        var output = fallback
        let prior: Float = 0.015, smoothness: Float = 0.025
        for _ in 0..<iterations {
            var gradient = zero
            for sample in observations {
                var predicted: Float = 0
                for ky in 0..<5 { for kx in 0..<5 { predicted += output[sample.base+ky*ow+kx]*sample.wx[kx]*sample.wy[ky] } }
                let residual = (sample.value-predicted)*sample.weight
                for ky in 0..<5 { for kx in 0..<5 { gradient[sample.base+ky*ow+kx] += residual*sample.wx[kx]*sample.wy[ky] } }
            }
            for y in 0..<oh { for x in 0..<ow {
                let i = y*ow+x
                let neighbors = output[y*ow+max(0,x-1)]+output[y*ow+min(ow-1,x+1)]
                    + output[max(0,y-1)*ow+x]+output[min(oh-1,y+1)*ow+x]
                gradient[i] += smoothness*(neighbors-4*output[i])
            } }
            for i in output.indices { output[i] += 0.9*(gradient[i]+prior*(fallback[i]-output[i]))/(normalization[i]+prior+4*smoothness) }
        }
        for i in output.indices {
            output[i] = support[i] == 0 ? fallback[i] : fallback[i]+support[i]*(output[i]-fallback[i])
        }
        guard output.allSatisfy(\.isFinite) else { throw BurstError.invalidInput("Nonfinite 4x result") }
        return result(output,support,candidates.count)
    }
}
