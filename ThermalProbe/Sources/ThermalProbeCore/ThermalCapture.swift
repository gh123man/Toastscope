import Foundation

public struct ThermalRegion: Codable, Equatable, Sendable {
    public var x0, y0, x1, y1: Int
    public init(from a: ThermalPixel, to b: ThermalPixel) {
        x0 = min(a.x, b.x); y0 = min(a.y, b.y); x1 = max(a.x, b.x); y1 = max(a.y, b.y)
    }
    public var valid: Bool { x0 >= 0 && y0 >= 0 && x1 < 256 && y1 < 192 && x0 <= x1 && y0 <= y1 }
    public func statistics(in frame: ThermalFrame) -> ThermalRegionStatistics {
        precondition(valid)
        var low = Double.infinity, high = -Double.infinity, sum = 0.0, count = 0
        var cold = y0 * 256 + x0, hot = cold
        for y in y0...y1 { for x in x0...x1 {
            let index = y * 256 + x, value = frame.celsius[index]
            if value < low { low = value; cold = index }
            if value > high { high = value; hot = index }
            sum += value; count += 1
        } }
        func pixel(_ index: Int) -> ThermalPixel {
            ThermalPixel(normalizedX: (Double(index % 256)+0.5)/256, normalizedY: (Double(index / 256)+0.5)/192)
        }
        return ThermalRegionStatistics(minimum: low, maximum: high, average: sum / Double(count), count: count,
                                       cold: pixel(cold), hot: pixel(hot))
    }
}

public struct ThermalRegionStatistics: Equatable, Sendable {
    public let minimum, maximum, average: Double
    public let count: Int
    public let cold, hot: ThermalPixel
}

public struct CapturePresentation: Codable, Equatable, Sendable {
    public var palette: String
    public private(set) var customPalette: ThermalPalette?
    public var resolvedPalette: ThermalPalette? {
        if let builtin = ThermalPalette(rawValue: palette) { return builtin }
        return customPalette?.id == palette ? customPalette : nil
    }
    public mutating func setPalette(_ value: ThermalPalette) {
        palette = value.id; customPalette = value.isCustom ? value : nil
    }
    public var lower, upper: Double
    public var rotation, spotIndex: Int
    public var fahrenheit, showExtrema: Bool
    public var region: ThermalRegion?
    public var hotIndex, coldIndex: Int?
    // Optional storage keeps older captures readable as unmirrored and raw.
    private var mirrorHorizontally: Bool?
    private var superSampled: Bool?
    private var overlaysHidden: Bool?
    private var scaleLocked: Bool?
    public var isScaleLocked: Bool {
        get { scaleLocked ?? true }
        set { scaleLocked = newValue }
    }
    public var showOverlays: Bool {
        get { !(overlaysHidden ?? false) }
        set { overlaysHidden = newValue ? nil : true }
    }
    public var usesSuperSampling: Bool {
        get { superSampled ?? false }
        set { superSampled = newValue ? true : nil }
    }
    public var mirrored: Bool {
        get { mirrorHorizontally ?? false }
        set { mirrorHorizontally = newValue ? true : nil }
    }
    public init(palette: ThermalPalette, scale: ThermalScale, orientation: ThermalOrientation,
                point: ThermalPixel, fahrenheit: Bool, showExtrema: Bool, hot: ThermalPixel? = nil, cold: ThermalPixel? = nil, mirrored: Bool = false, usesSuperSampling: Bool = false) {
        self.palette = palette.rawValue; customPalette = palette.isCustom ? palette : nil; lower = scale.lower; upper = scale.upper
        rotation = orientation.rawValue; spotIndex = point.index
        self.fahrenheit = fahrenheit; self.showExtrema = showExtrema
        hotIndex = hot?.index; coldIndex = cold?.index
        mirrorHorizontally = mirrored ? true : nil
        superSampled = usesSuperSampling ? true : nil
    }
    public var valid: Bool {
        resolvedPalette != nil && (0...3).contains(rotation) && (0..<49152).contains(spotIndex)
        && lower.isFinite && upper.isFinite && lower >= -1000 && upper <= 2000 && upper - lower >= 0.499999
        && (region?.valid ?? true) && (hotIndex.map { (0..<49152).contains($0) } ?? true) && (coldIndex.map { (0..<49152).contains($0) } ?? true)
    }
    public var point: ThermalPixel { ThermalPixel(normalizedX: (Double(spotIndex % 256) + 0.5)/256, normalizedY: (Double(spotIndex / 256) + 0.5)/192) }
    public var extrema: (cold: ThermalPixel, hot: ThermalPixel)? {
        guard let coldIndex, let hotIndex else { return nil }
        func pixel(_ index: Int) -> ThermalPixel { ThermalPixel(normalizedX: (Double(index % 256)+0.5)/256, normalizedY: (Double(index / 256)+0.5)/192) }
        return (pixel(coldIndex), pixel(hotIndex))
    }
    public var orientation: ThermalOrientation { ThermalOrientation(rawValue: rotation) ?? .upright }
    public var scale: ThermalScale { ThermalScale(minimum: lower, maximum: upper) }
}

