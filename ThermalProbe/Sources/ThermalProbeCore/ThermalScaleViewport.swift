import Foundation

/// Keeps the legend axis steady during interaction and reframes a compressed range
/// only after its endpoints settle. This never changes the temperature-to-color scale.
public struct ThermalScaleViewport {
    public private(set) var domain: ThermalScale?
    private var anchor: ThermalScale?
    private var settledSince: TimeInterval?
    private var lastAutomaticFit: TimeInterval?

    public init() {}

    public mutating func fit(_ scale: ThermalScale) {
        let padding = max(1, (scale.upper - scale.lower) * 0.25)
        domain = ThermalScale(minimum: scale.lower - padding, maximum: scale.upper + padding)
        anchor = nil
        settledSince = nil
    }

    /// Manual edge dragging opens more axis space without changing the selection.
    /// Callers rebase the gesture after expansion so subsequent motion is continuous.
    @discardableResult public mutating func expandForDrag(_ scale: ThermalScale, handle: ThermalScale.Handle,
                                                          direction: Double, now: TimeInterval) -> Bool {
        guard let domain else { return false }
        let extra = max(1, (domain.upper - domain.lower) * 0.5)
        var lower = domain.lower, upper = domain.upper
        if direction > 0, handle != .low, scale.upper >= upper - 1e-9, upper < 2000 {
            upper = min(2000, upper + extra)
        } else if direction < 0, handle != .high, scale.lower <= lower + 1e-9, lower > -1000 {
            lower = max(-1000, lower - extra)
        } else {
            return false
        }
        self.domain = ThermalScale(minimum: lower, maximum: upper)
        anchor = nil
        settledSince = nil
        // Do not immediately undo the deliberate expansion with automatic zoom.
        lastAutomaticFit = now
        return true
    }

    public mutating func update(_ scale: ThermalScale, interacting: Bool, now: TimeInterval) {
        guard !interacting else {
            anchor = nil
            settledSince = nil
            return
        }
        let canReframe = lastAutomaticFit.map { now - $0 >= 3 } ?? true
        guard let domain else {
            fit(scale)
            lastAutomaticFit = now
            return
        }
        if scale.lower < domain.lower || scale.upper > domain.upper {
            // Even a range leaving the axis waits out the cooldown. The labels
            // and color preview continue updating against the held axis.
            if canReframe {
                fit(scale)
                lastAutomaticFit = now
            }
            anchor = nil
            settledSince = nil
            return
        }
        let span = scale.upper - scale.lower
        guard span / (domain.upper - domain.lower) < 0.45 else {
            anchor = nil
            settledSince = nil
            return
        }
        // Allow ordinary live-scene drift, but compare with the initial candidate
        // so substantial continuing movement still postpones reframing.
        let tolerance = max(0.5, span * 0.3)
        guard let anchor, let settledSince,
              abs(scale.lower - anchor.lower) <= tolerance,
              abs(scale.upper - anchor.upper) <= tolerance else {
            self.anchor = scale
            self.settledSince = now
            return
        }
        if now - settledSince >= 0.25, canReframe {
            fit(scale)
            lastAutomaticFit = now
        }
    }
}
