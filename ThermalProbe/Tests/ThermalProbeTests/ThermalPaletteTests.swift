import XCTest
@testable import ThermalProbeCore

final class ThermalPaletteTests: XCTestCase {
    func testCustomColorsInterpolateAndRenderBothPlanes() throws {
        let palette = try XCTUnwrap(ThermalPalette(name: "Custom", stops: [0x000000, 0xff0000, 0xffffff]))
        XCTAssertEqual(palette.lookup.first, 0)
        XCTAssertEqual(palette.lookup.last, 0xffffff)
        XCTAssertEqual(palette.lookup[85], 0xaa0000)
        let scale = ThermalScale(minimum: 0, maximum: 255)
        let expected = Data([0, 0, 0, 255, 170, 0, 0, 255, 255, 255, 255, 255])
        XCTAssertEqual(ThermalColorizer.rgba([Double(0), 85, 255], palette: palette, scale: scale), expected)
        XCTAssertEqual(ThermalColorizer.rgba([Float(0), 85, 255], palette: palette, scale: scale), expected)
    }
    func testCollectionRetainsOrderDeletionAndSelectionAcrossReload() throws {
        let custom = try XCTUnwrap(ThermalPalette(name: "Sunset", stops: [0x110033, 0xffaa44]))
        var collection = ThermalPaletteCollection(selected: .arctic)
        collection.append(custom)
        XCTAssertEqual(collection.palettes.last, custom)
        XCTAssertEqual(collection.selected, custom)
        let order = [custom.id] + ThermalPalette.allCases.reversed().map(\.id)
        collection.reorder(order)
        collection.remove(ThermalPalette.iron.id)
        let restored = try JSONDecoder().decode(ThermalPaletteCollection.self, from: JSONEncoder().encode(collection))
        XCTAssertEqual(restored, collection)
        XCTAssertEqual(restored.palettes.map(\.id), order.filter { $0 != ThermalPalette.iron.id })
        XCTAssertEqual(restored.selected, custom)
        collection.remove(custom.id)
        XCTAssertEqual(collection.selected, .blackHot)
        for palette in collection.palettes { collection.remove(palette.id) }
        XCTAssertEqual(collection.palettes.count, 1)
        XCTAssertEqual(collection.selected, collection.palettes[0])
    }
    func testInvalidPaletteDataCannotReachLookup() throws {
        XCTAssertNil(ThermalPalette(name: " \n", stops: [0, 0xffffff]))
        XCTAssertNil(ThermalPalette(name: "One", stops: [0]))
        XCTAssertNil(ThermalPalette(name: "Too many", stops: Array(repeating: 0, count: 13)))
        XCTAssertNil(ThermalPalette(name: "Invalid RGB", stops: [0, 0xffffffff]))
        let malformed = """
        {"rawValue":"custom:00000000-0000-0000-0000-000000000000","name":"Broken","stops":[]}
        """
        XCTAssertThrowsError(try JSONDecoder().decode(ThermalPalette.self, from: Data(malformed.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(ThermalPaletteCollection.self, from: Data("{\"palettes\":[],\"selectedID\":\"Iron\"}".utf8)))
    }
    func testSameNamedCustomPalettesHaveIndependentIdentity() throws {
        let a = try XCTUnwrap(ThermalPalette(name: "Iron", stops: [0, 0xffffff]))
        let b = try XCTUnwrap(ThermalPalette(name: "Iron", stops: [0xff0000, 0x00ff00]))
        var collection = ThermalPaletteCollection()
        collection.append(a); collection.append(b)
        collection.remove(a.id)
        XCTAssertEqual(collection.selected, b)
        XCTAssertTrue(collection.palettes.contains(.iron))
    }
}
