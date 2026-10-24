import Foundation

/// Distribution of the original sensor temperatures, independent of color-scale clipping.
public struct ThermalHistogram: Sendable {
    public let counts: [Int]
    public let lower: Double
    public let upper: Double
    public let peakCount: Int
    public let sampleCount: Int
    public let minimum: Double
    public let maximum: Double
    public let average: Double
    public var temperatureDifference: Double { maximum - minimum }
    public var averagePosition: Double {
        temperatureDifference > 0 ? max(0, min(1, (average - minimum) / temperatureDifference)) : 0.5
    }

    public init(frame: ThermalFrame) {
        let binCount = 48
        let span = max(0.5, frame.maximum - frame.minimum)
        let midpoint = (frame.minimum + frame.maximum) / 2
        lower = midpoint - span / 2
        upper = midpoint + span / 2
        var bins = [Int](repeating: 0, count: binCount)
        var total = 0.0
        let multiplier = Double(binCount) / span
        for temperature in frame.celsius {
            total += temperature
            // The inclusive upper endpoint belongs to the last bin.
            let index = max(0, min(binCount - 1, Int((temperature - lower) * multiplier)))
            bins[index] += 1
        }
        counts = bins
        peakCount = bins.max() ?? 0
        sampleCount = frame.celsius.count
        minimum = frame.minimum
        maximum = frame.maximum
        average = total / Double(frame.celsius.count)
    }
}
