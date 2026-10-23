import Foundation
import P2DriverTransport

public final class DriverKitCameraTransport: CameraTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var connection: UInt32 = 0
    public init() {}
    deinit { disconnect() }
    public func connect() throws {
        lock.lock(); defer { lock.unlock() }
        if connection != 0 { return }
        let status=P2TransportOpen(&connection)
        guard status == 0 else { throw CameraError.usb(status) }
    }
    public func disconnect() {
        lock.lock(); defer { lock.unlock() }
        P2TransportClose(connection); connection=0
    }
    public func readFrame() throws -> CameraFrame? {
        lock.lock(); defer { lock.unlock() }
        guard connection != 0 else { throw CameraError.disconnected }
        var bytes=Data(count:196608), stats=P2TransportFrameStats()
        let status=bytes.withUnsafeMutableBytes { P2TransportRead(connection,$0.bindMemory(to:UInt8.self).baseAddress,196608,&stats) }
        guard status == 0 else { throw CameraError.usb(status) }
        if stats.status == 0xe00002d8 { return nil }
        guard stats.status == 0 else { throw CameraError.camera(status:stats.status,mailbox:0) }
        guard stats.byteCount == 196608 else { throw CameraError.malformedResponse }
        return try CameraFrame(raw:bytes,sequence:stats.sequence,statistics:CameraStreamStatistics(captured:stats.captured,queueDrops:stats.dropped,transferErrors:stats.transferErrors,packetErrors:stats.packetErrors,malformedPackets:stats.malformed))
    }
    public func command(_ operation: UInt64, parameter: UInt64, value: UInt64, extra: UInt64, ticket: UInt64) throws -> CommandReply {
        lock.lock(); defer { lock.unlock() }
        guard connection != 0 else { throw CameraError.disconnected }
        var result=P2TransportCommandResult()
        let status=P2TransportCommand(connection,operation,parameter,value,extra,ticket,&result)
        guard status == 0 else { throw CameraError.usb(status) }
        let data=withUnsafeBytes(of:result.data) { Data($0.prefix(Int(result.length))) }
        return CommandReply(status:result.status,cameraStatus:result.cameraStatus,ticket:result.ticket,data:data)
    }
}
