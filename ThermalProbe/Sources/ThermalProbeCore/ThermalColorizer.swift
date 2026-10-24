import Foundation

/// The same palette/index arithmetic as the display reference, compiled with the core's
/// optimized image-processing code. Own the bytes in Data so CGDataProvider can retain
/// them without an intermediate [UInt8] allocation/copy or mutable shared-buffer lifetime.
public enum ThermalColorizer {
    private static let tables = Dictionary(uniqueKeysWithValues: ThermalPalette.allCases.map { ($0, $0.lookup) })

    public static func rgba(_ values: [Float], palette: ThermalPalette, scale: ThermalScale) -> Data {
        colorize(values, palette: palette, scale: scale)
    }
    public static func rgba(_ values: [Double], palette: ThermalPalette, scale: ThermalScale) -> Data {
        colorize(values, palette: palette, scale: scale)
    }
    private static func colorize<T: BinaryFloatingPoint>(_ values: [T], palette: ThermalPalette, scale: ThermalScale) -> Data {
        let lut = tables[palette] ?? palette.lookup
        var data = Data(count: values.count*4)
        data.withUnsafeMutableBytes { raw in
            let pixels = raw.bindMemory(to: UInt8.self)
            for i in values.indices {
                // Keep Double division and truncation: reciprocal multiplication or Float
                // arithmetic can move values across palette-bin boundaries.
                let color = lut[scale.index(for: Double(values[i]))]
                pixels[i*4] = UInt8((color >> 16) & 255)
                pixels[i*4+1] = UInt8((color >> 8) & 255)
                pixels[i*4+2] = UInt8(color & 255)
                pixels[i*4+3] = 255
            }
        }
        return data
    }
}
