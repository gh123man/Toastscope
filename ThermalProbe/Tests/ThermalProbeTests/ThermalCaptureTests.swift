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
    func testScaleLockEditsPersistAndLegacyCapturesKeepTheirSavedRange() throws {
        var capture = try fixture()
        capture.presentation.isScaleLocked = false
        var restored = try ThermalCapture.decode(capture.encoded())
        XCTAssertFalse(restored.presentation.isScaleLocked)
        XCTAssertEqual(restored.rawYUYV, capture.rawYUYV)
        capture.presentation.isScaleLocked = true
        capture.presentation.lower = 10; capture.presentation.upper = 80
        restored = try ThermalCapture.decode(capture.encoded())
        XCTAssertTrue(restored.presentation.isScaleLocked)
        XCTAssertEqual(restored.presentation.scale, ThermalScale(minimum: 10, maximum: 80))
        var legacy = try XCTUnwrap(PropertyListSerialization.propertyList(from: capture.encoded(), format: nil) as? [String: Any])
        for key in ["original", "presentation"] {
            var state = try XCTUnwrap(legacy[key] as? [String: Any])
            state.removeValue(forKey: "scaleLocked"); legacy[key] = state
        }
        let data = try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0)
        restored = try ThermalCapture.decode(data)
        XCTAssertTrue(restored.presentation.isScaleLocked)
        XCTAssertEqual(restored.presentation.scale, capture.presentation.scale)
        XCTAssertEqual(restored.rawYUYV, capture.rawYUYV)
    }
    func testCustomCaptureRemainsPortableAfterPaletteDeletion() throws {
        let custom = try XCTUnwrap(ThermalPalette(name: "Sunset", stops: [0x110022, 0xffaacc]))
        let base = try fixture()
        var presentation = base.presentation; presentation.setPalette(custom)
        let capture = ThermalCapture(frame: try base.frame(), capturedAt: base.capturedAt, metadata: [:],
            demo: true, presentation: presentation, previewPNG: Data())
        var library = ThermalPaletteCollection(); library.append(custom); library.remove(custom.id)
        let restored = try ThermalCapture.decode(capture.encoded())
        XCTAssertFalse(library.palettes.contains(custom))
        XCTAssertEqual(restored.original.resolvedPalette, custom)
        XCTAssertEqual(restored.presentation.resolvedPalette?.lookup, custom.lookup)
        XCTAssertEqual(try restored.frame().celsius, try base.frame().celsius)
        var edited = restored.presentation; edited.setPalette(.arctic)
        XCTAssertNil(edited.customPalette)
        XCTAssertEqual(edited.resolvedPalette, .arctic)
        var invalid = restored; invalid.presentation.palette = "custom:missing"
        XCTAssertThrowsError(try invalid.encoded())
    }
    func testSavedCaptureRetainsPaletteColorsAfterLibraryEdit() throws {
        let custom = try XCTUnwrap(ThermalPalette(name: "Original", stops: [0x110022, 0xffaacc]))
        var capture = try fixture()
        capture.presentation.setPalette(custom)
        var library = ThermalPaletteCollection(); library.append(custom)
        library.replace(try XCTUnwrap(custom.edited(name: "Changed", stops: [0xffffff, 0])))
        let restored = try ThermalCapture.decode(capture.encoded())
        XCTAssertEqual(restored.presentation.resolvedPalette, custom)
        XCTAssertNotEqual(restored.presentation.resolvedPalette?.lookup, library.selected.lookup)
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
    private func superSampledFixture() throws -> ThermalCapture {
        let raw = try fixture()
        let values = (0..<512*384).map { Float($0 % 8192) / 64 - 20 }
        var state = raw.presentation; state.usesSuperSampling = true
        return ThermalCapture(frame: try raw.frame(), capturedAt: raw.capturedAt, metadata: raw.metadata,
            demo: true, presentation: state, previewPNG: Data(), superSampled: try ThermalSuperSampledPlane(celsius: values))
    }
    func testSuperSampledArchivePreservesBothPlanesThroughEditingAndImport() async throws {
        let capture = try superSampledFixture(), encoded = try capture.encoded()
        XCTAssertLessThan(encoded.count, 1_000_000)
        let restored = try ThermalCapture.decode(encoded)
        XCTAssertEqual(restored.version, 2)
        XCTAssertTrue(restored.presentation.usesSuperSampling)
        XCTAssertEqual(restored.rawYUYV, capture.rawYUYV)
        XCTAssertEqual(try restored.frame().celsius, try capture.frame().celsius)
        XCTAssertEqual(try restored.superSampled?.values().map(\.bitPattern), try capture.superSampled?.values().map(\.bitPattern))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = CaptureRepository(directory: directory)
        try await repository.save(capture)
        var state = capture.presentation; state.usesSuperSampling = false; state.palette = ThermalPalette.arctic.rawValue
        try await repository.update(capture.id, presentation: state, previewPNG: Data())
        let reopened = try await CaptureRepository(directory: directory).load(capture.id)
        XCTAssertFalse(reopened.presentation.usesSuperSampling)
        XCTAssertTrue(reopened.original.usesSuperSampling)
        let id = try await repository.importCapture(reopened.encoded())
        let imported = try await repository.load(id)
        XCTAssertNotEqual(id, capture.id)
        XCTAssertEqual(imported.presentation, state)
        XCTAssertEqual(imported.rawYUYV, capture.rawYUYV)
        XCTAssertEqual(imported.superSampled?.celsiusFloat32LE, capture.superSampled?.celsiusFloat32LE)
    }
    func testLegacyCapturesRemainRawAndCannotSelectMissingSuperSampling() throws {
        let old = try ThermalCapture.decode(fixture().encoded())
        XCTAssertEqual(old.version, 1); XCTAssertNil(old.superSampled)
        XCTAssertFalse(old.presentation.usesSuperSampling); XCTAssertFalse(old.original.usesSuperSampling)
        var invalid = old; invalid.presentation.usesSuperSampling = true
        XCTAssertThrowsError(try invalid.encoded())
    }
    func testSuperSampledPayloadRejectsMalformedAndNonfiniteData() throws {
        XCTAssertThrowsError(try ThermalSuperSampledPlane(celsius: [0]))
        var values = [Float](repeating: 20, count: 512*384); values[100] = .nan
        XCTAssertThrowsError(try ThermalSuperSampledPlane(celsius: values))
        let archive = try XCTUnwrap(PropertyListSerialization.propertyList(from: superSampledFixture().encoded(), format: nil) as? [String: Any])
        let plane = try XCTUnwrap(archive["superSampled"] as? [String: Any])
        var cases: [[String: Any]] = []
        var bad = archive; bad["version"] = 1; cases.append(bad)
        bad = archive; bad.removeValue(forKey: "superSampled"); cases.append(bad)
        for (key, value) in [("width", 256 as Any), ("height", 192 as Any), ("celsiusFloat32LE", Data(count: 4) as Any)] {
            var invalid = plane; invalid[key] = value
            bad = archive; bad["superSampled"] = invalid; cases.append(bad)
        }
        var invalid = plane, payload = try XCTUnwrap(plane["celsiusFloat32LE"] as? Data)
        // Positive infinity encoded as Float32 little-endian.
        payload.replaceSubrange(0..<4, with: [0, 0, 128, 127])
        invalid["celsiusFloat32LE"] = payload; bad = archive; bad["superSampled"] = invalid; cases.append(bad)
        for invalidArchive in cases {
            XCTAssertThrowsError(try ThermalCapture.decode(PropertyListSerialization.data(fromPropertyList: invalidArchive, format: .binary, options: 0)))
        }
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
    func testRegionExtremaIgnoreOutsidePixelsAndFollowEachFrame() throws {
        let region = ThermalRegion(from: .init(normalizedX: 10.5/256, normalizedY: 20.5/192),
                                   to: .init(normalizedX: 12.5/256, normalizedY: 22.5/192))
        let original = try fixture()
        var bytes = original.rawYUYV
        func set(_ index: Int, _ value: UInt16) {
            bytes[98304 + index*2] = UInt8(value & 255)
            bytes[98304 + index*2 + 1] = UInt8(value >> 8)
        }
        set(0, 10000); set(49151, 30000) // Outside both extremes must be ignored.
        let first = region.statistics(in: try ThermalFrame(yuyv: bytes))
        XCTAssertEqual(first.cold.index, 20*256+10)
        XCTAssertEqual(first.hot.index, 22*256+12)
        XCTAssertEqual(first.count, 9)
        set(21*256+11, 25000)
        let frame = try ThermalFrame(yuyv: bytes), next = region.statistics(in: frame)
        XCTAssertEqual(next.hot.index, 21*256+11)
        XCTAssertEqual(next.maximum, frame.celsius[next.hot.index])
        XCTAssertEqual(next.minimum, frame.celsius[next.cold.index])
        XCTAssertGreaterThan(next.minimum, frame.minimum)
        XCTAssertLessThan(next.maximum, frame.maximum)
        let pixel = ThermalPixel(normalizedX: 1, normalizedY: 1)
        let single = ThermalRegion(from: pixel, to: pixel).statistics(in: frame)
        XCTAssertEqual(single.count, 1)
        XCTAssertEqual(single.minimum, single.maximum)
        XCTAssertEqual(single.hot, pixel); XCTAssertEqual(single.cold, pixel)
    }
    func testDrawnRegionsMapToSameSensorAreaAcrossRotationAndMirroring() throws {
        let a = ThermalPixel(normalizedX: 0.1, normalizedY: 0.2)
        let b = ThermalPixel(normalizedX: 0.7, normalizedY: 0.9)
        let expected = ThermalRegion(from: a, to: b)
        let frame = try fixture().frame()
        for orientation in ThermalOrientation.allCases { for mirrored in [false, true] {
            let start = orientation.displayPosition(a, mirrored: mirrored)
            let end = orientation.displayPosition(b, mirrored: mirrored)
            let region = ThermalRegion(from: orientation.sensorPixel(x: end.x, y: end.y, mirrored: mirrored),
                                       to: orientation.sensorPixel(x: start.x, y: start.y, mirrored: mirrored))
            XCTAssertEqual(region, expected)
            XCTAssertEqual(region.statistics(in: frame), expected.statistics(in: frame))
        } }
    }
    func testCapturePreservesAreaAndHiddenOverlaysWithLegacyDefaults() throws {
        var capture = try fixture()
        XCTAssertTrue(capture.presentation.showOverlays)
        capture.presentation.region = ThermalRegion(from: .init(normalizedX: 0.1, normalizedY: 0.2),
                                                   to: .init(normalizedX: 0.7, normalizedY: 0.9))
        capture.presentation.showOverlays = false
        let restored = try ThermalCapture.decode(capture.encoded())
        XCTAssertEqual(restored.presentation.region, capture.presentation.region)
        XCTAssertFalse(restored.presentation.showOverlays)
        XCTAssertTrue(restored.original.showOverlays)
        XCTAssertEqual(restored.rawYUYV, capture.rawYUYV)
        var legacy = try XCTUnwrap(PropertyListSerialization.propertyList(from: capture.encoded(), format: nil) as? [String: Any])
        var state = try XCTUnwrap(legacy["presentation"] as? [String: Any])
        state.removeValue(forKey: "overlaysHidden"); legacy["presentation"] = state
        let old = try ThermalCapture.decode(PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0))
        XCTAssertTrue(old.presentation.showOverlays)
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
