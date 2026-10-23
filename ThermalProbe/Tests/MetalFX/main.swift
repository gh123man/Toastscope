import Foundation
import Metal
import CoreGraphics

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
}
guard TemporalPreviewUpscaler.isSupported else {
    print("SKIP: MetalFX temporal upscaling is unavailable on this Mac")
    exit(77)
}
guard let scaler = TemporalPreviewUpscaler() else { fatalError("Supported GPU failed to create scaler/shader/resources") }
func scene(dx: Int = 0, dy: Int = 0) -> [UInt8] {
    var bytes = [UInt8](repeating: 255, count: 256 * 192 * 4)
    for y in 0..<192 { for x in 0..<256 {
        // Deterministic textured scene; translating it has a unique local match.
        let sx = max(0, min(255, x - dx)), sy = max(0, min(191, y - dy))
        var seed = UInt32(sx + sy * 256 + 1) &* 747796405 &+ 2891336453
        seed = ((seed >> ((seed >> 28) + 4)) ^ seed) &* 277803737
        let value = UInt8(32 + (seed ^ (seed >> 22)) % 192)
        for c in 0..<3 { bytes[(y * 256 + x) * 4 + c] = value }
    } }
    return bytes
}
let time = Date()
func render(_ bytes: [UInt8], _ offset: Double, palette: String = "Iron", range: ClosedRange<Double> = 20...30) -> CGImage {
    guard let image = scaler.upscale(rgba: bytes, timestamp: time.addingTimeInterval(offset), palette: palette, range: range) else { fatalError("GPU execution failed") }
    require(image.width == 512 && image.height == 384, "Expected 2× output")
    return image
}
let original = scene()
_ = render(original, 0)
require(scaler.lastReset, "First frame must reset")
_ = render(original, 0.04)
require(!scaler.lastReset, "Static second frame must accumulate history")
var vector = [Float16](repeating: 0, count: 2)
vector.withUnsafeMutableBytes { scaler.motion.getBytes($0.baseAddress!, bytesPerRow: 4, from: MTLRegionMake2D(128, 96, 1, 1), mipmapLevel: 0) }
require(vector == [0, 0], "Static image must have zero motion")
_ = render(scene(dx: 2, dy: -3), 0.08)
vector.withUnsafeMutableBytes { scaler.motion.getBytes($0.baseAddress!, bytesPerRow: 4, from: MTLRegionMake2D(128, 96, 1, 1), mipmapLevel: 0) }
require(vector == [-2, 3], "Backward motion must be (-2,+3), got \(vector)")
var rejection: UInt8 = 255
scaler.reactive.getBytes(&rejection, bytesPerRow: 1, from: MTLRegionMake2D(128, 96, 1, 1), mipmapLevel: 0)
require(rejection == 0, "Exact translated match should retain history")
_ = render([UInt8](repeating: 255, count: original.count), 0.12)
scaler.reactive.getBytes(&rejection, bytesPerRow: 1, from: MTLRegionMake2D(128, 96, 1, 1), mipmapLevel: 0)
require(rejection == 255, "Scene cut must reject old history")
_ = render(original, 0.16, palette: "Arctic")
require(scaler.lastReset, "Palette change must reset")
_ = render(original, 0.20, palette: "Arctic", range: 10...40)
require(scaler.lastReset, "Large scale change must reset")
_ = render(original, 1, palette: "Arctic", range: 10...40)
require(scaler.lastReset, "Stream gap must reset")
_ = render(original, 1, palette: "Arctic", range: 10...40)
require(scaler.lastReset, "Duplicate/frozen input must reset")
scaler.reset()
_ = render(original, 1.04, palette: "Arctic", range: 10...40)
require(scaler.lastReset, "Explicit reset must discard history")
require(scaler.upscale(rgba: [], timestamp: time, palette: "Iron", range: 20...30) == nil, "Invalid input must fail safely")
let gray = [UInt8](repeating: 128, count: original.count).enumerated().map { $0.offset % 4 == 3 ? UInt8(255) : $0.element }
let flat = render(gray, 2)
let data = flat.dataProvider!.data! as Data
require(abs(Int(data[(192 * 512 + 256) * 4]) - 128) <= 5, "MetalFX must preserve midtone intensity")
require(data[(192 * 512 + 256) * 4 + 3] == 255, "Preview must remain opaque")
// Record a small synthetic benchmark; this is not an iPad performance claim.
let start = Date()
for i in 0..<10 { _ = render(scene(dx: i % 3), 3 + Double(i) * 0.04) }
print(String(format: "PASS: GPU output, backward motion, rejection, reset, invalid input, color; synthetic Mac render %.1f ms/frame", Date().timeIntervalSince(start) * 100))

