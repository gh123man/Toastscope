import Foundation

/// Display palettes operate on radiometry, independently of the camera's video palette.
public struct ThermalPalette: RawRepresentable, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    public let rawValue: String
    public let name: String
    public let stops: [UInt32]
    public var id: String { rawValue }
    public var isCustom: Bool { rawValue.hasPrefix("custom:") }
    // RawRepresentable supplies ID-only equality by default. Edited palettes keep
    // their ID, but their contents must invalidate persistence and display state.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue == rhs.rawValue && lhs.name == rhs.name && lhs.stops == rhs.stops
    }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(rawValue); hasher.combine(name); hasher.combine(stops)
    }

    private init(_ name: String, _ stops: [UInt32]) {
        rawValue = name; self.name = name; self.stops = stops
    }
    public static let iron = Self("Iron", [0x080f2b, 0x24365e, 0xbd3559, 0xeb5444, 0xffb64c, 0xfff5d1])
    public static let spectrum = Self("Spectrum", [0x261263, 0x2655ba, 0x22b5cd, 0x70ce65, 0xf7df54, 0xef683e, 0xffffff])
    public static let amber = Self("Amber", [0x090a0e, 0x54301b, 0xbc692c, 0xffbf67, 0xfff6d9])
    public static let arctic = Self("Arctic", [0x070b24, 0x224187, 0x118eaa, 0x66d5c5, 0xf0fff0])
    public static let whiteHot = Self("White hot", [0x000000, 0xffffff])
    public static let blackHot = Self("Black hot", [0xffffff, 0x000000])
    public static let allCases: [Self] = [.iron, .spectrum, .amber, .arctic, .whiteHot, .blackHot]
    public init?(rawValue: String) {
        guard let palette = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = palette
    }
    public init?(name: String, stops: [UInt32], id: UUID = UUID()) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60, (2...12).contains(stops.count), stops.allSatisfy({ $0 <= 0xffffff }) else { return nil }
        rawValue = "custom:" + id.uuidString; self.name = name; self.stops = stops
    }
    public func edited(name: String, stops: [UInt32]) -> Self? {
        guard isCustom, let uuid = UUID(uuidString: String(id.dropFirst(7))) else { return nil }
        return Self(name: name, stops: stops, id: uuid)
    }
    private enum CodingKeys: String, CodingKey { case rawValue, name, stops }
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(rawValue, forKey: .rawValue)
        try values.encode(name, forKey: .name)
        try values.encode(stops, forKey: .stops)
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let id = try values.decode(String.self, forKey: .rawValue)
        let name = try values.decode(String.self, forKey: .name)
        let stops = try values.decode([UInt32].self, forKey: .stops)
        if let builtin = Self(rawValue: id), builtin.name == name, builtin.stops == stops {
            self = builtin
        } else if id.hasPrefix("custom:"), let uuid = UUID(uuidString: String(id.dropFirst(7))),
                  let custom = Self(name: name, stops: stops, id: uuid) {
            self = custom
        } else {
            throw DecodingError.dataCorruptedError(forKey: .rawValue, in: values, debugDescription: "Invalid palette")
        }
    }
    public var lookup: [UInt32] {
        let colors = stops
        return (0..<256).map { i in
            let position = Double(i) / 255 * Double(colors.count - 1)
            let lower = min(Int(position), colors.count - 2), mix = position - Double(lower)
            var color: UInt32 = 0
            for shift in [16, 8, 0] {
                let a = Double((colors[lower] >> shift) & 255), b = Double((colors[lower+1] >> shift) & 255)
                color |= UInt32((a + (b-a)*mix).rounded()) << shift
            }
            return color
        }
    }
}

