import XCTest
@testable import ThermalProbeCore

final class ThermalCaptureTests: XCTestCase {
    private func fixture() throws -> ThermalCapture {
        var data = Data(repeating: 0x42, count: 196608)
        for y in 0..<192 { for x in 0..<256 {
            let raw = UInt16(19000 + x + y), i = 98304 + (y*256+x)*2
            data[i] = UInt8(raw & 255); data[i+1] = UInt8(raw >> 8)
        } }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let frame = try ThermalFrame(yuyv: data, receivedAt: date, transportMetadata: ["sequence": "123"])
        let state = CapturePresentation(palette: .iron, scale: ThermalScale(minimum: 20, maximum: 40), orientation: .clockwise,
            point: ThermalPixel(normalizedX: 0.5, normalizedY: 0.5), fahrenheit: false, showExtrema: true)
        return ThermalCapture(frame: frame, capturedAt: date, metadata: ["emissivity": "128"], demo: true, presentation: state, previewPNG: Data())
    }
    func testArchivePreservesEveryOriginalByteAndTemperature() throws {
        let original = try fixture(), restored = try ThermalCapture.decode(original.encoded())
        XCTAssertEqual(restored.rawYUYV, original.rawYUYV)
        XCTAssertEqual(try restored.frame().celsius, try original.frame().celsius)
        XCTAssertEqual(restored.original, original.presentation)
        XCTAssertEqual(restored.capturedAt, original.capturedAt)
        XCTAssertEqual(restored.metadata, ["emissivity": "128", "sequence": "123"])
        XCTAssertEqual(restored.rawYUYV.prefix(98304), Data(repeating: 0x42, count: 98304))
    }
    func testMirroredCaptureEditsRoundTripAndLegacyFilesDefaultToUnmirrored() throws {
        var capture = try fixture()
        capture.presentation.mirrored = true
        let restored = try ThermalCapture.decode(capture.encoded())
        XCTAssertTrue(restored.presentation.mirrored)
        XCTAssertFalse(restored.original.mirrored)
        XCTAssertEqual(restored.rawYUYV, capture.rawYUYV)
        XCTAssertEqual(try restored.frame().celsius, try capture.frame().celsius)
        var legacy = try XCTUnwrap(PropertyListSerialization.propertyList(from: capture.encoded(), format: nil) as? [String: Any])
        for key in ["original", "presentation"] {
            var state = try XCTUnwrap(legacy[key] as? [String: Any])
            state.removeValue(forKey: "mirrorHorizontally"); legacy[key] = state
        }
        let old = try ThermalCapture.decode(PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0))
        XCTAssertFalse(old.presentation.mirrored); XCTAssertFalse(old.original.mirrored)
    }
    func testPaddedInputIsPackedWithoutLosingCameraData() throws {
        let original = try fixture()
        var padded = Data(repeating: 0xee, count: 528*384)
        for row in 0..<384 { padded.replaceSubrange(row*528..<(row*528+512), with: original.rawYUYV[row*512..<(row*512+512)]) }
        XCTAssertEqual(try ThermalFrame(yuyv: padded, bytesPerRow: 528).rawYUYV, original.rawYUYV)
    }
    func testAreaStatisticsIncludeBothEndpointsAndReverseDrag() throws {
        let frame = try fixture().frame()
        let a = ThermalPixel(normalizedX: 10.5/256, normalizedY: 20.5/192)
        let b = ThermalPixel(normalizedX: 12.5/256, normalizedY: 22.5/192)
        let region = ThermalRegion(from: b, to: a), stats = region.statistics(in: frame)
        XCTAssertEqual(stats.count, 9)
        XCTAssertEqual(stats.minimum, frame.celsius[a.index])
        XCTAssertEqual(stats.maximum, frame.celsius[b.index])
        XCTAssertEqual(stats.average, Double(19032)/64-273.15, accuracy: 1e-10)
    }
    func testRejectsInvalidVersionBytesAndPresentation() throws {
        let capture = try fixture(), encoded = try capture.encoded()
        var dictionary = try XCTUnwrap(PropertyListSerialization.propertyList(from: encoded, format: nil) as? [String: Any])
        dictionary["version"] = 99
        XCTAssertThrowsError(try ThermalCapture.decode(PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)))
        dictionary["version"] = 1; dictionary["rawYUYV"] = Data(count: 20)
        XCTAssertThrowsError(try ThermalCapture.decode(PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)))
        var invalid = capture; invalid.presentation.upper = .infinity
        XCTAssertThrowsError(try invalid.encoded())
        invalid = capture; invalid.presentation.spotIndex = 49152
        XCTAssertThrowsError(try invalid.encoded())
        XCTAssertThrowsError(try ThermalCapture.decode(Data(count: 2_000_001)))
        XCTAssertThrowsError(try ThermalCapture.decode(encoded.prefix(30)))
    }
    func testRepositoryEditsNeverReplaceOriginalAndSurviveReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = CaptureRepository(directory: directory), capture = try fixture()
        try await repository.save(capture)
        var edits = capture.presentation; edits.palette = ThermalPalette.spectrum.rawValue; edits.rotation = 3
        edits.region = ThermalRegion(from: .init(normalizedX: 0, normalizedY: 0), to: .init(normalizedX: 0.5, normalizedY: 0.5))
        try await repository.update(capture.id, presentation: edits, previewPNG: Data())
        let reopened = try await CaptureRepository(directory: directory).load(capture.id)
        XCTAssertEqual(reopened.presentation, edits); XCTAssertEqual(reopened.original, capture.original)
        XCTAssertEqual(reopened.rawYUYV, capture.rawYUYV); XCTAssertEqual(reopened.metadata, capture.metadata)
        var invalid = edits; invalid.upper = invalid.lower
        do { try await repository.update(capture.id, presentation: invalid, previewPNG: Data()); XCTFail("Invalid edit should fail") } catch {}
        let stillValid = try await repository.load(capture.id)
        XCTAssertEqual(stillValid.presentation, edits)
    }
    func testImportCopiesIdentityAndCorruptFilesDoNotHideValidCaptures() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = CaptureRepository(directory: directory), capture = try fixture()
        try await repository.save(capture)
        let importedID = try await repository.importCapture(capture.encoded())
        XCTAssertNotEqual(importedID, capture.id)
        let imported = try await repository.load(importedID)
        XCTAssertEqual(imported.rawYUYV, capture.rawYUYV); XCTAssertEqual(imported.capturedAt, capture.capturedAt)
        let bad = directory.appendingPathComponent(UUID().uuidString + ".thermalcapture")
        try Data("damaged".utf8).write(to: bad)
        let listing = try await repository.list()
        XCTAssertEqual(listing.items.count, 2); XCTAssertEqual(listing.unreadable, 1)
        try await repository.delete(importedID)
        let remaining = try await repository.list()
        XCTAssertEqual(remaining.items.count, 1); XCTAssertTrue(FileManager.default.fileExists(atPath: bad.path))
    }
}
