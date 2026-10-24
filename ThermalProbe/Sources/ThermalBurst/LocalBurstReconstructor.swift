import Foundation

public struct SnapshotReconstruction: Sendable {
    public let image: BurstResult
    public let candidateCount: Int
    public let selectedSequences: [Int]
    public let locallyAlignedFraction: Float
    public func preservingPreview(_ preview: [Float]) throws -> [Float] {
        guard preview.count == image.values.count, preview.allSatisfy({$0.isFinite}) else { throw BurstError.invalidInput("Invalid preview fallback") }
        var result = image.values
        for i in result.indices {
            if image.support[i] == 0 { result[i] = preview[i] }
            else if image.support[i] < 1 { result[i] += (1-image.support[i])*(preview[i]-image.baseline[i]) }
        }
        return result
    }
}

/// More expensive, independent snapshot path. Never runs on the live renderer's queue.
/// Piecewise translations approximate small rotation/local motion; they do not model
/// arbitrary deformation or the optical PSF. Original temperatures are never replaced.
public struct LocalBurstReconstructor: Sendable {
    public let iterations: Int
    public let maximumFrames: Int
    public init(iterations: Int = 120, maximumFrames: Int = 12) {
        self.iterations = iterations; self.maximumFrames = maximumFrames
    }

    struct Field {
        let width: Int, height: Int, columns: Int, rows: Int
        let offsets: [SIMD2<Float>]
        let localCount: Int
        let global: BurstAlignment
        static let spacing = 16
        func offset(_ x: Float, _ y: Float) -> SIMD2<Float> {
            let u = min(Float(columns-1),max(0,x/Float(Self.spacing)))
            let v = min(Float(rows-1),max(0,y/Float(Self.spacing)))
            let ix = min(columns-2,Int(u)), iy = min(rows-2,Int(v))
            let fx = u-Float(ix), fy = v-Float(iy)
            return (offsets[iy*columns+ix]*(1-fx)+offsets[iy*columns+ix+1]*fx)*(1-fy)
                + (offsets[(iy+1)*columns+ix]*(1-fx)+offsets[(iy+1)*columns+ix+1]*fx)*fy
        }
        func sourcePoint(_ x: Float, _ y: Float) -> SIMD2<Float> {
            let target = SIMD2(x,y)
            var source = target-offset(x,y)
            for _ in 0..<3 { source = target-offset(source.x,source.y) }
            return source
        }
    }
    struct Candidate {
        let index: Int
        let field: Field
        let mask: [Float]
        let quality: Float
    }

    /// Patch refinement using the reference gradient and robust normal equations.
    /// A conditioned 2-D tensor, bounded steps and a reverse check reject aperture/
    /// texture ambiguities. Registration alone uses the low-pass planes.
    private func track(_ source: BurstPlane, _ reference: BurstPlane, at center: SIMD2<Float>, seed: SIMD2<Float>) -> (SIMD2<Float>, Float, Float)? {
        var displacement = seed
        func residual(_ d: SIMD2<Float>) -> Float {
            var sum: Float = 0, count: Float = 0
            for y in stride(from:-10,through:10,by:2) { for x in stride(from:-10,through:10,by:2) {
                let p = center+SIMD2(Float(x),Float(y)), q = p+d
                if p.x < 2 || p.y < 2 || q.x < 2 || q.y < 2 || p.x >= Float(source.width-2) || p.y >= Float(source.height-2) || q.x >= Float(source.width-2) || q.y >= Float(source.height-2) { continue }
                let r = source.sample(p.x,p.y)-reference.sample(q.x,q.y)
                sum += r*r; count += 1
            } }
            return count >= 36 ? sum/count : .infinity
        }
        for _ in 0..<10 {
            var xx: Float = 0, xy: Float = 0, yy: Float = 0, bx: Float = 0, by: Float = 0, count = 0
            for y in stride(from:-10,through:10,by:2) { for x in stride(from:-10,through:10,by:2) {
                let p = center+SIMD2(Float(x),Float(y)), q = p+displacement
                if p.x < 2 || p.y < 2 || q.x < 2 || q.y < 2 || p.x >= Float(source.width-2) || p.y >= Float(source.height-2) || q.x >= Float(source.width-2) || q.y >= Float(source.height-2) { continue }
                let r = source.sample(p.x,p.y)-reference.sample(q.x,q.y)
                let gx = (reference.sample(q.x+1,q.y)-reference.sample(q.x-1,q.y))*0.5
                let gy = (reference.sample(q.x,q.y+1)-reference.sample(q.x,q.y-1))*0.5
                let weight = min(1,0.12/max(0.0001,abs(r)))
                xx += weight*gx*gx; xy += weight*gx*gy; yy += weight*gy*gy
                bx += weight*gx*r; by += weight*gy*r; count += 1
            } }
            let determinant = xx*yy-xy*xy, trace = xx+yy
            guard count >= 36, trace > 0.002, determinant > trace*trace*0.004 else { return nil }
            var delta = SIMD2((yy*bx-xy*by)/determinant,(xx*by-xy*bx)/determinant)
            let length = hypot(delta.x,delta.y)
            if length > 0.6 { delta *= 0.6/length }
            displacement += delta
            guard displacement.x.isFinite, displacement.y.isFinite, hypot(displacement.x-seed.x,displacement.y-seed.y) < 4 else { return nil }
            if length < 0.002 { break }
        }
        let cost = residual(displacement)
        guard cost.isFinite else { return nil }
        return (displacement,cost,residual(seed))
    }

