import XCTest
@testable import ThermalProbeCore

final class ThermalVideoTests: XCTestCase {
    private func fixture() throws -> (ThermalFrame, CapturePresentation) {
        var bytes = Data(repeating: 77, count: 196608)
        for index in 0..<49152 {
            let value = UInt16(18000 + index % 3000)
            bytes[98304 + index * 2] = UInt8(value & 255)
            bytes[98305 + index * 2] = UInt8(value >> 8)
        }
        let frame = try ThermalFrame(yuyv: bytes)
        let palette = try XCTUnwrap(ThermalPalette(name: "Recorded custom", stops: [0x000000, 0xffcc00, 0xffffff]))
        var state = CapturePresentation(palette: palette, scale: ThermalScale(minimum: 10, maximum: 100), orientation: .clockwise,
            point: ThermalPixel(normalizedX: 0.2, normalizedY: 0.7), fahrenheit: true, showExtrema: true, mirrored: true, usesSuperSampling: true)
        state.region = ThermalRegion(from: ThermalPixel(normalizedX: 0.1, normalizedY: 0.1), to: ThermalPixel(normalizedX: 0.7, normalizedY: 0.7))
        return (frame, state)
    }
    private func folder() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }
    func testRawRoundTripTimingAndChangingPresentation() throws {
        let (frame, state) = try fixture(), directory = try folder()
        let header = ThermalVideoHeader(demo: true, metadata: ["test": "raw"], presentation: state, previewPNG: Data())
        let url = directory.appendingPathComponent("movie.thermalvideo")
        let writer = try ThermalVideoWriter(url: url, header: header)
        var changed = state; changed.lower = 20; changed.upper = 80; changed.setPalette(.arctic); changed.showOverlays = false
        for index in 0..<30 { try writer.append(frame: frame, time: Double(index) * 0.04, presentation: index < 15 ? state : changed) }
        try writer.finish()
        let reader = try ThermalVideoReader(url: url)
        XCTAssertEqual(reader.count, 30); XCTAssertEqual(reader.duration, 1.2, accuracy: 0.000001)
        XCTAssertFalse(reader.recoveredTail)
        for index in [29, 0, 15, 7] {
            let sample = try reader.sample(at: index)
            XCTAssertEqual(sample.frame.celsius, frame.celsius)
            XCTAssertEqual(sample.frame.rawYUYV.suffix(98304), frame.rawYUYV.suffix(98304))
            XCTAssertEqual(sample.frame.rawYUYV.prefix(98304), Data(repeating: 0, count: 98304))
            XCTAssertEqual(sample.presentation, index < 15 ? state : changed)
            XCTAssertEqual(sample.time, Double(index) * 0.04, accuracy: 0.000001)
        }
        XCTAssertLessThan(try Data(contentsOf: url).count, 30 * 105000)
        XCTAssertThrowsError(try reader.sample(at: -1)); XCTAssertThrowsError(try reader.sample(at: 30))
    }
    func testInterruptedTailRetainsAllCompleteFrames() throws {
        let (frame, state) = try fixture(), directory = try folder()
        let url = directory.appendingPathComponent("interrupted.thermalvideo")
        let writer = try ThermalVideoWriter(url: url, header: ThermalVideoHeader(demo: true, metadata: [:], presentation: state, previewPNG: Data()))
        try writer.append(frame: frame, time: 0, presentation: state)
        try writer.append(frame: frame, time: 0.04, presentation: state)
        try writer.finish()
        var bytes = try Data(contentsOf: url); bytes.removeLast(1000); try bytes.write(to: url)
        let recovered = try ThermalVideoReader(url: url)
        XCTAssertEqual(recovered.count, 1); XCTAssertTrue(recovered.recoveredTail)
        XCTAssertEqual(try recovered.sample(at: 0).frame.celsius, frame.celsius)
    }
    func testRejectsInvalidTimingAndEmptyRecording() throws {
        let (frame, state) = try fixture(), directory = try folder()
        let url = directory.appendingPathComponent("bad.thermalvideo")
        let writer = try ThermalVideoWriter(url: url, header: ThermalVideoHeader(demo: true, metadata: [:], presentation: state, previewPNG: Data()))
        XCTAssertThrowsError(try writer.append(frame: frame, time: .nan, presentation: state))
        XCTAssertThrowsError(try writer.append(frame: frame, time: -1, presentation: state))
        try writer.append(frame: frame, time: 0.04, presentation: state)
        XCTAssertThrowsError(try writer.append(frame: frame, time: 0.04, presentation: state))
        XCTAssertThrowsError(try writer.append(frame: frame, time: 0, presentation: state))
        try writer.finish()
        let empty = directory.appendingPathComponent("empty.thermalvideo")
        let emptyWriter = try ThermalVideoWriter(url: empty, header: ThermalVideoHeader(demo: true, metadata: [:], presentation: state, previewPNG: Data()))
        XCTAssertThrowsError(try emptyWriter.finish()); XCTAssertFalse(FileManager.default.fileExists(atPath: empty.path))
    }
    func testMalformedLengthsAndTimestampsAreRejected() throws {
        let (frame, state) = try fixture(), directory = try folder()
        let url = directory.appendingPathComponent("mutated.thermalvideo")
        let writer = try ThermalVideoWriter(url: url, header: ThermalVideoHeader(demo: true, metadata: [:], presentation: state, previewPNG: Data()))
        try writer.append(frame: frame, time: 0, presentation: state); try writer.finish()
        let original = try Data(contentsOf: url)
        let headerLength = original.subdata(in: 8..<12).withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
        var bad = original
        bad.replaceSubrange((12 + headerLength)..<(16 + headerLength), with: [255, 255, 255, 255])
        try bad.write(to: url); XCTAssertThrowsError(try ThermalVideoReader(url: url))
        bad = original
        var nan = Double.nan.bitPattern.littleEndian
        bad.replaceSubrange((16 + headerLength)..<(24 + headerLength), with: withUnsafeBytes(of: &nan) { Data($0) })
        try bad.write(to: url); XCTAssertThrowsError(try ThermalVideoReader(url: url))
    }
    func testImportGetsNewIdentityAndPreservesData() async throws {
        let (frame, state) = try fixture(), directory = try folder()
        let source = directory.appendingPathComponent("source.thermalvideo")
        let header = ThermalVideoHeader(demo: true, metadata: [:], presentation: state, previewPNG: Data())
        let writer = try ThermalVideoWriter(url: source, header: header)
        try writer.append(frame: frame, time: 0, presentation: state); try writer.finish()
        let repository = ThermalVideoRepository(directory: directory.appendingPathComponent("imported"))
        try await repository.importVideo(source)
        let items = try await repository.list()
        XCTAssertEqual(items.count, 1); XCTAssertNotEqual(items[0].id, header.id)
        XCTAssertEqual(items[0].header.createdAt, header.createdAt)
        XCTAssertEqual(try ThermalVideoReader(url: items[0].url).sample(at: 0).frame.celsius, frame.celsius)
        try await repository.delete(items[0]); let remaining = try await repository.list(); XCTAssertTrue(remaining.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }
}
