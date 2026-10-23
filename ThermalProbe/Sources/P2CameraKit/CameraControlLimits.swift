import Foundation

/// Limits confirmed on the development P2 Pro. Related-family SDK ranges are
/// not proof that this camera accepts every value (DDE advertises 0...6 there).
public enum CameraControlLimits {
    public static func imageRange(_ parameter: ImageParameter) -> ClosedRange<UInt16> {
        switch parameter {
        case .temporalNoiseReduction, .spatialNoiseReduction: return 0...3
        case .detailEnhancement: return 0...4
        case .automaticGainMode: return 0...5
        case .maximumGain: return 0...127
        case .automaticGainEnabled: return 0...1
        case .mirrorFlip: return 0...3
        default: return 0...255
        }
    }
}