    private func field(_ source: BurstPlane, _ reference: BurstPlane, seed: BurstAlignment) -> Field {
        let columns = (source.width-1)/Field.spacing+2, rows = (source.height-1)/Field.spacing+2
        let initial = SIMD2(seed.dx,seed.dy)
        var offsets = [SIMD2<Float>](repeating:initial,count:columns*rows)
        for y in 0..<rows { for x in 0..<columns {
            let p = SIMD2(Float(min(source.width-1,x*Field.spacing)),Float(min(source.height-1,y*Field.spacing)))
            guard let (forward,cost,initialCost) = track(source,reference,at:p,seed:initial),
                  let (reverse,_,_) = track(reference,source,at:p+forward,seed:-forward),
                  hypot(forward.x+reverse.x,forward.y+reverse.y) < 0.15, cost < min(0.03,initialCost*0.8),
                  hypot(forward.x-initial.x,forward.y-initial.y) > 0.12 else { continue }
            offsets[y*columns+x] = forward
        } }
        // Do not interpolate a large flow discontinuity across an occlusion boundary.
        let before = offsets
        for y in 0..<rows { for x in 0..<columns {
            let i = y*columns+x
            for (nx,ny) in [(max(0,x-1),y),(min(columns-1,x+1),y),(x,max(0,y-1)),(x,min(rows-1,y+1))] {
                let d = before[i]-before[ny*columns+nx]
                if hypot(d.x,d.y) > 1.5 { offsets[i] = initial; break }
            }
        } }
        let localCount = offsets.filter { hypot($0.x-initial.x,$0.y-initial.y) > 0.12 }.count
        return Field(width:source.width,height:source.height,columns:columns,rows:rows,offsets:offsets,localCount:localCount,global:seed)
    }