// Subpixel tracking: a half-pixel rightward translation should produce fractional
// current-to-previous vectors, not just round every match to 0 or -1.
scaler.reset()
_ = render(original, 5)
var halfShift = original
for y in 0..<192 { for x in 1..<256 { for c in 0..<3 {
    let i = (y*256+x)*4+c
    halfShift[i] = UInt8((Int(original[i]) + Int(original[i-4]))/2)
} } }
_ = render(halfShift, 5.04)
var error = 0.0, fractional = 0, accepted = 0
for y in 80..<90 { for x in 120..<130 {
    vector.withUnsafeMutableBytes { scaler.motion.getBytes($0.baseAddress!, bytesPerRow: 4, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0) }
    scaler.reactive.getBytes(&rejection, bytesPerRow: 1, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
    if rejection < 128 {
        accepted += 1
        error += abs(Double(vector[0]) + 0.5)
        require(abs(Double(vector[0]) + 0.5) < 0.3 && abs(Double(vector[1])) < 0.3, "Confident motion must match the half-pixel translation")
        if abs(Double(vector[0]).rounded() - Double(vector[0])) > 0.05 { fractional += 1 }
    }
} }
require(fractional > 70, "Slow motion should use fractional alignment: \(fractional)/100")
require(accepted > 70, "Too few confident subpixel matches: \(accepted)")
require(error/Double(accepted) < 0.1, "Half-pixel motion error too high: \(error/Double(accepted))")
print(String(format: "PASS: subpixel alignment mean absolute error %.3f pixels", error/Double(accepted)))

guard let enhancer = PreviewEnhancer() else { fatalError("Could not create preview filters") }
func image(_ bytes: [UInt8]) -> CGImage {
    CGImage(width: 256, height: 192, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 1024,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
        provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}
func filtered(_ bytes: [UInt8], noise: Double, sharpness: Double) -> [UInt8] {
    guard let result = enhancer.process(image(bytes), settings: .init(noiseReduction: noise, sharpness: sharpness)) else { fatalError("Filter GPU execution failed") }
    return [UInt8](result.dataProvider!.data! as Data)
}
require(filtered(original, noise: 0, sharpness: 0) == original, "Off must be byte-identical")
require(filtered(gray, noise: 1, sharpness: 1) == gray, "Flat fields must not change")
var noisy = gray
for y in 0..<192 { for x in 0..<256 {
    let value = (x < 128 ? 70 : 190) + ((x*17+y*31) % 11) - 5
    for c in 0..<3 { noisy[(y*256+x)*4+c] = UInt8(value) }
} }
let smoothed = filtered(noisy, noise: 1, sharpness: 0)
var before = 0.0, after = 0.0
for y in 10..<180 { for x in 10..<120 {
    before += pow(Double(noisy[(y*256+x)*4])-70,2)
    after += pow(Double(smoothed[(y*256+x)*4])-70,2)
} }
require(after < before*0.6, "Noise reduction must reduce flat-area variance")
require(smoothed[(96*256+127)*4] < 80 && smoothed[(96*256+128)*4] > 180, "Denoising must preserve the strong boundary")
var softEdge = gray
for y in 0..<192 { for x in 0..<256 {
    let value = UInt8(60 + 140 / (1 + exp(-Double(x-128)/1.4)))
    for c in 0..<3 { softEdge[(y*256+x)*4+c] = value }
} }
let sharpened = filtered(softEdge, noise: 0, sharpness: 1)
let beforeContrast = Int(softEdge[(96*256+130)*4])-Int(softEdge[(96*256+126)*4])
let afterContrast = Int(sharpened[(96*256+130)*4])-Int(sharpened[(96*256+126)*4])
require(afterContrast > beforeContrast, "Sharpening must increase soft-edge contrast")
for y in 0..<192 { for x in 0..<256 {
    let value = sharpened[(y*256+x)*4]
    require(value >= 60 && value <= 200, "Sharpening must not introduce halos beyond the source range")
    require(sharpened[(y*256+x)*4+3] == 255, "Filtered pixels must remain opaque")
} }
require(enhancer.process(flat, settings: .init(noiseReduction: 0.3, sharpness: 0.35))?.width == 512, "Filters must also accept MetalFX output")
print("PASS: filter bypass, flat-field invariance, noise reduction, boundary preservation, sharpening contrast, halo limits and 2× input")
