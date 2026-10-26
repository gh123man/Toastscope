import Foundation

/// Display-only temporal averaging of flat, locally consistent sensor neighborhoods.
/// Stateless: callers supply the current bounded acquisition burst. Repeated sensor
/// planes are not independent evidence, even when their receipt times differ.
public enum BurstTemporalDenoiser {
    public static func displayValues(_ result: BurstResult, frames: [BurstPlane], noiseSigma: Float) -> [Float] {
        guard let reference = frames.last,
              let filtered = filter(frames, alignments: result.alignments, noiseSigma: noiseSigma) else { return result.values }
        let temporal = BurstPlane(width: reference.width, height: reference.height, values: filtered, time: 0, sequence: 0).doubled()
        guard result.values.count == temporal.count, result.support.count == temporal.count,
              result.baseline.count == temporal.count else { return result.values }
        return result.values.indices.map { i in
            result.values[i] + (1-result.support[i])*(temporal[i]-result.baseline[i])
        }
    }

    public static func filter(_ frames: [BurstPlane], alignments: [BurstAlignment], noiseSigma: Float) -> [Float]? {
        guard let reference = frames.last, (2...12).contains(frames.count),
              reference.width >= 5, reference.height >= 5,
              reference.width <= 256, reference.height <= 192,
              noiseSigma.isFinite, noiseSigma > 0, alignments.count == frames.count else { return nil }
        let w = reference.width, h = reference.height, count = w*h
        guard frames.allSatisfy({ $0.sequence >= 0 && $0.width == w && $0.height == h && $0.values.count == count && $0.values.allSatisfy(\.isFinite) }),
              zip(frames, frames.dropFirst()).allSatisfy({ a,b in
                  a.sequence < Int.max && b.sequence == a.sequence+1 && a.time.isFinite && b.time.isFinite && b.time > a.time && b.time-a.time <= 0.1
              }) else { return nil }
        let sigma = min(0.12, noiseSigma), limit = max(0.03125, 4*sigma)
        var sum = reference.values, weight = [Float](repeating: 1, count: count)
        var seen = [reference.values]
        // Short history limits temporal lag and work. Use already estimated motion;
        // never launch another registration or accept a known failed alignment.
        for index in stride(from: frames.count-2, through: max(0,frames.count-4), by: -1) {
            let source = frames[index], motion = alignments[index]
            guard motion.reason == "aligned" || motion.reason == "ambiguous or textureless alignment",
                  motion.dx.isFinite, motion.dy.isFinite,
                  !seen.contains(where: { $0 == source.values }) else { continue }
            seen.append(source.values)
            let dx = motion.reason == "aligned" ? motion.dx : 0
            let dy = motion.reason == "aligned" ? motion.dy : 0
            guard abs(dx) < 3.9, abs(dy) < 3.9 else { continue }
            var aligned = reference.values
            var accepted = [Bool](repeating: false, count: count)
            for y in 1..<h-1 { for x in 1..<w-1 {
                let sx = Float(x)-dx, sy = Float(y)-dy, i = y*w+x
                guard sx >= 1, sy >= 1, sx < Float(w-2), sy < Float(h-2) else { continue }
                aligned[i] = source.sample(sx,sy)
                accepted[i] = abs(aligned[i]-reference.values[i]) <= limit
            } }
            for y in 2..<h-2 { for x in 2..<w-2 {
                let i = y*w+x
                var low = reference.values[i], high = low, squared: Float = 0, valid = true
                for ky in -1...1 { for kx in -1...1 {
                    let j = (y+ky)*w+x+kx
                    valid = valid && accepted[j]
                    low = min(low,reference.values[j]); high = max(high,reference.values[j])
                    let d = aligned[j]-reference.values[j]; squared += d*d
                } }
                // Protect edges and thin hot/cold features; reject a whole footprint
                // at occlusions instead of letting individual matching pixels leak.
                if valid && high-low <= 6*sigma && squared/9 <= 4*sigma*sigma {
                    sum[i] += aligned[i]; weight[i] += 1
                }
            } }
        }
        return sum.indices.map { sum[$0]/weight[$0] }
    }
}
