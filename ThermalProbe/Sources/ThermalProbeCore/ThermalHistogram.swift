import Foundation

/// Distribution of the original sensor temperatures, independent of color-scale clipping.
public struct ThermalHistogram: Sendable {
    public let counts: [Int]
    public let lower: Double
    public let upper: Double
    public let peakCount: Int
    public let sampleCount: Int

    public init(frame: ThermalFrame) {
        let binCount = 48
        let span = max(0.5, frame.maximum - frame.minimum)
        let midpoint = (frame.minimum + frame.maximum) / 2
        lower = midpoint - span / 2
        upper = midpoint + span / 2
        var bins = [Int](repeating: 0, count: binCount)
        let multiplier = Double(binCount) / span
        for temperature in frame.celsius {
            // The inclusive upper endpoint belongs to the last bin.
            let index = max(0, min(binCount - 1, Int((temperature - lower) * multiplier)))
            bins[index] += 1
        }
        counts = bins
        peakCount = bins.max() ?? 0
        sampleCount = frame.celsius.count
    }
}
