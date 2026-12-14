import SwiftUI
import ThermalProbeCore

@main struct ScreenshotApp: App {
    @StateObject private var model = CameraModel()
    @State private var reviewing = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                if reviewing {
                    CaptureGalleryScreen(store: model.gallery)
                } else {
                    CameraScreen(model: model)
                }
            }
            .preferredColorScheme(.dark)
            .tint(Color(red: 1, green: 0.73, blue: 0.39))
            .task {
                do {
                    try await render()
                    exit(0)
                } catch {
                    print("Screenshot rendering failed: \(error)")
                    exit(1)
                }
            }
        }
    }

    // Never start capture. Seed the real camera and gallery with one simulated frame.
    private func render() async throws {
        precondition(model.demo)
        UIView.setAnimationsEnabled(false)
        let sample = try SampleScene()
        let frame = sample.frame
        model.selectPalette(.spectrum)
        let preview = ThermalRenderer.denoisedPreview(frame, reconstruction: nil)
        guard var picture = ThermalRenderer.render(frame, palette: .spectrum, scale: nil,
            reconstructedTemperatures: preview) else { throw CaptureFileError.invalidCapture }
        picture.image = sample.image
        model.picture = picture
        model.point = ThermalPixel(normalizedX: 0.62, normalizedY: 0.48)
        model.live = true

        var state = CapturePresentation(palette: .iron, scale: picture.scale, orientation: .upright,
            point: model.point, fahrenheit: false, showExtrema: true, usesSuperSampling: true)
        state.region = ThermalRegion(from: .init(normalizedX: 0.33, normalizedY: 0.37),
                                     to: .init(normalizedX: 0.75, normalizedY: 0.74))
        guard let recolored = ThermalRenderer.recolor(picture, palette: .iron, scale: picture.scale)
        else { throw CaptureFileError.invalidCapture }
        let thumbnail = try CaptureImageExporter.png(picture: recolored, presentation: state,
            demo: true, annotated: false, width: 256)
        let capture = ThermalCapture(frame: frame, capturedAt: frame.receivedAt, metadata: [:],
            demo: true, presentation: state, previewPNG: thumbnail,
            superSampled: try ThermalSuperSampledPlane(celsius: preview))
        try await model.gallery.save(capture)
        try await save("camera")
        model.gallery.path = [capture.id]
        reviewing = true
        try await save("gallery")
    }

    // The gallery loads its capture asynchronously. Wait for the colored
    // region in the sample so a loading indicator can't replace the image.
    private func save(_ name: String) async throws {
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(400))
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                  let window = scene.keyWindow, window.bounds.width > window.bounds.height,
                  model.gallery.latestThumbnail != nil else { continue }
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
            var complete = false
            let image = renderer.image { _ in
                complete = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            guard complete, let cgImage = image.cgImage, containsSample(cgImage),
                  let png = image.pngData() else { continue }
            try png.write(to: URL.documentsDirectory.appending(path: "\(name).png"), options: .atomic)
            return
        }
        print("Timed out waiting for the thermal image in \(name)")
        throw CaptureFileError.invalidCapture
    }

    private func containsSample(_ image: CGImage) -> Bool {
        guard let context = CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8,
            bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 24))
        // Both palettes show the flame against a blue background. Exclude
        // the toolbar and thumbnail so a loading gallery cannot pass.
        let center = (7...17).flatMap { y in (5...19).map { x in 4 * (y * 32 + x) } }
        let bright = center.filter { bytes[$0] > 115 || bytes[$0 + 1] > 115 }
        let blue = center.filter { Int(bytes[$0 + 2]) - Int(bytes[$0]) > 20 }
        return bright.count >= 10 && blue.count >= 30
    }
}
