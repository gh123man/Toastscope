import Foundation

/// Clockwise quarter turns from the camera's raw pixel grid.
/// Raw temperature coordinates never change; only their presentation does.
public enum ThermalOrientation: Int, CaseIterable, Sendable {
    case upright = 0, clockwise = 1, inverted = 2, counterclockwise = 3
    public func rotated(by offset: ThermalOrientation) -> ThermalOrientation {
        // Both enums are restricted to 0...3, so the result is always a valid case.
        ThermalOrientation(rawValue: (rawValue + offset.rawValue) % 4)!
    }
    public var swapsAxes: Bool { rawValue % 2 != 0 }
    public var aspectRatio: Double { swapsAxes ? 3.0 / 4.0 : 4.0 / 3.0 }
    public func displayPosition(_ pixel: ThermalPixel, mirrored: Bool = false) -> (x: Double, y: Double) {
        let x = (Double(pixel.x) + 0.5) / 256, y = (Double(pixel.y) + 0.5) / 192
        let position: (x: Double, y: Double)
        switch self {
        case .upright: position = (x, y)
        case .clockwise: position = (1-y, x)
        case .inverted: position = (1-x, 1-y)
        case .counterclockwise: position = (y, 1-x)
        }
        return (mirrored ? 1-position.x : position.x, position.y)
    }
    public func sensorPixel(x: Double, y: Double, mirrored: Bool = false) -> ThermalPixel {
        let x = mirrored ? 1-x : x
        switch self {
        case .upright: return ThermalPixel(normalizedX: x, normalizedY: y)
        case .clockwise: return ThermalPixel(normalizedX: y, normalizedY: 1-x)
        case .inverted: return ThermalPixel(normalizedX: 1-x, normalizedY: 1-y)
        case .counterclockwise: return ThermalPixel(normalizedX: 1-y, normalizedY: x)
        }
    }
}

/// Holds a marker while its pixel remains within 0.2°C of the true extreme.
/// Never averages coordinates across objects or changes measured temperatures.
public struct ThermalExtremaTracker: Sendable {
    private var coldIndex: Int?
    private var hotIndex: Int?
    public init() {}
    public mutating func update(_ values: [Double]) -> (cold: ThermalPixel, hot: ThermalPixel) {
        precondition(values.count == 256 * 192)
        var cold = 0, hot = 0
        for i in values.indices {
            if values[i] < values[cold] { cold = i }
            if values[i] > values[hot] { hot = i }
        }
        if let old = coldIndex, values[old] <= values[cold] + 0.2 { cold = old }
        if let old = hotIndex, values[old] >= values[hot] - 0.2 { hot = old }
        coldIndex = cold; hotIndex = hot
        func pixel(_ index: Int) -> ThermalPixel {
            ThermalPixel(normalizedX: (Double(index % 256) + 0.5)/256, normalizedY: (Double(index / 256) + 0.5)/192)
        }
        return (pixel(cold), pixel(hot))
    }
}
