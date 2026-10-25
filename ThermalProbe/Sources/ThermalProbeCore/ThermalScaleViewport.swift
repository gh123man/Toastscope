import Foundation

/// Keeps the legend axis steady during interaction and reframes a compressed range
/// only after its endpoints settle. This never changes the temperature-to-color scale.
public struct ThermalScaleViewport {
    public private(set) var domain: ThermalScale?
    private var anchor: ThermalScale?
    private var settledSince: TimeInterval?

    public init() {}

    public mutating func fit(_ scale: ThermalScale) {
        let padding = max(1, (scale.upper - scale.lower) * 0.25)
        domain = ThermalScale(minimum: scale.lower - padding, maximum: scale.upper + padding)
        anchor = nil
        settledSince = nil
    }

    public mutating func update(_ scale: ThermalScale, interacting: Bool, now: TimeInterval) {
        guard !interacting else {
            anchor = nil
            settledSince = nil
            return
        }
        guard let domain, scale.lower >= domain.lower, scale.upper <= domain.upper else {
            fit(scale)
            return
        }
        let span = scale.upper - scale.lower
        guard span / (domain.upper - domain.lower) < 0.3 else {
            anchor = nil
            settledSince = nil
            return
        }
        // Compare with the initial candidate, not the previous frame: slow drift
        // must not masquerade as a stationary range. Small sensor noise is allowed.
        let tolerance = max(0.1, span * 0.05)
        guard let anchor, let settledSince,
              abs(scale.lower - anchor.lower) <= tolerance,
              abs(scale.upper - anchor.upper) <= tolerance else {
            self.anchor = scale
            self.settledSince = now
            return
        }
        if now - settledSince >= 1.5 { fit(scale) }
    }
}
