import Foundation
import ThermalProbeCore

/// A synthetic cup of coffee. Generate temperatures, leaving color, scale,
/// measurements and the histogram to the same code used for camera frames.
enum CoffeeScene {
    static func frame() throws -> ThermalFrame {
        var data = Data(count: 196608)
        for y in 0..<192 {
            for x in 0..<256 {
                let degrees = temperature(Double(x), Double(y))
                let raw = UInt16(((degrees + 273.15) * 64).rounded())
                let offset = 98304 + (y * 256 + x) * 2
                data[offset] = UInt8(truncatingIfNeeded: raw)
                data[offset + 1] = UInt8(raw >> 8)
            }
        }
        return try ThermalFrame(yuyv: data, receivedAt: Date(timeIntervalSince1970: 1_767_260_460))
    }

    private static func temperature(_ x: Double, _ y: Double) -> Double {
        let u = x - 115, v = y - 95
        let r = hypot(u, v)
        let grain = sin(0.7*x + 0.12*y) * cos(0.27*y - 0.36*x) + 0.4*sin(x*13 + y*31)
        let wood = y + 0.31*x + 2*sin(x/37) + 0.6*sin(y/3 + x/12)
        var t = 22 + 1.2*sin(wood/4) + 0.5*cos(wood*1.7) + 0.6*sin(wood/11)
        t += 3*sin(x/61) - 4*exp(-pow(hypot(x-228, y-144)/32, 2))

        // Saucer, warm contact ring and the cup's shadow.
        let dish = hypot(u, v - 9)
        if dish < 83 {
            t = 26 + 12*exp(-pow(dish/60, 2)) + 2*sin(dish/4)
            t += 4*exp(-pow((dish-80)/2, 2)) - 0.028*u
        }
        let base = hypot(u, v - 13)
        if base < 55 { t = 41 + 9*cos((base-46)/6) - v/18 }

        // Tilt the handle toward four o'clock.
        let a = 0.87*u + 0.49*v, b = 0.87*v - 0.49*u
        let handle = hypot((a-62)/22, b/14)
        if abs(handle-1) < 0.35 {
            t = 49 - (a-45)*0.47 + 3*cos((handle-1)*8)
        }

        // Ceramic lip, inside wall, crema and a cooler heart of milk foam.
        if r < 57 { t = 50 + 5*cos((r-54)*0.73) + 2*sin(u/19) }
        let liquid = hypot(u, v - 3)
        if liquid < 49 {
            let swirl = atan2(v-3, u) + liquid/5
            t = 65 - 0.003*liquid*liquid + sin(swirl) + 0.5*cos(3*swirl)
            t -= 4*exp(-pow((liquid-46)/1.5, 2))
            let h = (0.95*u - 0.31*v)/27, k = (-0.31*u - 0.95*v)/27
            if pow(h*h + k*k - 0.73, 3) < h*h*k*k*k {
                t = 51 + 4*cos(12*h + sin(9*k)) + 3*sin(13*k + 6*abs(h))
            }
        }
        return t + grain*0.55
    }
}
