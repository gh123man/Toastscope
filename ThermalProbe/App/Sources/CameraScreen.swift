import SwiftUI
import ThermalProbeCore

private let accent = Color(red: 1, green: 0.73, blue: 0.39)
private let panel = Color(red: 0.075, green: 0.085, blue: 0.105)
extension Color {
    init(rgb: UInt32) { self.init(red: Double((rgb >> 16) & 255)/255, green: Double((rgb >> 8) & 255)/255, blue: Double(rgb & 255)/255) }
}

struct CameraScreen: View {
    @ObservedObject var model: CameraModel
    @State private var controls = false
    @State private var sharing = false
    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width > 950 && geometry.size.height > 520
            VStack(spacing: 16) {
                header
                if wide {
                    HStack(spacing: 20) {
                        viewfinder
                        VStack(alignment: .leading, spacing: 24) {
                            Text("TEMPERATURE").font(.caption.weight(.semibold)).tracking(2).foregroundStyle(.secondary)
                            measurement("SPOT", value: model.spotTemperature, color: accent, large: true)
                            Divider()
                            measurement("HOTTEST", value: model.picture?.frame.maximum, color: .orange)
                            measurement("COLDEST", value: model.picture?.frame.minimum, color: .cyan)
                            Spacer(minLength: 0)
                            Text("Tap or drag on the image to measure any point.").font(.subheadline).foregroundStyle(.secondary)
                            scaleButton
                        }.padding(24).frame(width: 228).background(panel, in: RoundedRectangle(cornerRadius: 24))
                    }
                } else {
                    viewfinder
                    HStack {
                        measurement("COLDEST", value: model.picture?.frame.minimum, color: .cyan)
                        Spacer()
                        measurement("SPOT", value: model.spotTemperature, color: accent)
                        Spacer()
                        measurement("HOTTEST", value: model.picture?.frame.maximum, color: .orange)
                    }.padding(.horizontal, 20)
                }
                paletteBar
                actionBar
                HStack(spacing: 8) {
                    Image(systemName: "cable.connector")
                    Text(model.demo ? "Demo · simulated temperatures" : model.status).lineLimit(2)
                    Spacer()
                    if model.picture != nil { Text("256 × 192").monospacedDigit().fixedSize() }
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
            }.padding(geometry.size.width > 700 ? 24 : 14)
        }
        .background(Color(red: 0.035, green: 0.043, blue: 0.058))
        .sheet(isPresented: $controls) { CameraControls(model: model) }
        .sheet(isPresented: $sharing) { if let url = model.shareURL { ShareSheet(items: [url]) } }
        .alert("Camera", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
        .onChange(of: model.shareURL) { _, url in if url != nil { sharing = true } }
    }
    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "viewfinder").font(.title2).foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("THERMAL").font(.headline).tracking(3)
                Text(model.live && !model.demo ? "P2 PRO · " + model.frameRate.components(separatedBy: " • ")[0] : "P2 PRO").font(.caption2.weight(.medium)).tracking(2).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(model.frozen ? accent : (model.live ? Color.green : Color.gray)).frame(width: 6, height: 6)
                Text(model.demo ? "DEMO" : model.frozen ? "FROZEN" : model.live ? "LIVE" : "OFFLINE").font(.caption.weight(.bold)).tracking(1)
            }.padding(.horizontal, 12).padding(.vertical, 9).background(.white.opacity(0.06), in: Capsule())
            Button { controls = true } label: { Image(systemName: "slider.horizontal.3").font(.title3).frame(width: 44, height: 44).background(panel, in: Circle()) }
                .accessibilityLabel("Camera controls and settings")
        }
    }
    private var viewfinder: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 24).fill(.black)
                if let image = model.image {
                    let width = min(max(1, geo.size.width - 60), geo.size.height * 4 / 3)
                    HStack(spacing: 12) {
                        ZStack(alignment: .topLeading) {
                            Image(uiImage: image).resizable().interpolation(.none).frame(width: width, height: width * 3/4)
                            if let picture = model.picture {
                                measurementOverlay(picture, size: CGSize(width: width, height: width*3/4))
                            }
                            if model.frozen || !model.live {
                                Text(model.frozen ? "FROZEN FRAME" : "LAST FRAME · DISCONNECTED")
                                    .font(.caption2.weight(.bold)).tracking(1).padding(10).background(.black.opacity(0.75), in: Capsule()).padding(12)
                            }
                        }
                        .frame(width: width, height: width * 3/4)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            model.point = ThermalPixel(normalizedX: value.location.x / width, normalizedY: value.location.y / (width * 3/4))
                        })
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("thermalImage").accessibilityLabel("Thermal image. Spot temperature \(model.temperature(model.spotTemperature))")
                        .accessibilityAction(named: "Measure center") { model.point = ThermalPixel(normalizedX: 0.5, normalizedY: 0.5) }
                        if let picture = model.picture { colorScale(picture).frame(width: 36, height: width * 3/4) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 20) {
                        Image(systemName: "cable.connector").font(.system(size: 44, weight: .light)).foregroundStyle(accent)
                        Text("A new way to see").font(.title2.weight(.medium))
                        Text("Connect your P2 Pro to this iPad.\nYour thermal image will appear here.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("Connect camera", action: model.scan).buttonStyle(.borderedProminent)
                        Button("Driver settings", action: model.openSettings).font(.subheadline)
                    }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }.frame(minHeight: 160)
    }
    private func measurementOverlay(_ picture: ThermalPicture, size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            if model.showExtrema {
                marker(picture.hot, size: size, color: .orange, symbol: "plus")
                marker(picture.cold, size: size, color: .cyan, symbol: "plus")
            }
            Image(systemName: "scope").font(.system(size: 32, weight: .ultraLight)).foregroundStyle(.white)
                .shadow(color: .black, radius: 2)
                .position(x: (Double(model.point.x)+0.5)/256*size.width, y: (Double(model.point.y)+0.5)/192*size.height)
            Text(model.temperature(model.spotTemperature)).font(.system(.subheadline, design: .rounded).weight(.semibold)).monospacedDigit()
                .padding(.horizontal, 9).padding(.vertical, 5).background(.black.opacity(0.75), in: Capsule())
                .position(x: max(54, min(size.width-54, (Double(model.point.x)+0.5)/256*size.width)),
                          y: max(18, min(size.height-18, (Double(model.point.y)+0.5)/192*size.height - 30)))
        }.allowsHitTesting(false)
    }
    private func marker(_ point: ThermalPixel, size: CGSize, color: Color, symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(color)
            .shadow(color: .black, radius: 2)
            .position(x: (Double(point.x)+0.5)/256*size.width, y: (Double(point.y)+0.5)/192*size.height)
    }
    private func colorScale(_ picture: ThermalPicture) -> some View {
        VStack(spacing: 8) {
            Text(model.temperature(picture.scale.upper, unit: false))
            RoundedRectangle(cornerRadius: 4).fill(LinearGradient(colors: picture.palette.stops.map(Color.init(rgb:)).reversed(), startPoint: .top, endPoint: .bottom)).frame(width: 8)
            Text(model.temperature(picture.scale.lower, unit: false))
            Text(model.unit).foregroundStyle(.secondary)
        }.font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.8)).padding(.vertical, 8)
    }
    private func measurement(_ title: String, value: Double?, color: Color, large: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) { Circle().fill(color).frame(width: 5, height: 5); Text(title).tracking(1.3) }.font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(model.temperature(value, unit: false)).font(.system(size: large ? 44 : 27, weight: .light, design: .rounded)).monospacedDigit()
                Text(model.unit).font(.subheadline).foregroundStyle(.secondary)
            }.minimumScaleFactor(0.6).lineLimit(1)
        }.accessibilityElement(children: .combine)
    }
    private var paletteBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(ThermalPalette.allCases, id: \.self) { palette in
                    Button { model.palette = palette } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 4).fill(LinearGradient(colors: palette.stops.map(Color.init(rgb:)), startPoint: .leading, endPoint: .trailing)).frame(width: 32, height: 22)
                            Text(palette.rawValue).font(.subheadline.weight(.medium)).fixedSize()
                        }.padding(10).background(model.palette == palette ? accent.opacity(0.12) : panel, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(model.palette == palette ? accent : .clear, lineWidth: 1))
                    }.buttonStyle(.plain).accessibilityAddTraits(model.palette == palette ? .isSelected : [])
                }
            }.padding(1)
        }.fixedSize(horizontal: false, vertical: true)
    }
    private var scaleButton: some View {
        Button(action: model.toggleScale) {
            Label(model.lockedScale == nil ? "Auto scale" : "Scale locked", systemImage: model.lockedScale == nil ? "lock.open" : "lock.fill")
        }.disabled(model.picture == nil).font(.subheadline)
    }
    private var actionBar: some View {
        HStack(spacing: 20) {
            Button(action: model.toggleFreeze) {
                Label(model.frozen ? "Resume" : "Freeze", systemImage: model.frozen ? "play.fill" : "pause.fill").frame(minWidth: 78, minHeight: 44)
            }.accessibilityIdentifier("freeze").disabled(model.image == nil).font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
            Button(action: model.saveSnapshot) {
                ZStack {
                    Circle().stroke(.white.opacity(0.8), lineWidth: 2).frame(width: 64, height: 64)
                    Circle().fill(accent).frame(width: 52, height: 52)
                    Image(systemName: "camera.fill").font(.title3).foregroundStyle(.black)
                }
            }.disabled(model.picture == nil).opacity(model.picture == nil ? 0.35 : 1).accessibilityLabel("Save and share annotated thermal capture")
            Spacer(minLength: 0)
            scaleButton.frame(minWidth: 100, minHeight: 44)
        }.padding(.horizontal, 12)
    }
}

