import UIKit
import ThermalProbeCore

/// Clean PNG exports have colors but no radiometric data. Keep the original
/// for display and use its Spectrum colors to drive the demo UI only.
struct SampleScene {
    let image: UIImage
    let frame: ThermalFrame

    init() throws {
        let width = ThermalFrame.width, height = ThermalFrame.height
        guard let image = UIImage(named: "Thermal-clean"), let source = image.cgImage,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
        else { throw CaptureFileError.invalidCapture }
        self.image = image
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))

        let colors = ThermalPalette.spectrum.lookup
        var cache = [UInt32: UInt16]()
        var data = Data(count: 196608)
        for i in 0..<(width * height) {
            let r = Int(pixels[4*i]), g = Int(pixels[4*i+1]), b = Int(pixels[4*i+2])
            let rgb = UInt32(r << 16 | g << 8 | b)
            if cache[rgb] == nil {
                var best = Int.max, index = 0
                for (j, color) in colors.enumerated() {
                    let dr = Int(color >> 16) - r
                    let dg = Int((color >> 8) & 255) - g
                    let db = Int(color & 255) - b
                    let distance = dr*dr + dg*dg + db*db
                    if distance < best { best = distance; index = j }
                }
                // Illustrative scale only. The original limits cannot be recovered.
                let degrees = 20 + Double(index)
                cache[rgb] = UInt16(((degrees + 273.15) * 64).rounded())
            }
            let raw = cache[rgb]!
            data[98304 + 2*i] = UInt8(truncatingIfNeeded: raw)
            data[98305 + 2*i] = UInt8(raw >> 8)
        }
        frame = try ThermalFrame(yuyv: data, receivedAt: Date(timeIntervalSince1970: 1_767_260_460))
    }
}