    public func reconstruct(_ frames: [BurstPlane]) throws -> SnapshotReconstruction {
        let started = Date()
        guard (2...24).contains(frames.count), (2...12).contains(maximumFrames), (1...200).contains(iterations),
              let reference = frames.last, (32...256).contains(reference.width), (32...192).contains(reference.height) else {
            throw BurstError.invalidInput("Expected 2–24 consecutive frames, 2–12 selected frames and 1–200 iterations")
        }
        let w = reference.width, h = reference.height, ow = w*2, oh = h*2
        for (i,f) in frames.enumerated() {
            guard f.width == w, f.height == h, f.values.count == w*h, f.values.allSatisfy({$0.isFinite}), f.time.isFinite, f.sequence >= 0 else { throw BurstError.invalidInput("Invalid snapshot plane") }
            if i > 0 {
                let previous = frames[i-1]
                guard previous.sequence < Int.max, f.sequence == previous.sequence+1, f.time > previous.time, f.time-previous.time <= 0.1 else { throw BurstError.invalidInput("Discontinuous snapshot history") }
            }
        }
        let baseline = reference.doubled(), prepared = frames.map { $0.blurred().blurred() }
        let ref = prepared.last!, span = max(0.1,reference.values.max()!-reference.values.min()!)
        let solver = BurstReconstructor(iterations:iterations)
        // Below roughly ten native 1/64 °C quantization steps across the scene,
        // subpixel diversity is too uncertain for this uncalibrated noise model.
        if span < 0.15 {
            let image = BurstResult(values:baseline,baseline:baseline,support:baseline.map{_ in 0},alignments:[BurstAlignment()],phaseCount:1,elapsed:Date().timeIntervalSince(started),backend:"CPU local snapshot")
            return SnapshotReconstruction(image:image,candidateCount:frames.count,selectedSequences:[reference.sequence],locallyAlignedFraction:0)
        }
        var candidates: [Candidate] = []
        for (index,source) in frames.enumerated() {
            let isReference = index == frames.count-1
            let seed = isReference ? BurstAlignment() : solver.align(source,reference)
            // A failed global match is not permission to synthesize a local flow.
            if !isReference && seed.reason != "aligned" { continue }
            let motion = field(prepared[index],ref,seed:seed)
            var mask = [Float](repeating:isReference ? 1 : 0,count:w*h)
            if !isReference {
                for y in 4..<h-4 { for x in 4..<w-4 {
                    let d = motion.offset(Float(x),Float(y)), rx = Float(x)+d.x, ry = Float(y)+d.y
                    guard rx >= 4, ry >= 4, rx < Float(w-4), ry < Float(h-4) else { continue }
                    let residual = abs(prepared[index].values[y*w+x]-ref.sample(rx,ry))
                    let gradient = abs(ref.sample(rx+1,ry)-ref.sample(rx-1,ry))+abs(ref.sample(rx,ry+1)-ref.sample(rx,ry-1))
                    let tolerance = 0.04+span*0.008+gradient*0.075
                    let ratio = residual/tolerance
                    mask[y*w+x] = ratio < 1 ? pow(1-ratio*ratio,2) : 0
                } }
                mask = MetalBurstSolver.erode(mask,width:w,height:h)
            }
            let accepted = Float(mask.filter{$0 > 0.25}.count)/Float(w*h)
            if !isReference && accepted < 0.35 { continue }
            // Downweight visibly blurred candidates, without rewarding noise variance.
            var energy: Float = 0, referenceEnergy: Float = 0
            for y in stride(from:4,to:h-4,by:3) { for x in stride(from:4,to:w-4,by:3) {
                energy += abs(prepared[index].values[y*w+x+1]-prepared[index].values[y*w+x-1]) + abs(prepared[index].values[(y+1)*w+x]-prepared[index].values[(y-1)*w+x])
                referenceEnergy += abs(ref.values[y*w+x+1]-ref.values[y*w+x-1]) + abs(ref.values[(y+1)*w+x]-ref.values[(y-1)*w+x])
            } }
            let sharpness = min(1,energy/max(0.001,referenceEnergy))
            if !isReference && sharpness < 0.65 { continue }
            candidates.append(Candidate(index:index,field:motion,mask:mask,quality:accepted*sharpness))
        }
        var selected = [candidates.removeLast()] // The newest, untouched reference is always retained.
        func phaseDistance(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
            let d = a-b, x = abs(d.x-d.x.rounded()), y = abs(d.y-d.y.rounded())
            return hypot(x,y)
        }
        while selected.count < maximumFrames && !candidates.isEmpty {
            let scores = candidates.map { candidate -> Float in
                var novelty: Float = 0
                for y in [Float(h)*0.25,Float(h)*0.5,Float(h)*0.75] { for x in [Float(w)*0.25,Float(w)*0.5,Float(w)*0.75] {
                    let d = candidate.field.offset(x,y)
                    novelty += selected.map{phaseDistance(d,$0.field.offset(x,y))}.min() ?? 0
                } }
                return candidate.quality*(0.05+novelty/9)
            }
            let best = scores.indices.max(by:{scores[$0] < scores[$1]})!
            selected.append(candidates.remove(at:best))
        }
        selected.sort{$0.index < $1.index}
        var observations: [BurstReconstructor.Observation] = []
        observations.reserveCapacity(selected.count*w*h)
        var normalization = [Float](repeating:0,count:ow*oh), coverage = [UInt16](repeating:0,count:ow*oh)
        for (f,candidate) in selected.enumerated() {
            let source = frames[candidate.index]
            for y in 0..<h { for x in 0..<w {
                let weight = candidate.mask[y*w+x]
                if weight < 0.05 { continue }
                let d = candidate.field.offset(Float(x),Float(y))
                let sx = 2*(Float(x)+d.x), sy = 2*(Float(y)+d.y)
                let ix = Int(floor(sx)), iy = Int(floor(sy)), fx = sx-Float(ix), fy = sy-Float(iy)
                if ix < 0 || iy < 0 || ix+2 >= ow || iy+2 >= oh { continue }
                let wx = SIMD3<Float>(1-fx,1,fx)/2, wy = SIMD3<Float>(1-fy,1,fy)/2
                let sample = BurstReconstructor.Observation(base:iy*ow+ix,wx:wx,wy:wy,value:source.values[y*w+x],weight:weight,phase:0)
                observations.append(sample)
                for ky in 0..<3 { for kx in 0..<3 {
                    let i = sample.base+ky*ow+kx, a = wx[kx]*wy[ky]
                    normalization[i] += weight*a
                    if weight > 0.25 && a > 0.02 { coverage[i] |= UInt16(1)<<f }
                } }
            } }
        }
        // Phase diversity in a textured part of the scene is not evidence of
        // recoverable detail in a flat neighboring patch. Require local contrast
        // above six native quantization steps on the registration plane before
        // allowing inverse reconstruction to amplify high-frequency residuals.
        var textured = [Bool](repeating:false,count:w*h)
        for y in 0..<h { for x in 0..<w {
            var low = Float.infinity, high = -Float.infinity
            for py in max(0,y-3)...min(h-1,y+3) { for px in max(0,x-3)...min(w-1,x+3) {
                let value = ref.values[py*w+px]
                low = min(low,value); high = max(high,value)
            } }
            textured[y*w+x] = high-low >= 6.0/64.0
        } }
        var support = [Float](repeating:0,count:ow*oh), phaseCount = 0
        for y in 0..<oh { for x in 0..<ow {
            let i = y*ow+x
            guard textured[(y/2)*w+x/2], coverage[i].nonzeroBitCount >= 3 else { continue }
            let rx = (Float(x)+0.5)/2-0.5, ry = (Float(y)+0.5)/2-0.5
            var phases: [SIMD2<Float>] = [], veto = false
            for (f,candidate) in selected.enumerated() {
                let p = candidate.field.sourcePoint(rx,ry)
                if p.x >= 4 && p.y >= 4 && p.x < Float(w-4) && p.y < Float(h-4) {
                    let mx = Int(p.x.rounded()), my = Int(p.y.rounded())
                    if candidate.mask[my*w+mx] < 0.1 { veto = true; break }
                }
                guard coverage[i] & (UInt16(1)<<f) != 0 else { continue }
                let d = candidate.field.offset(p.x,p.y)
                if phases.allSatisfy({phaseDistance($0,d) >= 0.18}) { phases.append(d) }
            }
            if veto || phases.count < 3 { continue }
            var area: Float = 0
            let origin = phases[0]
            let centered = phases.map { p -> SIMD2<Float> in let d = p-origin; return SIMD2(d.x-d.x.rounded(),d.y-d.y.rounded()) }
            for a in centered { for b in centered { area = max(area,abs(a.x*b.y-a.y*b.x)) } }
            if area > 0.04 { support[i] = 1; phaseCount = max(phaseCount,phases.count) }
        } }
        let feather = BurstPlane(width:ow,height:oh,values:support,time:0,sequence:0).blurred().blurred().values
        for i in support.indices { support[i] *= feather[i] }
        let solveStart = ProcessInfo.processInfo.systemUptime
        var values = support.contains{$0 > 0} ? solver.solveCPU(observations:observations,baseline:baseline,normalization:normalization,width:ow,height:oh) : baseline
        let solveSeconds = ProcessInfo.processInfo.systemUptime-solveStart
        for i in values.indices { values[i] = baseline[i]+support[i]*(values[i]-baseline[i]) }
        guard values.allSatisfy({$0.isFinite}) else { throw BurstError.invalidInput("Nonfinite reconstruction") }
        let localFraction = Float(selected.reduce(0){$0+$1.field.localCount})/Float(selected.reduce(0){$0+$1.field.offsets.count})
        let image = BurstResult(values:values,baseline:baseline,support:support,alignments:selected.map{$0.field.global},phaseCount:phaseCount,elapsed:Date().timeIntervalSince(started),backend:"CPU local snapshot",solveSeconds:solveSeconds)
        return SnapshotReconstruction(image:image,candidateCount:frames.count,selectedSequences:selected.map{frames[$0.index].sequence},locallyAlignedFraction:localFraction)
    }
}
