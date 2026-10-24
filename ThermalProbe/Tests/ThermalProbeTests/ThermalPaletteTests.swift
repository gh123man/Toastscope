import XCTest
@testable import ThermalProbeCore

final class ThermalPaletteTests: XCTestCase {
    func testEditingPreservesIdentityOrderAndSelectionAcrossReload() throws {
        let custom = try XCTUnwrap(ThermalPalette(name: "Sunset", stops: [0x110033, 0xffaa44]))
        var collection = ThermalPaletteCollection()
        collection.append(custom)
        let order = [custom.id] + ThermalPalette.allCases.map(\.id)
        collection.reorder(order)
        let edited = try XCTUnwrap(custom.edited(name: "Sunrise", stops: [0xffffff, 0x000000]))
        XCTAssertNotEqual(custom, edited, "Same identity must not hide edits from persistence or rendering")
        let beforeEdit = collection
        collection.replace(edited)
        XCTAssertNotEqual(collection, beforeEdit)
        let restored = try JSONDecoder().decode(ThermalPaletteCollection.self, from: JSONEncoder().encode(collection))
        XCTAssertEqual(restored.palettes.map(\.id), order)
        XCTAssertEqual(restored.selected, edited)
        XCTAssertEqual(restored.selected.id, custom.id)
        XCTAssertEqual(restored.selected.lookup.first, 0xffffff)
        collection.select(ThermalPalette.iron.id)
        collection.replace(custom)
        XCTAssertEqual(collection.selected, .iron, "Editing an inactive palette must not change selection")
        XCTAssertNil(ThermalPalette.iron.edited(name: "Changed", stops: [0, 0xffffff]))
        XCTAssertNil(custom.edited(name: "", stops: [0, 0xffffff]))
        XCTAssertNil(custom.edited(name: "Invalid", stops: [0]))
        let before = collection
        collection.replace(try XCTUnwrap(ThermalPalette(name: "Missing", stops: [0, 0xffffff])))
        XCTAssertEqual(collection, before, "Editing a missing palette must not create another entry")
    }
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
        XCTAssertEqual(restored.palettes.map(\.id), order)
        XCTAssertEqual(restored.selected, custom)
        collection.remove(custom.id)
        XCTAssertEqual(collection.selected, .blackHot)
        for palette in collection.palettes { collection.remove(palette.id) }
        XCTAssertEqual(collection.palettes.count, ThermalPalette.allCases.count)
        XCTAssertEqual(collection.selected, collection.palettes[0])
    }
    func testDefaultsCannotBeDeletedIncludingSelectedDefault() {
        var collection = ThermalPaletteCollection(selected: .arctic)
        let before = collection
        for palette in ThermalPalette.allCases { collection.remove(palette.id) }
        XCTAssertEqual(collection, before)
    }
    func testOlderLibraryRestoresDeletedDefaultsWithoutLosingOrderOrSelection() throws {
        let custom = try XCTUnwrap(ThermalPalette(name: "My palette", stops: [0x123456, 0xffffff]))
        var original = ThermalPaletteCollection(); original.append(custom)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        let entries = try XCTUnwrap(json["palettes"] as? [[String: Any]])
        json["palettes"] = [entries.last!, entries[3]] // Previously retained custom + Arctic only.
        let restored = try JSONDecoder().decode(ThermalPaletteCollection.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(Array(restored.palettes.prefix(2)), [custom, .arctic])
        XCTAssertEqual(restored.selected, custom)
        XCTAssertEqual(restored.palettes.count, 7)
        XCTAssertEqual(Set(restored.palettes.filter { !$0.isCustom }), Set(ThermalPalette.allCases))
        XCTAssertEqual(try JSONDecoder().decode(ThermalPaletteCollection.self, from: JSONEncoder().encode(restored)), restored)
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
