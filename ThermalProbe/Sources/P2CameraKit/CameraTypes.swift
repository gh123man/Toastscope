import Foundation
import ThermalProbeCore

public enum CameraError: Error, Equatable, Sendable {
    case disconnected, sensorNotReady, invalidArgument(String), malformedResponse, commandTimedOut, unsupportedValue(UInt16)
    case usb(UInt32), camera(status: UInt32, mailbox: UInt32)
}
public enum CameraPalette: UInt8, CaseIterable, Sendable {
    case whiteHot = 1, ironRed = 3, rainbow1, rainbow2, rainbow3, redHot, hotRed, rainbow4, rainbow5, blackHot
}
public enum DeviceInfo: UInt16, CaseIterable, Sendable {
    case chipID, firmwareDate, qualification, infraredSensor, project, firmwareVersion, partNumber, serialNumber, sensorID
}
public enum MeasurementParameter: UInt16, CaseIterable, Sendable {
    case distance, reflectedTemperature, atmosphericTemperature, emissivity, transmittance, gain
}
public enum ImageParameter: UInt16, CaseIterable, Sendable {
    case temporalNoiseReduction, spatialNoiseReduction, detailEnhancement, brightness, contrast, automaticGainMode, maximumGain, brightnessOffset, automaticGainEnabled, mirrorFlip
}
public enum AutoShutterParameter: UInt16, CaseIterable, Sendable {
    case enabled = 0, minimumInterval = 1, maximumInterval = 2, temperatureThreshold = 4, protectionEnabled = 5, minimumManualInterval = 6, highGainProtectionThreshold = 7, lowGainProtectionThreshold = 8, firstStartupDelay = 9, secondStartupDelay = 10, firstGainChangeDelay = 11, secondGainChangeDelay = 12
}
public enum OverexposureParameter: UInt16, CaseIterable, Sendable {
    case enabled, pixelThreshold, pixelCountThreshold, closeDelay
}
public enum CameraGain: UInt16, Sendable { case low = 0, high = 1 }
public enum DistanceEncoding: Double, Sendable { case falcon128 = 128, legacyP2Pro = 163.835 }
public struct CameraPoint: Equatable, Sendable {
    public let x: Int, y: Int
    /// Library coordinates are zero-based. The wire codec converts to one-based.
    public init(x: Int, y: Int) throws {
        guard (0..<256).contains(x), (0..<192).contains(y) else { throw CameraError.invalidArgument("Pixel outside 256×192") }
        self.x=x; self.y=y
    }
    var packed: UInt64 { UInt64((x+1)<<16 | (y+1)) }
}
public struct TemperatureStatistics: Sendable {
    public let minimum: Double, maximum: Double, average: Double
    public let minimumPoint: CameraPoint, maximumPoint: CameraPoint
}
public struct CameraStreamStatistics: Sendable {
    public let captured, queueDrops, transferErrors: UInt64
    public let packetErrors, malformedPackets: UInt32
    public init(captured: UInt64, queueDrops: UInt64, transferErrors: UInt64, packetErrors: UInt32, malformedPackets: UInt32) {
        self.captured=captured; self.queueDrops=queueDrops; self.transferErrors=transferErrors; self.packetErrors=packetErrors; self.malformedPackets=malformedPackets
    }
}
public struct CameraFrame: Sendable {
    public let raw: Data
    public let sequence: UInt64
    public let receivedAt: TimeInterval
    public let statistics: CameraStreamStatistics
    public var previewYUYV: Data { raw.prefix(98304) }
    /// The tested camera emits an all-0x8000 radiometric plane during startup.
    /// Preserve that raw frame, but never report its 238.85 °C sentinel as a measurement.
    public var hasValidRadiometry: Bool {
        raw.withUnsafeBytes { buffer in
            let b=buffer.bindMemory(to:UInt8.self)
            for i in stride(from:98304,to:196608,by:2) { if b[i] != 0 || b[i+1] != 128 { return true } }
            return false
        }
    }
    public func temperatures() throws -> ThermalFrame {
        guard hasValidRadiometry else { throw CameraError.sensorNotReady }
        return try ThermalFrame(yuyv: raw)
    }
    public init(raw: Data, sequence: UInt64, statistics: CameraStreamStatistics) throws {
        guard raw.count == 196608 else { throw CameraError.malformedResponse }
        self.raw=raw; self.sequence=sequence; self.statistics=statistics; receivedAt=ProcessInfo.processInfo.systemUptime
    }
    public func temperature(at point: CameraPoint) throws -> Double {
        guard hasValidRadiometry else { throw CameraError.sensorNotReady }
        let offset = 98304 + (point.y * 256 + point.x)*2
        return Double(UInt16(raw[offset]) | UInt16(raw[offset+1])<<8)/64 - 273.15
    }
    public func statistics(from start: CameraPoint, to end: CameraPoint, line: Bool = false) throws -> TemperatureStatistics {
        var points: [CameraPoint] = []
        if line {
            var x=start.x, y=start.y
            let dx=abs(end.x-x), dy = -abs(end.y-y), sx=x < end.x ? 1 : -1, sy=y < end.y ? 1 : -1
            var error=dx+dy
            while true {
                points.append(try CameraPoint(x:x,y:y)); if x == end.x && y == end.y { break }
                let twice=2*error
                if twice >= dy { error += dy; x += sx }; if twice <= dx { error += dx; y += sy }
            }
        } else {
            guard start.x <= end.x, start.y <= end.y else { throw CameraError.invalidArgument("Reversed rectangle") }
            for y in start.y...end.y { for x in start.x...end.x { points.append(try CameraPoint(x:x,y:y)) } }
        }
        let values=try points.map { try temperature(at:$0) }
        let minIndex=values.indices.min { values[$0]<values[$1] }!, maxIndex=values.indices.max { values[$0]<values[$1] }!
        return TemperatureStatistics(minimum:values[minIndex],maximum:values[maxIndex],average:values.reduce(0,+)/Double(values.count),minimumPoint:points[minIndex],maximumPoint:points[maxIndex])
    }
}
public struct CommandReply: Sendable {
    public let status, cameraStatus: UInt32
    public let ticket: UInt64
    public let data: Data
    public init(status: UInt32, cameraStatus: UInt32, ticket: UInt64, data: Data) { self.status=status; self.cameraStatus=cameraStatus; self.ticket=ticket; self.data=data }
}
public protocol CameraTransport: AnyObject, Sendable {
    func connect() throws
    func disconnect()
    func readFrame() throws -> CameraFrame?
    func command(_ operation: UInt64, parameter: UInt64, value: UInt64, extra: UInt64, ticket: UInt64) throws -> CommandReply
}
