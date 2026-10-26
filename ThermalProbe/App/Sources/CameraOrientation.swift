import SwiftUI
import ThermalProbeCore

/// Reads the scene orientation, including 180° transitions and window changes.
/// Face-up/face-down device notifications cannot accidentally rotate the image.
struct CameraOrientationReader: UIViewControllerRepresentable {
    let update: (ThermalOrientation) -> Void
    func makeUIViewController(context: Context) -> Reader { Reader(update: update) }
    func updateUIViewController(_ controller: Reader, context: Context) { controller.update = update }
    final class Reader: UIViewController {
        var update: (ThermalOrientation) -> Void
        private var last: ThermalOrientation?
        init(update: @escaping (ThermalOrientation) -> Void) { self.update = update; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); publish() }
        override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); publish() }
        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            coordinator.animate(alongsideTransition: { _ in self.publish() }, completion: { _ in self.publish() })
        }
        private func publish() {
            guard let scene = view.window?.windowScene else { return }
            let value: ThermalOrientation
            // The directly mounted P2 Pro sensor needs a 90° clockwise offset.
            // Compose it with interface rotation before image, touch and overlay layout.
            switch scene.interfaceOrientation {
            case .portrait: value = .clockwise
            case .landscapeLeft: value = .inverted
            case .portraitUpsideDown: value = .counterclockwise
            case .landscapeRight: value = .upright
            default: return
            }
            guard value != last else { return }; last = value
            DispatchQueue.main.async { self.update(value) }
        }
    }
}

/// Both live view and export use the same rotation and overlay coordinates.
struct ThermalCanvas: View, Animatable {
    let image: UIImage
    let picture: ThermalPicture?
    let orientation: ThermalOrientation
    let point: ThermalPixel
    let showExtrema: Bool
    let fahrenheit: Bool
    var size: CGSize
    var rotationDegrees: Double? = nil
    var region: ThermalRegion? = nil
    var mirrored = false
    var showOverlays = true
    var areaStatistics: ThermalRegionStatistics? = nil
    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { .init(angle, .init(size.width, size.height)) }
        set {
            rotationDegrees = newValue.first
            size = CGSize(width: newValue.second.first, height: newValue.second.second)
        }
    }
    private var angle: Double { rotationDegrees ?? Double(orientation.rawValue * 90) }
    private var radians: Double { angle * .pi / 180 }
    // Fit the rotated sensor rectangle at every intermediate angle, without stretching.
    private var sensorWidth: Double {
        let c = abs(cos(radians)), s = abs(sin(radians))
        return min(size.width / (c + 0.75 * s), size.height / (s + 0.75 * c))
    }
    private func position(_ pixel: ThermalPixel) -> CGPoint {
        position(sensorX: Double(pixel.x) + 0.5, sensorY: Double(pixel.y) + 0.5)
    }
    private func position(sensorX: Double, sensorY: Double) -> CGPoint {
        let x = (sensorX - 128) / 256 * sensorWidth
        let y = (sensorY - 96) / 256 * sensorWidth
        let displayX = x * cos(radians) - y * sin(radians)
        return CGPoint(x: size.width / 2 + (mirrored ? -displayX : displayX),
                       y: size.height / 2 + x * sin(radians) + y * cos(radians))
    }
    private func temperature(_ value: Double) -> String {
        String(format: "%.1f %@", fahrenheit ? value * 1.8 + 32 : value, fahrenheit ? "°F" : "°C")
    }
    var body: some View {
        ZStack(alignment: .topLeading) {
            // Enhanced rasters still need filtering at non-integral display sizes.
            // Keep native sensor pixels crisp, including when the image is rotated.
            Image(uiImage: image).resizable().interpolation((image.cgImage?.width ?? 0) >= 512 ? .high : .none)
                .frame(width: sensorWidth, height: sensorWidth * 0.75)
                .rotationEffect(.degrees(angle))
                .frame(width: size.width, height: size.height)
                .scaleEffect(x: mirrored ? -1 : 1, y: 1)
            if showOverlays, let picture {
                if let region {
                    // Trace pixel edges so even a one-pixel area has size, and all
                    // four corners follow the image during animated rotation.
                    Path { path in
                        path.move(to: position(sensorX: Double(region.x0), sensorY: Double(region.y0)))
                        path.addLine(to: position(sensorX: Double(region.x1 + 1), sensorY: Double(region.y0)))
                        path.addLine(to: position(sensorX: Double(region.x1 + 1), sensorY: Double(region.y1 + 1)))
                        path.addLine(to: position(sensorX: Double(region.x0), sensorY: Double(region.y1 + 1)))
                        path.closeSubpath()
                    }.stroke(.white, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .accessibilityIdentifier("measurementRegion")
                        .accessibilityLabel("Measurement area")
                }
                if showExtrema {
                    let hot = areaStatistics?.hot ?? picture.hot, cold = areaStatistics?.cold ?? picture.cold
                    marker(hot, value: picture.frame.celsius[hot.index], color: .orange, hot: true)
                    marker(cold, value: picture.frame.celsius[cold.index], color: .cyan, hot: false)
                }
                Image(systemName: "scope").font(.system(size: 32, weight: .ultraLight)).foregroundStyle(.white)
                    .shadow(color: .black, radius: 2).position(position(point))
                label(temperature(picture.frame.celsius[point.index]), color: .white)
                    .position(labelPosition(point, dx: 0, dy: -30))
                    .accessibilityIdentifier("spotMarkerTemperature")
            }
        }.frame(width: size.width, height: size.height).allowsHitTesting(false)
    }
    private func label(_ value: String, color: Color) -> some View {
        Text(value).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
            .foregroundStyle(color).padding(.horizontal, 7).padding(.vertical, 4)
            .background(.black.opacity(0.78), in: Capsule())
    }
    private func labelPosition(_ pixel: ThermalPixel, dx: Double, dy: Double) -> CGPoint {
        let p = position(pixel)
        return CGPoint(x: max(44, min(size.width-44, p.x + dx)), y: max(14, min(size.height-14, p.y + dy)))
    }
    private func marker(_ pixel: ThermalPixel, value: Double, color: Color, hot: Bool) -> some View {
        let p = position(pixel)
        return ZStack(alignment: .topLeading) {
            Image(systemName: "plus").font(.system(size: 14, weight: .bold)).foregroundStyle(color)
                .shadow(color: .black, radius: 2).position(p)
            label(temperature(value), color: color)
                .position(labelPosition(pixel, dx: p.x > size.width / 2 ? -46 : 46, dy: hot ? 18 : -18))
                .accessibilityIdentifier(hot ? "hotMarkerTemperature" : "coldMarkerTemperature")
        }
    }
}
