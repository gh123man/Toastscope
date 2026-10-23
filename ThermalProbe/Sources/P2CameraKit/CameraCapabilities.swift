import Foundation

public enum CameraCapability: Hashable, Sendable {
    case information(DeviceInfo), palette, measurement(MeasurementParameter)
    case automaticShutter(AutoShutterParameter), image(ImageParameter), overexposure(OverexposureParameter)
    case shutterState, shutterReference, sensorReference, firmwareMaximum, firmwareMinimum, firmwareExtrema
}
public enum CameraCapabilityStatus: Sendable {
    /// A getter completed with the expected response shape. Does not prove its setter or physical effect.
    case readable
    case unavailable(CameraError)
}
public extension P2Camera {
    /// Explicit, read-only discovery for the currently connected firmware. Does not
    /// infer support for setters, zoom, calibration or alternate stream modes.
    func probeCapabilities() async -> [CameraCapability: CameraCapabilityStatus] {
        var result: [CameraCapability: CameraCapabilityStatus] = [:]
        func probe(_ capability: CameraCapability, _ read: () async throws -> Void) async {
            do { try await read(); result[capability] = .readable }
            catch let error as CameraError { result[capability] = .unavailable(error) }
            catch { result[capability] = .unavailable(.malformedResponse) }
        }
        for item in DeviceInfo.allCases { await probe(.information(item)) { _ = try await deviceInformation(item) } }
        await probe(.palette) { _ = try await palette() }
        for p in MeasurementParameter.allCases { await probe(.measurement(p)) { _ = try await measurement(p) } }
        for p in AutoShutterParameter.allCases { await probe(.automaticShutter(p)) { _ = try await autoShutter(p) } }
        for p in ImageParameter.allCases { await probe(.image(p)) { _ = try await image(p) } }
        for p in OverexposureParameter.allCases { await probe(.overexposure(p)) { _ = try await overexposure(p) } }
        await probe(.shutterState) { _ = try await shutterState() }
        await probe(.shutterReference) { _ = try await shutterReference() }
        await probe(.sensorReference) { _ = try await sensorReference() }
        await probe(.firmwareMaximum) { _ = try await firmwareMaximum() }
        await probe(.firmwareMinimum) { _ = try await firmwareMinimum() }
        await probe(.firmwareExtrema) { _ = try await firmwareExtrema() }
        return result
    }
}
public struct ShutterStatus: Sendable {
    public let controlFlag: UInt8
    /// Preserve the firmware byte; open/closed polarity has not been physically verified.
    public let positionFlag: UInt8
}