/// One persisted value keeps selection and ordering consistent across launches.
public struct ThermalPaletteCollection: Codable, Equatable, Sendable {
    public private(set) var palettes: [ThermalPalette]
    public private(set) var selectedID: String
    public var selected: ThermalPalette { palettes.first { $0.id == selectedID } ?? palettes[0] }
    public init(selected: ThermalPalette = .iron) {
        palettes = ThermalPalette.allCases
        selectedID = palettes.contains(selected) ? selected.id : ThermalPalette.iron.id
    }
    public mutating func select(_ id: String) {
        if palettes.contains(where: { $0.id == id }) { selectedID = id }
    }
    public mutating func append(_ palette: ThermalPalette) {
        guard !palettes.contains(where: { $0.id == palette.id }) else { return }
        palettes.append(palette); selectedID = palette.id
    }
    public mutating func replace(_ palette: ThermalPalette) {
        guard palette.isCustom, let index = palettes.firstIndex(where: { $0.id == palette.id }) else { return }
        palettes[index] = palette
    }
    public mutating func remove(_ id: String) {
        guard palettes.contains(where: { $0.id == id && $0.isCustom }) else { return }
        palettes.removeAll { $0.id == id }
        if !palettes.contains(where: { $0.id == selectedID }) { selectedID = palettes[0].id }
    }
    public mutating func reorder(_ ids: [String]) {
        guard ids.count == palettes.count, Set(ids) == Set(palettes.map(\.id)) else { return }
        let byID = Dictionary(uniqueKeysWithValues: palettes.map { ($0.id, $0) })
        palettes = ids.compactMap { byID[$0] }
    }
    private enum CodingKeys: String, CodingKey { case palettes, selectedID }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        palettes = try values.decode([ThermalPalette].self, forKey: .palettes)
        selectedID = try values.decode(String.self, forKey: .selectedID)
        guard !palettes.isEmpty, Set(palettes.map(\.id)).count == palettes.count,
              palettes.contains(where: { $0.id == selectedID }) else {
            throw DecodingError.dataCorruptedError(forKey: .palettes, in: values, debugDescription: "Invalid palette collection")
        }
        // Earlier versions allowed deleting defaults. Restore only missing defaults,
        // retaining the user's existing order, custom palettes and selection.
        let existingIDs = Set(palettes.map(\.id))
        palettes.append(contentsOf: ThermalPalette.allCases.filter { !existingIDs.contains($0.id) })
    }
}
public struct ThermalScale: Equatable, Sendable {
    public let lower: Double, upper: Double
    public init(minimum: Double, maximum: Double) {
        lower = minimum; upper = max(minimum + 0.5, maximum)
    }
    public func index(for celsius: Double) -> Int {
        max(0, min(255, Int((celsius - lower) / (upper - lower) * 255)))
    }
    public enum Handle: String, CaseIterable, Sendable { case low, midpoint, high }
    /// Numeric entry rejects invalid limits; dragging clamps at the same boundaries.
    /// Moving the midpoint translates both ends without changing their separation.
    public func setting(_ handle: Handle, celsius value: Double, clamped: Bool = false, within domain: Self? = nil) -> Self? {
        guard value.isFinite, lower.isFinite, upper.isFinite,
              lower >= -1000, upper <= 2000, upper - lower >= 0.499999 else { return nil }
        let lowerLimit = max(-1000, domain?.lower ?? -1000)
        let upperLimit = min(2000, domain?.upper ?? 2000)
        guard lowerLimit.isFinite, upperLimit.isFinite, lowerLimit <= lower, upperLimit >= upper else { return nil }
        let halfSpan = (upper - lower) / 2
        let bounds: ClosedRange<Double>
        switch handle {
        case .low: bounds = lowerLimit...(upper - 0.5)
        case .high: bounds = (lower + 0.5)...upperLimit
        case .midpoint: bounds = (lowerLimit + halfSpan)...(upperLimit - halfSpan)
        }
        // Unit conversion can put an otherwise exact 0.9°F gap just below 0.5°C.
        guard clamped || (value >= bounds.lowerBound - 1e-9 && value <= bounds.upperBound + 1e-9) else { return nil }
        let result = min(bounds.upperBound, max(bounds.lowerBound, value))
        switch handle {
        case .low: return Self(minimum: result, maximum: upper)
        case .high: return Self(minimum: lower, maximum: result)
        case .midpoint: return Self(minimum: result - halfSpan, maximum: result + halfSpan)
        }
    }
}
public struct ThermalPixel: Equatable, Sendable {
    public let x: Int, y: Int
    /// Coordinates relative to the image itself, after aspect fitting/letterboxing.
    public init(normalizedX: Double, normalizedY: Double) {
        x = max(0, min(255, Int(max(0, min(1, normalizedX.isFinite ? normalizedX : 0.5)) * 256)))
        y = max(0, min(191, Int(max(0, min(1, normalizedY.isFinite ? normalizedY : 0.5)) * 192)))
    }
    public var index: Int { y * 256 + x }
}
