import Foundation

/// Display reconstruction, kept separately from original sensor measurements.
/// Bounded little-endian Float32 preserves the exact saved image through recoloring.
public struct ThermalSuperSampledPlane: Codable, Sendable {
    public let width: Int
    public let height: Int
    public let celsiusFloat32LE: Data

    public init(celsius: [Float]) throws {
        guard let dimensions = Self.dimensions(forCount:celsius.count), celsius.allSatisfy({ $0.isFinite }) else { throw CaptureFileError.invalidCapture }
        width = dimensions.width; height = dimensions.height
        var data = Data(count:celsius.count*4)
        data.withUnsafeMutableBytes { raw in
            for i in celsius.indices { raw.storeBytes(of:celsius[i].bitPattern.littleEndian,toByteOffset:i*4,as:UInt32.self) }
        }
        celsiusFloat32LE = data
    }
    public static func dimensions(forCount count: Int) -> (width: Int, height: Int)? {
        switch count {
        case 512*384: return (512,384)
        case 1024*768: return (1024,768)
        default: return nil
        }
    }
    public func values() throws -> [Float] {
        guard (width == 512 && height == 384) || (width == 1024 && height == 768),
              celsiusFloat32LE.count == width*height*4 else { throw CaptureFileError.invalidCapture }
        let result = celsiusFloat32LE.withUnsafeBytes { raw in
            (0..<width*height).map { Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:$0*4,as:UInt32.self))) }
        }
        guard result.allSatisfy({ $0.isFinite }) else { throw CaptureFileError.invalidCapture }
        return result
    }
}
