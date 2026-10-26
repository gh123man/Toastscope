import Foundation

public enum ThermalVideoError: Error, LocalizedError {
    case invalid, unsupported, empty, storage, overloaded
    public var errorDescription: String? {
        switch self {
        case .invalid: return "This thermal recording is damaged or contains invalid data."
        case .unsupported: return "This recording needs a newer version of Thermal."
        case .empty: return "No thermal frames were recorded."
        case .storage: return "Recording stopped because storage is nearly full."
        case .overloaded: return "Recording stopped because storage could not keep up. Frames already saved are preserved."
        }
    }
}

public struct ThermalVideoHeader: Codable, Sendable {
    public let version: Int
    public let id: UUID
    public let createdAt: Date
    public let demo: Bool
    public let metadata: [String: String]
    public let initialPresentation: CapturePresentation
    public let previewPNG: Data
    public init(demo: Bool, metadata: [String: String], presentation: CapturePresentation, previewPNG: Data, createdAt: Date = Date()) {
        version = 1; id = UUID(); self.createdAt = createdAt; self.demo = demo
        self.metadata = metadata; initialPresentation = presentation; self.previewPNG = previewPNG
    }
    func validate() throws {
        guard version == 1 else { throw ThermalVideoError.unsupported }
        guard initialPresentation.valid, previewPNG.count <= 1_000_000,
              createdAt.timeIntervalSince1970.isFinite, metadata.count <= 100,
              metadata.allSatisfy({ $0.key.count < 200 && $0.value.count < 4000 }) else { throw ThermalVideoError.invalid }
    }
}

public struct ThermalVideoSample: Sendable {
    public let time: Double
    public let frame: ThermalFrame
    public let presentation: CapturePresentation
}

private let videoMagic = Data("THERMOV1".utf8)
private let planeBytes = 256 * 192 * 2
private let maxPresentationBytes = 64 * 1024
private func integerData<T: FixedWidthInteger>(_ value: T) -> Data {
    var little = value.littleEndian
    return withUnsafeBytes(of: &little) { Data($0) }
}
private func uint32(_ data: Data) -> UInt32 {
    data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
}
private func doubleValue(_ data: Data) -> Double {
    Double(bitPattern: data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) })
}
private func readExactly(_ handle: FileHandle, _ count: Int) throws -> Data {
    guard let data = try handle.read(upToCount: count), data.count == count else { throw ThermalVideoError.invalid }
    return data
}

/// Append-only stream. Each complete record is independently recoverable after
/// an interrupted write. Only the original little-endian UInt16 thermal plane is
/// stored; the camera's unrelated video plane is never substituted for temperatures.
/// Callers serialize access on a dedicated recording queue.
public final class ThermalVideoWriter {
    public let url: URL
    public let header: ThermalVideoHeader
    public private(set) var count = 0
    public private(set) var duration = 0.0
    private var handle: FileHandle?
    public init(url: URL, header: ThermalVideoHeader) throws {
        try header.validate(); self.url = url; self.header = header
        let data = try JSONEncoder().encode(header)
        guard data.count <= 2_000_000 else { throw ThermalVideoError.invalid }
        guard !FileManager.default.fileExists(atPath: url.path) else { throw ThermalVideoError.invalid }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var prefix = videoMagic; prefix.append(integerData(UInt32(data.count))); prefix.append(data)
        try prefix.write(to: url, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: url); try handle?.seekToEnd()
    }
    public func append(frame: ThermalFrame, time: Double, presentation: CapturePresentation) throws {
        guard let handle, time.isFinite, time >= 0, time <= 24 * 3600,
              count == 0 || time > duration, presentation.valid else { throw ThermalVideoError.invalid }
        let settings = try JSONEncoder().encode(presentation)
        guard settings.count <= maxPresentationBytes else { throw ThermalVideoError.invalid }
        var record = integerData(UInt32(12 + settings.count + planeBytes))
        record.append(integerData(time.bitPattern)); record.append(integerData(UInt32(settings.count)))
        record.append(settings); record.append(frame.rawYUYV.suffix(planeBytes))
        try handle.write(contentsOf: record)
        count += 1; duration = time
        if count % 25 == 0 { try handle.synchronize() }
    }
    public func finish() throws {
        try handle?.synchronize(); try handle?.close(); handle = nil
        if count == 0 { try? FileManager.default.removeItem(at: url); throw ThermalVideoError.empty }
    }
    deinit { try? handle?.close() }
}

