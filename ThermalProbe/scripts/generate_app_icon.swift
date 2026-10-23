import AppKit
let size = 1024
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.setFillColor(NSColor(red: 0.035, green: 0.043, blue: 0.065, alpha: 1).cgColor)
context.fill(CGRect(x: 0, y: 0, width: size, height: size))
let colors: [NSColor] = [.init(red: 0.21, green: 0.10, blue: 0.34, alpha: 1), .init(red: 0.54, green: 0.14, blue: 0.37, alpha: 1), .init(red: 0.90, green: 0.29, blue: 0.24, alpha: 1), .init(red: 1, green: 0.57, blue: 0.27, alpha: 1), .init(red: 1, green: 0.80, blue: 0.43, alpha: 1), .init(red: 1, green: 0.96, blue: 0.83, alpha: 1)]
for (i, color) in colors.enumerated() {
    let inset = CGFloat(160+i*49)
    context.setFillColor(color.cgColor)
    context.fillEllipse(in: CGRect(x: inset, y: inset, width: 1024-inset*2, height: 1024-inset*2))
}
context.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor)
context.setLineWidth(12); context.setLineCap(.round)
for (x, y, sx, sy) in [(145.0,145.0,1.0,1.0),(879,145,-1,1),(145,879,1,-1),(879,879,-1,-1)] {
    context.move(to: CGPoint(x:x,y:y+sy*90)); context.addLine(to:CGPoint(x:x,y:y)); context.addLine(to:CGPoint(x:x+sx*90,y:y)); context.strokePath()
}
let image = NSBitmapImageRep(cgImage: context.makeImage()!)
try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
