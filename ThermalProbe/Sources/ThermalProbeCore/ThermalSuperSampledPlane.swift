import Foundation

/// Display reconstruction, kept separately from original sensor measurements.
/// Fixed-size little-endian Float32 preserves the exact saved preview through recoloring.
public struct ThermalSuperSampledPlane: Codable, Sendable {
    public let width: Int
    public let height: Int
    public let celsiusFloat32LE: Data

    public init(celsius: [Float]) throws {
        guard celsius.count == 512*384, celsius.allSatisfy({ $0.isFinite }) else { throw CaptureFileError.invalidCapture }
        width = 512; height = 384
        var data = Data(count:celsius.count*4)
        data.withUnsafeMutableBytes { raw in
            for i in celsius.indices { raw.storeBytes(of:celsius[i].bitPattern.littleEndian,toByteOffset:i*4,as:UInt32.self) }
        }
        celsiusFloat32LE = data
    }
    public func values() throws -> [Float] {
        guard width == 512, height == 384, celsiusFloat32LE.count == 512*384*4 else { throw CaptureFileError.invalidCapture }
        let result = celsiusFloat32LE.withUnsafeBytes { raw in
            (0..<512*384).map { Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:$0*4,as:UInt32.self))) }
        }
        guard result.allSatisfy({ $0.isFinite }) else { throw CaptureFileError.invalidCapture }
        return result
    }
}