/// A bounded-memory random-access reader. The index stores offsets/times only,
/// never an entire recording's pixel data. Each instance has a single owner.
public final class ThermalVideoReader {
    public let header: ThermalVideoHeader
    public let times: [Double]
    public let recoveredTail: Bool
    public var count: Int { times.count }
    public var duration: Double { (times.last ?? 0) + frameDuration }
    public var frameDuration: Double { times.count > 1 ? min(0.2, max(0.001, times[times.count-1] - times[times.count-2])) : 0.04 }
    private let handle: FileHandle
    private let offsets: [UInt64]
    public init(url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        do {
            let size = try handle.seekToEnd(); try handle.seek(toOffset: 0)
            guard try readExactly(handle, 8) == videoMagic else { throw ThermalVideoError.unsupported }
            let length = Int(uint32(try readExactly(handle, 4)))
            guard length > 0, length <= 2_000_000 else { throw ThermalVideoError.invalid }
            let header = try JSONDecoder().decode(ThermalVideoHeader.self, from: readExactly(handle, length))
            try header.validate()
            var offsets: [UInt64] = [], times: [Double] = [], recovered = false
            var cursor = UInt64(12 + length)
            while cursor < size {
                guard size - cursor >= 4 else { recovered = true; break }
                try handle.seek(toOffset: cursor)
                let length = Int(uint32(try readExactly(handle, 4)))
                guard length >= planeBytes + 12, length <= planeBytes + 12 + maxPresentationBytes else { throw ThermalVideoError.invalid }
                guard size - cursor - 4 >= UInt64(length) else { recovered = true; break }
                let time = doubleValue(try readExactly(handle, 8))
                let settingsLength = Int(uint32(try readExactly(handle, 4)))
                guard time.isFinite, time >= 0, time <= 24 * 3600,
                      times.last.map({ time > $0 }) ?? true,
                      settingsLength == length - 12 - planeBytes,
                      offsets.count < 2_160_000 else { throw ThermalVideoError.invalid }
                offsets.append(cursor + 4); times.append(time)
                cursor += UInt64(length + 4)
            }
            guard !offsets.isEmpty else { throw ThermalVideoError.empty }
            self.handle = handle; self.header = header; self.offsets = offsets
            self.times = times; recoveredTail = recovered
        } catch { try? handle.close(); throw error }
    }
    public func sample(at index: Int) throws -> ThermalVideoSample {
        guard offsets.indices.contains(index) else { throw ThermalVideoError.invalid }
        try handle.seek(toOffset: offsets[index])
        let time = doubleValue(try readExactly(handle, 8))
        let settingsLength = Int(uint32(try readExactly(handle, 4)))
        guard settingsLength <= maxPresentationBytes else { throw ThermalVideoError.invalid }
        let settings = try JSONDecoder().decode(CapturePresentation.self, from: readExactly(handle, settingsLength))
        guard settings.valid else { throw ThermalVideoError.invalid }
        // ThermalFrame remains the common measurement/reconstruction API. Its
        // unused video plane is zero-filled, never claimed to be original video.
        var bytes = Data(repeating: 0, count: planeBytes)
        bytes.append(try readExactly(handle, planeBytes))
        let frame = try ThermalFrame(yuyv: bytes, receivedAt: header.createdAt.addingTimeInterval(time),
            transportMetadata: ["sequence": String(index), "source": "Recorded temperature plane"])
        return ThermalVideoSample(time: time, frame: frame, presentation: settings)
    }
    deinit { try? handle.close() }
}

public struct ThermalVideoSummary: Identifiable, Sendable {
    public let id: UUID
    public let url: URL
    public let header: ThermalVideoHeader
    public let duration: Double
    public let count: Int
    public let recovered: Bool
    public init(url: URL) throws {
        let reader = try ThermalVideoReader(url: url)
        self.url = url; header = reader.header; id = reader.header.id
        duration = reader.duration; count = reader.count; recovered = reader.recoveredTail
    }
}

public actor ThermalVideoRepository {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }
    public func list() throws -> [ThermalVideoSummary] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "thermalvideo" }.compactMap { try? ThermalVideoSummary(url: $0) }
            .sorted { $0.header.createdAt > $1.header.createdAt }
    }
    public func delete(_ item: ThermalVideoSummary) throws {
        guard item.url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else { throw ThermalVideoError.invalid }
        try FileManager.default.removeItem(at: item.url)
    }
    public func importVideo(_ source: URL) throws {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let reader = try ThermalVideoReader(url: source)
        // Validate every record before importing; copy through the writer to give
        // the recording a new identity and discard any incomplete trailing record.
        let header = ThermalVideoHeader(demo: reader.header.demo, metadata: reader.header.metadata,
            presentation: reader.header.initialPresentation, previewPNG: reader.header.previewPNG, createdAt: reader.header.createdAt)
        let target = directory.appendingPathComponent(header.id.uuidString).appendingPathExtension("thermalvideo")
        do {
            let writer = try ThermalVideoWriter(url: target, header: header)
            for index in 0..<reader.count {
                let sample = try reader.sample(at: index)
                try writer.append(frame: sample.frame, time: sample.time, presentation: sample.presentation)
            }
            try writer.finish()
        } catch { try? FileManager.default.removeItem(at: target); throw error }
    }
}
