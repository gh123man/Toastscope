import Foundation

/// Reusable camera API. No UIKit, SwiftUI, private API, or vendor binary dependency.
/// Commands are serialized separately from capture; camera errors are never ignored.
public final class P2Camera: @unchecked Sendable {
    private let lifecycle=NSLock()
    private var generation: UInt64 = 0
    private var primedFrame: CameraFrame?
    private let transport: any CameraTransport
    private let commands=DispatchQueue(label:"p2.camera.commands")
    public init(transport: any CameraTransport = DriverKitCameraTransport()) { self.transport=transport }
    public func connect() throws {
        lifecycle.lock(); defer { lifecycle.unlock() }
        generation &+= 1
        do { try transport.connect(); primedFrame = try transport.readFrame() }
        catch { primedFrame=nil; transport.disconnect(); throw error }
    }
    public func disconnect() { lifecycle.lock(); defer { lifecycle.unlock() }; generation &+= 1; primedFrame=nil; transport.disconnect() }
    public func readFrame() throws -> CameraFrame? { try readFrame(expected:nil) }
    private func readFrame(expected: UInt64?) throws -> CameraFrame? {
        lifecycle.lock(); defer { lifecycle.unlock() }
        if let expected, expected != generation { throw CameraError.disconnected }
        if let first=primedFrame { primedFrame=nil; return first }
        return try transport.readFrame()
    }
    private func currentGeneration() -> UInt64 { lifecycle.lock(); defer { lifecycle.unlock() }; return generation }
    private func sessionCommand(_ expected: UInt64, _ operation: UInt64, _ parameter: UInt64, _ value: UInt64, _ extra: UInt64, _ ticket: UInt64) throws -> CommandReply {
        lifecycle.lock(); defer { lifecycle.unlock() }
        guard generation == expected else { throw CameraError.disconnected }
        return try transport.command(operation,parameter:parameter,value:value,extra:extra,ticket:ticket)
    }
    /// One consumer per camera is recommended. Cancellation ends delivery; call
    /// disconnect to close the app's connection. Driver capture lasts while attached.
    public func frames() -> AsyncThrowingStream<CameraFrame, Error> {
        let session=currentGeneration()
        return AsyncThrowingStream(bufferingPolicy:.bufferingNewest(3)) { continuation in
            let task=Task.detached { [self] in
                do {
                    while !Task.isCancelled {
                        if let frame=try readFrame(expected:session) { continuation.yield(frame) }
                        else { try await Task.sleep(nanoseconds:5_000_000) }
                    }
                    continuation.finish()
                } catch is CancellationError { continuation.finish() }
                catch { continuation.finish(throwing:error) }
            }
            continuation.onTermination={ _ in task.cancel() }
        }
    }
    private func execute(_ operation: UInt64, _ parameter: UInt64 = 0, _ value: UInt64 = 0, _ extra: UInt64 = 0, expected: Int = 0) async throws -> Data {
        try Task.checkCancellation()
        let session=currentGeneration()
        return try await withCheckedThrowingContinuation { continuation in
            commands.async { [self] in
                do {
                    let deadline=ProcessInfo.processInfo.systemUptime+5.5
                    var reply=try sessionCommand(session,operation,parameter,value,extra,0)
                    let ticket=reply.ticket
                    guard ticket != 0 else { throw CameraError.malformedResponse }
                    while reply.status == 0xe00002d8 {
                        guard ProcessInfo.processInfo.systemUptime < deadline else { throw CameraError.commandTimedOut }
                        Thread.sleep(forTimeInterval:0.002)
                        reply=try sessionCommand(session,0,0,0,0,ticket)
                        guard reply.ticket == ticket else { throw CameraError.malformedResponse }
                    }
                    guard reply.status == 0 else { throw CameraError.camera(status:reply.status,mailbox:reply.cameraStatus) }
                    guard reply.data.count == expected else { throw CameraError.malformedResponse }
                    continuation.resume(returning:reply.data)
                } catch { continuation.resume(throwing:error) }
            }
        }
    }
    private func word(_ operation: UInt64, _ parameter: UInt64 = 0) async throws -> UInt16 {
        let b=try await execute(operation,parameter,expected:2)
        return UInt16(b[0])<<8 | UInt16(b[1])
    }
    public func deviceInformation(_ item: DeviceInfo) async throws -> Data {
        try await execute(1,UInt64(item.rawValue),expected:[8,8,8,26,4,50,48,16,4][Int(item.rawValue)])
    }
    public func palette(path: UInt8 = 0) async throws -> CameraPalette {
        let b=try await execute(2,UInt64(path),expected:1)
        guard let palette=CameraPalette(rawValue:b[0]) else { throw CameraError.unsupportedValue(UInt16(b[0])) }
        return palette
    }
    public func setPalette(_ palette: CameraPalette, path: UInt8 = 0) async throws { _ = try await execute(3,UInt64(path),UInt64(palette.rawValue)) }
    public func measurement(_ parameter: MeasurementParameter) async throws -> UInt16 { try await word(4,UInt64(parameter.rawValue)) }
    public func setMeasurement(_ parameter: MeasurementParameter, rawValue: UInt16) async throws { _ = try await execute(5,UInt64(parameter.rawValue),UInt64(rawValue)) }
    public func autoShutter(_ parameter: AutoShutterParameter) async throws -> UInt16 { try await word(6,UInt64(parameter.rawValue)) }
    public func setAutoShutter(_ parameter: AutoShutterParameter, value: UInt16) async throws { _ = try await execute(7,UInt64(parameter.rawValue),UInt64(value)) }
    public func image(_ parameter: ImageParameter) async throws -> UInt16 { try await word(8,UInt64(parameter.rawValue)) }
    public func setImage(_ parameter: ImageParameter, value: UInt16) async throws {
        guard CameraControlLimits.imageRange(parameter).contains(value) else {
            throw CameraError.invalidArgument("\(parameter) value \(value) is outside the supported range \(CameraControlLimits.imageRange(parameter))")
        }
        _ = try await execute(9,UInt64(parameter.rawValue),UInt64(value))
    }
    public func shutterState() async throws -> ShutterStatus {
        let b=try await execute(10,expected:2)
        guard b[0] <= 1 && b[1] <= 1 else { throw CameraError.malformedResponse }
        return ShutterStatus(controlFlag:b[0],positionFlag:b[1])
    }
    public func setShutterControl(enabled: Bool) async throws { _ = try await execute(11,enabled ? 1 : 0) }
    public func setShutter(closed: Bool) async throws { _ = try await execute(12,closed ? 1 : 0) }
    /// Runtime non-uniformity/B update; not a factory calibration write.
    public func calibrateShutter() async throws { _ = try await execute(13) }
    /// SDK and older P2 references disagree on this opcode; use the explicit variant.
    public func shutterReference(sdkVariant: Bool = false) async throws -> UInt16 { try await word(sdkVariant ? 28 : 14) }
    public func sensorReference() async throws -> UInt16 { try await word(15) }
    /// Experimental firmware measurements use raw units; use CameraFrame for
    /// verified Celsius measurements with known coordinates and frame association.
    public func firmwareMaximum() async throws -> UInt16 { try await word(16) }
    public func firmwareMinimum() async throws -> UInt16 { try await word(17) }
    public func firmwareExtrema() async throws -> Data { try await execute(18,expected:12) }
    public func firmwareTemperature(at point: CameraPoint) async throws -> UInt16 {
        let b=try await execute(19,point.packed,expected:2); return UInt16(b[0])<<8 | UInt16(b[1])
    }
    public func firmwareLine(from a: CameraPoint, to b: CameraPoint) async throws -> Data { try await execute(20,a.packed,b.packed,expected:14) }
    public func firmwareRectangle(from a: CameraPoint, to b: CameraPoint) async throws -> Data { try await execute(21,a.packed,b.packed,expected:14) }
    public func zoom(inwards: Bool, steps: UInt8 = 1, path: UInt8 = 0, center: CameraPoint? = nil) async throws {
        _ = try await execute(center == nil ? (inwards ? 22 : 23) : (inwards ? 24 : 25),UInt64(path),UInt64(steps),center?.packed ?? 0)
    }
    public func overexposure(_ parameter: OverexposureParameter) async throws -> UInt16 { try await word(26,UInt64(parameter.rawValue)) }
    public func setOverexposure(_ parameter: OverexposureParameter, value: UInt16) async throws {
        _ = try await execute(27,UInt64(parameter.rawValue),UInt64(value))
        let actual = try await overexposure(parameter)
        guard actual == value else {
            throw CameraError.invalidArgument("Camera acknowledged overexposure \(parameter)=\(value), but readback is \(actual)")
        }
    }
    public func gain() async throws -> CameraGain {
        let raw=try await measurement(.gain)
        guard let gain=CameraGain(rawValue:raw) else { throw CameraError.unsupportedValue(raw) }; return gain
    }
    public func setGain(_ gain: CameraGain) async throws { try await setMeasurement(.gain,rawValue:gain.rawValue) }
    public func emissivity() async throws -> Double { Double(try await measurement(.emissivity))/128 }
    public func setEmissivity(_ value: Double) async throws { try await setMeasurement(.emissivity,rawValue:scaled(value,scale:128,range:(1.0/128)...1)) }
    public func transmittance() async throws -> Double { Double(try await measurement(.transmittance))/128 }
    public func setTransmittance(_ value: Double) async throws { try await setMeasurement(.transmittance,rawValue:scaled(value,scale:128,range:(1.0/128)...1)) }
    public func reflectedCelsius() async throws -> Double { Double(try await measurement(.reflectedTemperature))-273.15 }
    public func atmosphericCelsius() async throws -> Double { Double(try await measurement(.atmosphericTemperature))-273.15 }
    public func setReflectedCelsius(_ value: Double) async throws { try await setMeasurement(.reflectedTemperature,rawValue:scaled(value+273.15,scale:1,range:230...900)) }
    public func setAtmosphericCelsius(_ value: Double) async throws { try await setMeasurement(.atmosphericTemperature,rawValue:scaled(value+273.15,scale:1,range:230...900)) }
    /// Explicit encoding required because published P2 and Falcon references disagree.
    public func distanceMetres(encoding: DistanceEncoding) async throws -> Double { Double(try await measurement(.distance))/encoding.rawValue }
    public func setDistanceMetres(_ value: Double, encoding: DistanceEncoding) async throws { try await setMeasurement(.distance,rawValue:scaled(value,scale:encoding.rawValue,range:0...200)) }
    private func scaled(_ value: Double, scale: Double, range: ClosedRange<Double>) throws -> UInt16 {
        guard value.isFinite, range.contains(value) else { throw CameraError.invalidArgument("Value outside supported range") }
        return UInt16((value*scale).rounded())
    }
}