/// A versioned, portable capture. Original camera bytes and original presentation
/// never change when editing; only presentation, modifiedAt and preview are replaced.
public struct ThermalCapture: Codable, Identifiable, Sendable {
    public let version: Int
    public var id: UUID
    public let capturedAt, savedAt: Date
    public var modifiedAt: Date
    public let rawYUYV: Data
    public let superSampled: ThermalSuperSampledPlane?
    public let metadata: [String: String]
    public let demo: Bool
    public let original: CapturePresentation
    public var presentation: CapturePresentation
    public var previewPNG: Data
    public init(frame: ThermalFrame, capturedAt: Date, metadata: [String: String], demo: Bool,
                presentation: CapturePresentation, previewPNG: Data, superSampled: ThermalSuperSampledPlane? = nil) {
        version = superSampled == nil ? 1 : 2; self.superSampled = superSampled; id = UUID(); self.capturedAt = capturedAt; savedAt = Date(); modifiedAt = savedAt
        rawYUYV = frame.rawYUYV
        self.metadata = metadata.merging(frame.transportMetadata) { _, frameValue in frameValue }
        self.demo = demo; original = presentation; self.presentation = presentation; self.previewPNG = previewPNG
    }
    public func frame() throws -> ThermalFrame {
        try ThermalFrame(yuyv: rawYUYV, receivedAt: capturedAt, transportMetadata: metadata)
    }
    public func validate() throws {
        guard version == 1 || version == 2 else { throw CaptureFileError.unsupportedVersion }
        guard (version == 1) == (superSampled == nil),
              superSampled != nil || (!original.usesSuperSampling && !presentation.usesSuperSampling) else { throw CaptureFileError.invalidCapture }
        if let superSampled { _ = try superSampled.values() }
        guard rawYUYV.count == 196608, original.valid, presentation.valid,
              capturedAt.timeIntervalSince1970.isFinite, savedAt.timeIntervalSince1970.isFinite,
              modifiedAt.timeIntervalSince1970.isFinite, previewPNG.count <= 1_000_000,
              metadata.count <= 100, metadata.allSatisfy({ $0.key.count < 200 && $0.value.count < 4000 }) else { throw CaptureFileError.invalidCapture }
    }
    public func encoded() throws -> Data {
        try validate()
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        let data = try encoder.encode(self)
        guard data.count <= 2_000_000 else { throw CaptureFileError.tooLarge }
        return data
    }
    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 2_000_000 else { throw CaptureFileError.tooLarge }
        let result = try PropertyListDecoder().decode(Self.self, from: data)
        try result.validate(); return result
    }
}
public enum CaptureFileError: Error, LocalizedError {
    case invalidCapture, unsupportedVersion, tooLarge
    public var errorDescription: String? {
        switch self {
        case .invalidCapture: return "This thermal capture is incomplete or contains invalid settings."
        case .unsupportedVersion: return "This capture needs a newer version of Thermal."
        case .tooLarge: return "This file is too large to be a supported thermal capture."
        }
    }
}
public struct CaptureSummary: Identifiable, Sendable {
    public let id: UUID
    public let capturedAt: Date
    public let savedAt: Date
    public let previewPNG: Data
    public let demo: Bool
    public let palette: String
    public init(_ capture: ThermalCapture) {
        id = capture.id; capturedAt = capture.capturedAt; savedAt = capture.savedAt; previewPNG = capture.previewPNG
        demo = capture.demo; palette = capture.presentation.resolvedPalette?.name ?? capture.presentation.palette
    }
}

/// Each capture is a self-contained atomically replaced file; no fragile index.
public actor CaptureRepository {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }
    private func url(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString).appendingPathExtension("thermalcapture") }
    public func save(_ capture: ThermalCapture) throws {
        let data = try capture.encoded()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url(capture.id), options: .atomic)
    }
    public func load(_ id: UUID) throws -> ThermalCapture {
        let file = url(id)
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 2_000_000 else { throw CaptureFileError.tooLarge }
        let capture = try ThermalCapture.decode(Data(contentsOf: file))
        guard capture.id == id else { throw CaptureFileError.invalidCapture }
        return capture
    }
    public func list() throws -> (items: [CaptureSummary], unreadable: Int) {
        guard FileManager.default.fileExists(atPath: directory.path) else { return ([], 0) }
        var items: [CaptureSummary] = [], unreadable = 0
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where file.pathExtension == "thermalcapture" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { unreadable += 1; continue }
            do { items.append(CaptureSummary(try load(id))) } catch { unreadable += 1 }
        }
        return (items.sorted { $0.savedAt > $1.savedAt }, unreadable)
    }
    public func update(_ id: UUID, presentation: CapturePresentation, previewPNG: Data) throws {
        var capture = try load(id)
        capture.presentation = presentation; capture.previewPNG = previewPNG; capture.modifiedAt = Date()
        try save(capture)
    }
    public func importCapture(_ data: Data) throws -> UUID {
        var capture = try ThermalCapture.decode(data)
        capture.id = UUID() // Import a copy, never overwrite an existing capture.
        try save(capture); return capture.id
    }
    public func delete(_ id: UUID) throws { try FileManager.default.removeItem(at: url(id)) }
}
