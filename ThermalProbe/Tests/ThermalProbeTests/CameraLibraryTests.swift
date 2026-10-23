import XCTest
@testable import P2CameraKit

private final class MockCameraTransport: CameraTransport, @unchecked Sendable {
    var replies: [CommandReply] = []
    var calls: [(UInt64,UInt64,UInt64,UInt64,UInt64)] = []
    func connect() throws {}
    func disconnect() {}
    func readFrame() throws -> CameraFrame? { nil }
    func command(_ op: UInt64, parameter: UInt64, value: UInt64, extra: UInt64, ticket: UInt64) throws -> CommandReply {
        calls.append((op,parameter,value,extra,ticket))
        guard !replies.isEmpty else { throw CameraError.disconnected }
        return replies.removeFirst()
    }
}
final class CameraLibraryTests: XCTestCase, @unchecked Sendable {
    func testBusyPollAndBigEndianRead() async throws {
        let mock=MockCameraTransport()
        mock.replies=[.init(status:0xe00002d8,cameraStatus:1,ticket:42,data:Data()),.init(status:0,cameraStatus:0,ticket:42,data:Data([1,44]))]
        let camera=P2Camera(transport:mock)
        let value=try await camera.measurement(.atmosphericTemperature)
        XCTAssertEqual(value,300); XCTAssertEqual(mock.calls.count,2)
        XCTAssertEqual(mock.calls[0].0,4); XCTAssertEqual(mock.calls[0].1,2)
        XCTAssertEqual(mock.calls[1].0,0); XCTAssertEqual(mock.calls[1].4,42)
    }
    func testErrorAndShortReadPropagate() async throws {
        let mock=MockCameraTransport(); let camera=P2Camera(transport:mock)
        mock.replies=[.init(status:0xe00002bc,cameraStatus:4,ticket:1,data:Data())]
        do { _ = try await camera.measurement(.gain); XCTFail() }
        catch { XCTAssertEqual(error as? CameraError,.camera(status:0xe00002bc,mailbox:4)) }
        mock.replies=[.init(status:0,cameraStatus:0,ticket:2,data:Data([0]))]
        do { _ = try await camera.measurement(.gain); XCTFail() }
        catch { XCTAssertEqual(error as? CameraError,.malformedResponse) }
    }
    func testWrongTicketRejected() async throws {
        let mock=MockCameraTransport(); let camera=P2Camera(transport:mock)
        mock.replies=[.init(status:0xe00002d8,cameraStatus:0,ticket:1,data:Data()),.init(status:0,cameraStatus:0,ticket:2,data:Data([1]))]
        do { _ = try await camera.palette(); XCTFail() }
        catch { XCTAssertEqual(error as? CameraError,.malformedResponse) }
    }
    func testValidationAndQuantization() async throws {
        let mock=MockCameraTransport(); let camera=P2Camera(transport:mock)
        do { try await camera.setEmissivity(.nan); XCTFail() } catch {}
        do { try await camera.setTransmittance(0); XCTFail() } catch {}
        XCTAssertEqual(mock.calls.count,0)
        mock.replies=[.init(status:0,cameraStatus:0,ticket:1,data:Data())]
        try await camera.setEmissivity(0.95)
        XCTAssertEqual(mock.calls.first?.2,122)
        XCTAssertThrowsError(try CameraPoint(x:256,y:0))
    }
    func testVerifiedImageRangesRejectInvalidValuesBeforeUSB() async throws {
        let mock = MockCameraTransport(); let camera = P2Camera(transport: mock)
        mock.replies = [.init(status: 0, cameraStatus: 0, ticket: 1, data: Data()),
                        .init(status: 0, cameraStatus: 0, ticket: 2, data: Data())]
        try await camera.setImage(.detailEnhancement, value: 4)
        try await camera.setImage(.maximumGain, value: 127)
        let invalid: [(ImageParameter, UInt16)] = [(.detailEnhancement,5), (.detailEnhancement,6), (.maximumGain,128), (.maximumGain,255)]
        for (parameter, value) in invalid {
            do { try await camera.setImage(parameter, value: value); XCTFail("Unverified SDK value must not reach USB") }
            catch { guard case CameraError.invalidArgument = error else { return XCTFail("Wrong error: \(error)") } }
        }
        XCTAssertEqual(mock.calls.count, 2)
        XCTAssertEqual(mock.calls[0].2, 4)
        XCTAssertEqual(mock.calls[1].2, 127)
    }
    func testIgnoredOverexposureWriteIsNotReportedAsSuccess() async throws {
        let mock = MockCameraTransport(); let camera = P2Camera(transport: mock)
        mock.replies = [.init(status: 0, cameraStatus: 0, ticket: 1, data: Data()),
                        .init(status: 0, cameraStatus: 0, ticket: 2, data: Data([0,0]))]
        do { try await camera.setOverexposure(.enabled, value: 1); XCTFail("Acknowledgment alone is not success") }
        catch { guard case CameraError.invalidArgument = error else { return XCTFail("Wrong error: \(error)") } }
        XCTAssertEqual(mock.calls.map { $0.0 }, [27,26])
    }
    func testStartupSentinelIsNotTemperature() throws {
        var raw=Data(count:196608)
        for i in stride(from:98305,to:196608,by:2) { raw[i]=128 }
        let frame=try CameraFrame(raw:raw,sequence:1,statistics:.init(captured:1,queueDrops:0,transferErrors:0,packetErrors:0,malformedPackets:0))
        XCTAssertFalse(frame.hasValidRadiometry)
        XCTAssertEqual(frame.raw,raw)
        XCTAssertThrowsError(try frame.temperatures()) { XCTAssertEqual($0 as? CameraError,.sensorNotReady) }
        XCTAssertThrowsError(try frame.temperature(at:CameraPoint(x:128,y:96)))
    }
    func testFrameMeasurementsAndRawPreservation() throws {
        var bytes=Data(count:196608)
        for i in 0..<49152 { let raw=UInt16(19000+i%256); bytes[98304+i*2]=UInt8(raw & 255); bytes[98305+i*2]=UInt8(raw>>8) }
        let frame=try CameraFrame(raw:bytes,sequence:10,statistics:.init(captured:10,queueDrops:0,transferErrors:0,packetErrors:0,malformedPackets:0))
        XCTAssertEqual(frame.raw,bytes); XCTAssertEqual(frame.previewYUYV.count,98304)
        let a=try CameraPoint(x:0,y:0), b=try CameraPoint(x:2,y:2)
        let rect=try frame.statistics(from:a,to:b), line=try frame.statistics(from:a,to:b,line:true)
        XCTAssertEqual(rect.average,Double(19001)/64-273.15,accuracy:1e-8)
        XCTAssertEqual(rect.average,line.average,accuracy:1e-8)
        XCTAssertEqual(rect.minimumPoint,a)
        XCTAssertThrowsError(try frame.statistics(from:b,to:a))
        XCTAssertThrowsError(try CameraFrame(raw:Data(),sequence:0,statistics:frame.statistics))
    }
}