struct SnapshotCard: View {
    let picture: ThermalPicture
    let palette: ThermalPalette
    let point: ThermalPixel
    let fahrenheit: Bool
    let demo: Bool
    private func label(_ c: Double) -> String { String(format: "%.1f %@", fahrenheit ? c*1.8+32 : c, fahrenheit ? "°F" : "°C") }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(demo ? "THERMAL / DEMO" : "THERMAL / P2 PRO").font(.title2.weight(.semibold)).tracking(3)
                Spacer(); Text(picture.capturedAt, style: .date); Text(picture.capturedAt, style: .time)
            }
            ZStack(alignment: .topLeading) {
                Image(uiImage: picture.image).resizable().interpolation(.none).frame(width: 960, height: 720)
                Image(systemName: "scope").font(.system(size: 36)).shadow(color: .black, radius: 3)
                    .position(x: (Double(point.x)+0.5)/256*960, y: (Double(point.y)+0.5)/192*720)
            }.frame(width: 960, height: 720)
            HStack {
                Text("MIN  \(label(picture.frame.minimum))")
                Spacer(); Text("SPOT  \(label(picture.frame.celsius[point.index]))").foregroundStyle(accent)
                Spacer(); Text("MAX  \(label(picture.frame.maximum))")
            }.font(.title2).monospacedDigit()
            HStack {
                Text("\(palette.rawValue) · Scale \(label(picture.scale.lower)) – \(label(picture.scale.upper))")
                Spacer(); Text("256 × 192")
            }.font(.subheadline).foregroundStyle(.gray)
            Text("Camera-reported temperatures · Absolute accuracy not independently calibrated").font(.caption).foregroundStyle(.gray)
        }.padding(32).background(Color(rgb: 0x10131b)).foregroundStyle(.white).environment(\.colorScheme, .dark)
    }
}
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
