import Foundation

/// Display palettes operate on radiometry, independently of the camera's video palette.
public enum ThermalPalette: String, CaseIterable, Sendable {
    case iron = "Iron", spectrum = "Spectrum", amber = "Amber", arctic = "Arctic", whiteHot = "White hot", blackHot = "Black hot"
    public var stops: [UInt32] {
        switch self {
        case .iron: return [0x080f2b, 0x24365e, 0xbd3559, 0xeb5444, 0xffb64c, 0xfff5d1]
        case .amber: return [0x090a0e, 0x54301b, 0xbc692c, 0xffbf67, 0xfff6d9]
        case .arctic: return [0x070b24, 0x224187, 0x118eaa, 0x66d5c5, 0xf0fff0]
        case .spectrum: return [0x261263, 0x2655ba, 0x22b5cd, 0x70ce65, 0xf7df54, 0xef683e, 0xffffff]
        case .whiteHot: return [0x000000, 0xffffff]
        case .blackHot: return [0xffffff, 0x000000]
        }
    }
    public var lookup: [UInt32] {
        let colors = stops
        return (0..<256).map { i in
            let position = Double(i) / 255 * Double(colors.count - 1)
            let lower = min(Int(position), colors.count - 2), mix = position - Double(lower)
            var color: UInt32 = 0
            for shift in [16, 8, 0] {
                let a = Double((colors[lower] >> shift) & 255), b = Double((colors[lower+1] >> shift) & 255)
                color |= UInt32((a + (b-a)*mix).rounded()) << shift
            }
            return color
        }
    }
}
public struct ThermalScale: Equatable, Sendable {
    public let lower: Double, upper: Double
    public init(minimum: Double, maximum: Double) {
        lower = minimum; upper = max(minimum + 0.5, maximum)
    }
    public func index(for celsius: Double) -> Int {
        max(0, min(255, Int((celsius - lower) / (upper - lower) * 255)))
    }
}
public struct ThermalPixel: Equatable, Sendable {
    public let x: Int, y: Int
    /// Coordinates relative to the image itself, after aspect fitting/letterboxing.
    public init(normalizedX: Double, normalizedY: Double) {
        x = max(0, min(255, Int(max(0, min(1, normalizedX.isFinite ? normalizedX : 0.5)) * 256)))
        y = max(0, min(191, Int(max(0, min(1, normalizedY.isFinite ? normalizedY : 0.5)) * 192)))
    }
    public var index: Int { y * 256 + x }
}
