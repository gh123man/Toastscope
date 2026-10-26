import Foundation

/// Bounded cubic display interpolation, not additional measured thermal detail.
/// Operates on scalar temperatures before palette mapping to avoid color fringes.
public enum ThermalDisplayResampler {
    public static func doubled(_ values: [Float], width: Int, height: Int) -> [Float]? {
        guard (2...512).contains(width), (2...384).contains(height),
              values.count == width*height, values.allSatisfy(\.isFinite) else { return nil }
        @inline(__always) func cubic(_ a: Float, _ b: Float, _ c: Float, _ d: Float, _ t: Float) -> Float {
            let delta = c-b
            // Minmod-limited Hermite slopes preserve monotonicity and forbid halos.
            func slope(_ u: Float, _ v: Float) -> Float {
                u*v <= 0 ? 0 : (u > 0 ? min(u,v) : max(u,v))
            }
            let m0 = slope(b-a,delta), m1 = slope(delta,d-c)
            let t2 = t*t, t3 = t2*t
            let value = (2*t3-3*t2+1)*b + (t3-2*t2+t)*m0 + (-2*t3+3*t2)*c + (t3-t2)*m1
            return min(max(b,c),max(min(b,c),value))
        }
        let ow = width*2
        var horizontal = [Float](repeating: 0, count: ow*height)
        for y in 0..<height { for x in 0..<ow {
            let position = (Float(x)+0.5)/2-0.5, base = Int(floor(position)), t = position-Float(base)
            func v(_ offset: Int) -> Float { values[y*width+min(width-1,max(0,base+offset))] }
            horizontal[y*ow+x] = cubic(v(-1),v(0),v(1),v(2),t)
        } }
        var output = [Float](repeating: 0, count: ow*height*2)
        for y in 0..<height*2 {
            let position = (Float(y)+0.5)/2-0.5, base = Int(floor(position)), t = position-Float(base)
            for x in 0..<ow {
                func v(_ offset: Int) -> Float { horizontal[min(height-1,max(0,base+offset))*ow+x] }
                output[y*ow+x] = cubic(v(-1),v(0),v(1),v(2),t)
            }
        }
        return output
    }
}
