import Foundation

public struct ThermalFrame: Sendable {
    public static let width = 256
    public static let height = 192
    public let rawYUYV: Data
    public let receivedAt: Date
    public let transportMetadata: [String: String]
    public let celsius: [Double]
    public let minimum: Double
    public let maximum: Double
    public var center: Double { celsius[96 * 256 + 128] }

    /// Input must be packed YUYV/YUVS, unchanged by any RGB conversion, effects,
    /// scaling, or compression. The bottom 192 rows are uint16 Kelvin * 64.
    public init(yuyv: Data, bytesPerRow: Int = 512, receivedAt: Date = Date(), transportMetadata: [String: String] = [:]) throws {
        guard bytesPerRow >= 512, bytesPerRow <= Int.max / 384, yuyv.count >= bytesPerRow * 384 else { throw DecodeError.invalidSize }
        self.receivedAt = receivedAt; self.transportMetadata = transportMetadata
        if bytesPerRow == 512 { rawYUYV = Data(yuyv.prefix(196608)) }
        else {
            var packed = Data(); packed.reserveCapacity(196608)
            for row in 0..<384 { packed.append(yuyv[(row * bytesPerRow)..<(row * bytesPerRow + 512)]) }
            rawYUYV = packed
        }
        var values = [Double](); values.reserveCapacity(256 * 192)
        yuyv.withUnsafeBytes { buffer in
            let b = buffer.bindMemory(to: UInt8.self)
            for y in 192..<384 {
                for x in 0..<256 {
                    let offset = y * bytesPerRow + x * 2
                    let raw = UInt16(b[offset]) | UInt16(b[offset+1]) << 8
                    values.append(Double(raw) / 64 - 273.15)
                }
            }
        }
        celsius = values
        minimum = values.min()!
        maximum = values.max()!
    }
    public enum DecodeError: Error { case invalidSize }
}
