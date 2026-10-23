import Foundation

/// Display-only automatic gain control. Includes all frame extrema without clipping:
/// expand immediately, contract exponentially, and never squeeze below minimumSpan.
public struct ThermalAutoScale: Sendable {
    private var previous: ThermalScale?
    private var lastTime: Double?
    public init() {}

    public static func target(minimum: Double, maximum: Double, minimumSpan: Double = 3) -> ThermalScale {
        let span = max(0.5, minimumSpan.isFinite ? minimumSpan : 3, maximum - minimum)
        let center = (minimum + maximum) / 2
        return ThermalScale(minimum: center - span / 2, maximum: center + span / 2)
    }

    /// timestamp is monotonic seconds, so behavior is independent of rendering frame rate.
    /// A locked scale is returned exactly and seeds a smooth transition when unlocked.
    public mutating func update(minimum: Double, maximum: Double, timestamp: Double,
                                minimumSpan: Double = 3, smoothing: Double = 1.2,
                                locked: ThermalScale? = nil) -> ThermalScale {
        let target = Self.target(minimum: minimum, maximum: maximum, minimumSpan: minimumSpan)
        var next = locked ?? target
        if locked == nil, let previous, let lastTime, smoothing.isFinite, smoothing > 0 {
            let alpha = 1 - exp(-max(0, timestamp - lastTime) / smoothing)
            let lower = target.lower < previous.lower ? target.lower : previous.lower + (target.lower - previous.lower) * alpha
            let upper = target.upper > previous.upper ? target.upper : previous.upper + (target.upper - previous.upper) * alpha
            next = ThermalScale(minimum: lower, maximum: upper)
        }
        previous = next
        lastTime = max(lastTime ?? timestamp, timestamp)
        return next
    }
}
