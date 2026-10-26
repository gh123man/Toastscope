import SwiftUI
import ThermalProbeCore

private let accent = Color(red: 1, green: 0.73, blue: 0.39)
private let panel = Color(red: 0.075, green: 0.085, blue: 0.105)
extension Color {
    init(rgb: UInt32) { self.init(red: Double((rgb >> 16) & 255)/255, green: Double((rgb >> 8) & 255)/255, blue: Double(rgb & 255)/255) }
}

struct CameraScreen: View {
    @ObservedObject var model: CameraModel
    @ObservedObject private var gallery: CaptureGalleryStore
    init(model: CameraModel) { self.model = model; self.gallery = model.gallery }
    @ObservedObject private var palettes = PaletteStore.shared
    @State private var addingPalette = false
    @State private var managingPalettes = false
    @State private var editingScale = false
    @State private var typingScaleValue = false
    @State private var cloningPalette: ThermalPalette?
    @State private var editingPalette: ThermalPalette?
    @Namespace private var fullscreenTransition
    @State private var controls = false
    @State private var modalControls = false
    @State private var fullscreen = false
    @State private var shutterCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width > 950 && (geometry.size.height > 520 || typingScaleValue)
            let useModalSettings = geometry.size.width > geometry.size.height || geometry.size.width < 800 || geometry.size.height < 700
            ZStack {
            if fullscreen {
                fullscreenCamera
            } else {
            VStack(spacing: 16) {
                header(useModalSettings: useModalSettings)
                if wide || (controls && geometry.size.width > 700) {
                    GeometryReader { content in
                        let sidebarWidth = controls ? min(360, geometry.size.width * 0.42) : 228
                        let legendWidth = model.picture == nil ? 0 : (editingScale ? 168 : ScaleRangeEditor.compactWidth(for: model)) + 12
                        let availableWidth = max(1, content.size.width - sidebarWidth - 20)
                        let fittedWidth = model.image == nil ? availableWidth : min(availableWidth, content.size.height * model.displayOrientation.aspectRatio + legendWidth)
                        HStack(spacing: 20) {
                            viewfinder.frame(width: fittedWidth)
                            if controls {
                                controlsPanel.frame(width: sidebarWidth)
                            } else {
                                ScrollView {
                                VStack(alignment: .leading, spacing: 24) {
                                    Text("TEMPERATURE").font(.caption.weight(.semibold)).tracking(2).foregroundStyle(.secondary)
                                    measurement("SPOT", value: model.spotTemperature, color: accent, large: true)
                                    Divider()
                                    measurement(model.measurementRegion == nil ? "HOTTEST" : "AREA HIGH", value: model.maximumTemperature, color: .orange)
                                    measurement(model.measurementRegion == nil ? "COLDEST" : "AREA LOW", value: model.minimumTemperature, color: .cyan)
                                    Divider()
                                    TemperatureHistogram(picture: model.live ? model.picture : nil,
                                        fahrenheit: model.fahrenheit, frozen: model.frozen)
                                }.padding(24)
                                }.frame(width: sidebarWidth).background(panel, in: RoundedRectangle(cornerRadius: 24))
                            }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    viewfinder
                    if !typingScaleValue {
                        HStack {
                            measurement(model.measurementRegion == nil ? "COLDEST" : "AREA LOW", value: model.minimumTemperature, color: .cyan)
                            Spacer()
                            measurement("SPOT", value: model.spotTemperature, color: accent)
                            Spacer()
                            measurement(model.measurementRegion == nil ? "HOTTEST" : "AREA HIGH", value: model.maximumTemperature, color: .orange)
                        }.padding(.horizontal, 20)
                        if !controls {
                            TemperatureHistogram(picture: model.live ? model.picture : nil,
                                fahrenheit: model.fahrenheit, frozen: model.frozen, compact: true)
                                .padding(.horizontal, 20)
                        }
                    }
                }
                if !typingScaleValue {
                    paletteBar
                    actionBar
                    HStack(spacing: 8) {
                        Image(systemName: "cable.connector")
                        Text((model.frozen ? "Frozen frame · " : "") + (model.demo ? "Demo · simulated temperatures" : (!model.live && model.image != nil ? "Last frame · " : "") + model.status)).lineLimit(2)
                        Spacer()
                        if model.picture != nil { Text("256 × 192").monospacedDigit().fixedSize() }
                    }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
                }
            }.padding(geometry.size.width > 700 ? 24 : 14)
            }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: useModalSettings) { _, useModal in
                if useModal && controls {
                    controls = false
                    modalControls = true
                }
            }
        }
        .background(Color(red: 0.035, green: 0.043, blue: 0.058))
        .statusBarHidden(fullscreen)
        .persistentSystemOverlays(fullscreen ? .hidden : .automatic)
        .task { await gallery.refresh() }
        .task(id: model.live && model.picture != nil) {
            await model.refreshAutomaticCalibration()
        }
        .sheet(isPresented: $modalControls) {
            CameraControls(model: model, onClose: { modalControls = false })
                .accessibilityIdentifier("cameraControlsModal")
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .alert("Camera", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                    Button("OK", role: .cancel) { model.error = nil }
                } message: { Text(model.error ?? "") }
        }
        .sheet(isPresented: $addingPalette) { PaletteCreator(store: palettes) }
        .sheet(item: $cloningPalette) { PaletteCreator(store: palettes, source: $0) }
        .sheet(item: $editingPalette) { PaletteCreator(store: palettes, editing: $0) }
        .sheet(isPresented: $managingPalettes) { PaletteManager(store: palettes) }
        .fullScreenCover(isPresented: $model.showGallery) { CaptureGalleryScreen(store: model.gallery) }
        .background(CameraOrientationReader { model.orientation = $0 }.allowsHitTesting(false))
        .alert("Camera", isPresented: Binding(get: { model.error != nil && !modalControls }, set: { if !$0 && !modalControls { model.error = nil } })) {
            Button("OK", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }

    }
    // Different identities under Reduce Motion retain the crossfade without spatial movement.
    private func transitionID(_ name: String) -> String {
        reduceMotion ? "\(name)-\(fullscreen)" : name
    }
    private var fullscreenButton: some View {
        Button {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.16) : .easeInOut(duration: 0.38)) {
                if !fullscreen { controls = false }
                fullscreen.toggle()
            }
        } label: {
            Image(systemName: fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.title3).frame(width: 44, height: 44)
                .background(.black.opacity(0.55), in: Circle())
        }.accessibilityIdentifier("toggleFullscreen")
            .accessibilityLabel(fullscreen ? "Exit fullscreen" : "Enter fullscreen")
    }
    private var fullscreenCamera: some View {
        ZStack {
            viewfinder.ignoresSafeArea()
            VStack {
                LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom).frame(height: 120)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom).frame(height: 150)
            }.ignoresSafeArea().allowsHitTesting(false)
            VStack {
                HStack(spacing: 12) {
                    rotateButton
                    mirrorButton
                    Spacer()
                    fullscreenButton
                }
                HStack {
                    if model.demo || model.frozen {
                        Text(model.demo ? "Demo · simulated temperatures" : "Frozen frame")
                            .font(.caption).padding(8).background(.black.opacity(0.55), in: Capsule())
                    }
                    Spacer()
                }.allowsHitTesting(false)
                Spacer()
                VStack(spacing: 8) {
                    captureModeControl
                    ZStack {
                    HStack {
                        cameraMenu
                        Spacer()
                        galleryButton.padding(8).background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 16))
                    }
                    captureButton.background(.black.opacity(0.45), in: Circle())
                    }.frame(height: 76)
                }.frame(height: 116)
            }.padding(20)
        }.background(.black)
    }
    private var controlsPanel: some View {
        CameraControls(model: model, onClose: { controls = false })
            .background(panel, in: RoundedRectangle(cornerRadius: 24))
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .accessibilityIdentifier("cameraControlsPanel")
    }
    private func header(useModalSettings: Bool) -> some View {
        HStack(spacing: 12) {
            Image("ToastscopeMark").resizable().scaledToFit().frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 9)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Toastscope").font(.headline)
                Text(model.demo ? "Thermal camera · Demo" : model.live ? "Thermal camera · " + model.frameRate.components(separatedBy: " • ")[0] : "Thermal camera")
                    .font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            rotateButton
            mirrorButton
            fullscreenButton
            Button {
                if useModalSettings { modalControls = true }
                else { controls.toggle() }
            } label: { Image(systemName: "slider.horizontal.3").font(.title3).frame(width: 44, height: 44).background(panel, in: Circle()) }
                .accessibilityLabel("Camera controls and settings")
        }
    }
    private var viewfinder: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: fullscreen ? 0 : 24).fill(.black)
                if let image = model.image {
                    let orientation = model.displayOrientation
                    let scaleWidth = editingScale ? 168 : ScaleRangeEditor.compactWidth(for: model)
                    let scaleSpace: CGFloat = model.picture == nil || (fullscreen && !editingScale) ? 0 : scaleWidth + 12
                    let width = min(max(1, geo.size.width - scaleSpace), geo.size.height * orientation.aspectRatio)
                    let height = width / orientation.aspectRatio
                    HStack(spacing: 12) {
                        ZStack(alignment: .topLeading) {
                            ThermalCanvas(image: image, picture: model.picture, orientation: orientation,
                                point: model.point, showExtrema: model.showExtrema, fahrenheit: model.fahrenheit,
                                size: CGSize(width: width, height: height), rotationDegrees: model.displayRotationDegrees,
                                region: model.measurementRegion, mirrored: model.mirrored,
                                showOverlays: model.showOverlays, areaStatistics: model.areaStatistics)

                        }
                        .frame(width: width, height: height)
                        .clipShape(RoundedRectangle(cornerRadius: fullscreen ? 0 : 12))
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            let end = orientation.sensorPixel(x: value.location.x / width, y: value.location.y / height, mirrored: model.mirrored)
                            if model.drawingArea {
                                let start = orientation.sensorPixel(x: value.startLocation.x / width, y: value.startLocation.y / height, mirrored: model.mirrored)
                                model.measurementRegion = ThermalRegion(from: start, to: end)
                            } else { model.point = end }
                        }.onEnded { _ in model.drawingArea = false })
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("thermalImage").accessibilityLabel("Thermal image. Spot temperature \(model.temperature(model.spotTemperature))")
                        .accessibilityValue("\(model.measurementRegion == nil ? "Entire image" : "Selected area"). Low \(model.temperature(model.minimumTemperature)); high \(model.temperature(model.maximumTemperature)). Color range \(model.temperature(model.picture?.scale.lower)) to \(model.temperature(model.picture?.scale.upper))")
                        .accessibilityAction(named: "Measure center") { model.point = ThermalPixel(normalizedX: 0.5, normalizedY: 0.5) }
                        if !fullscreen, model.picture != nil {
                            inlineScale.frame(width: scaleWidth, height: max(editingScale ? 268 : 280, height))
                        } else if fullscreen && editingScale {
                            Color.clear.frame(width: 168)
                        }
                    }.animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: model.imageRotationSteps)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .blur(radius: model.live ? 0 : 18)
                        .opacity(model.live ? 1 : 0.45)
                        .allowsHitTesting(model.live)
                        .accessibilityHidden(!model.live)
                }
                if !model.live {
                    VStack(spacing: 14) {
                        if model.connecting {
                            ProgressView().controlSize(.large).tint(.white)
                                .accessibilityIdentifier("cameraConnectingSpinner")
                            Text("Loading camera…")
                        } else {
                            Text("Camera disconnected")
                            Button("Retry", action: model.scan).buttonStyle(.bordered)
                        }
                    }.font(.subheadline).foregroundStyle(.secondary)
                        .padding(24).accessibilityIdentifier("cameraConnectionStatus")
                }
                if fullscreen, model.live, model.picture != nil {
                    HStack {
                        Spacer()
                        inlineScale.frame(width: editingScale ? 168 : ScaleRangeEditor.compactWidth(for: model), height: min(editingScale ? 400 : 320, max(editingScale ? 268 : 280, geo.size.height - 180)))
                            .padding(6)
                            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                    }.padding(.trailing, 12)
                }
                Rectangle().fill(.white)
                    .keyframeAnimator(initialValue: 0.0, trigger: shutterCount) { content, opacity in
                        content.opacity(opacity)
                    } keyframes: { _ in
                        LinearKeyframe(reduceMotion ? 0.08 : 0.2, duration: 0.04)
                        LinearKeyframe(0.0, duration: 0.22)
                    }
                    .allowsHitTesting(false).accessibilityHidden(true)
            }.clipShape(RoundedRectangle(cornerRadius: fullscreen ? 0 : 24))
        }.frame(minHeight: editingScale ? 268 : 280)
            .matchedGeometryEffect(id: transitionID("viewfinder"), in: fullscreenTransition)
    }
    private var inlineScale: some View {
        ScaleRangeEditor(model: model, editing: $editingScale, typing: $typingScaleValue)
    }
    private func measurement(_ title: String, value: Double?, color: Color, large: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) { Circle().fill(color).frame(width: 5, height: 5); Text(title).tracking(1.3) }.font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(model.temperature(model.live ? value : nil, unit: false)).font(.system(size: large ? 44 : 27, weight: .light, design: .rounded)).monospacedDigit()
                Text(model.unit).font(.subheadline).foregroundStyle(.secondary)
            }.minimumScaleFactor(0.6).lineLimit(1)
        }.accessibilityElement(children: .combine)
    }
    private var paletteBar: some View {
        HStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(palettes.collection.palettes) { palette in
                            Button { model.selectPalette(palette) } label: {
                                HStack(spacing: 8) {
                                    RoundedRectangle(cornerRadius: 4).fill(LinearGradient(colors: palette.stops.map(Color.init(rgb:)), startPoint: .leading, endPoint: .trailing)).frame(width: 32, height: 22)
                                    Text(palette.name).font(.subheadline.weight(.medium)).fixedSize()
                                }.padding(10).background(model.palette == palette ? accent.opacity(0.12) : panel, in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(model.palette == palette ? accent : .clear, lineWidth: 1))
                            }.buttonStyle(.plain).accessibilityAddTraits(model.palette == palette ? .isSelected : [])
                            .id(palette.id)
                            .contextMenu {
                                Button("Manage palettes", systemImage: "slider.horizontal.3") { managingPalettes = true }
                                if palette.isCustom {
                                    Button("Edit palette", systemImage: "pencil") { editingPalette = palette }
                                    Button("Delete palette", systemImage: "trash", role: .destructive) { palettes.remove(palette.id) }
                                } else {
                                    Button("Clone palette", systemImage: "square.on.square") { cloningPalette = palette }
                                }
                            }
                        }
                        Button { addingPalette = true } label: {
                            Image(systemName: "plus").frame(width: 44, height: 44)
                                .background(panel, in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).accessibilityLabel("Add palette").accessibilityIdentifier("addPalette")
                    }.padding(1)
                }.fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("paletteStrip")
                    .onAppear { proxy.scrollTo(palettes.collection.selectedID, anchor: .center) }
                    .onChange(of: palettes.collection.selectedID) { _, id in
                        withAnimation { proxy.scrollTo(id, anchor: .center) }
                    }
            }
            Button { managingPalettes = true } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel("Manage palettes").accessibilityIdentifier("managePalettes")
        }
    }
    private var galleryButton: some View {
        Button { gallery.path = []; model.showGallery = true } label: {
            VStack(spacing: 4) {
                Group {
                    if let image = gallery.latestThumbnail {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 10).fill(panel)
                            .overlay(Image(systemName: "photo.on.rectangle.angled").font(.title3).foregroundStyle(.secondary))
                    }
                }.frame(width: 62, height: 52).clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.3), lineWidth: 1))
                Text("Gallery").font(.caption2.weight(.medium))
            }
        }.disabled(model.recording || model.finishingRecording).buttonStyle(.plain)
            .keyframeAnimator(initialValue: 1.0, trigger: model.savedCaptureCount) { content, scale in
                content.scaleEffect(reduceMotion ? 1 : scale)
            } keyframes: { _ in
                CubicKeyframe(1.16, duration: 0.12)
                SpringKeyframe(1.0, duration: 0.32)
            }
            .matchedGeometryEffect(id: transitionID("gallery"), in: fullscreenTransition)
            .accessibilityIdentifier("openGallery")
            .accessibilityLabel(gallery.items.isEmpty && gallery.videos.isEmpty ? "Gallery. No captures yet" : "Gallery. Most recent capture")
    }
    private var captureModeControl: some View {
        Group {
            if model.recording || model.finishingRecording {
                Text(model.finishingRecording ? "Saving…" : "● " + videoTime(model.recordingElapsed))
                    .font(.caption.monospacedDigit()).foregroundStyle(.red).accessibilityIdentifier("recordingStatus")
            } else {
                CaptureModePicker(video: $model.videoMode).frame(width: 146, height: 32)
            }
        }.frame(height: 32)
    }
    private var captureButton: some View {
            Button {
                if model.videoMode { model.toggleRecording() }
                else { shutterCount += 1; model.saveSnapshot() }
            } label: {
                ZStack {
                    Circle().stroke(.white.opacity(0.8), lineWidth: 2).frame(width: 64, height: 64)
                    if model.recording {
                        RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 28, height: 28)
                    } else {
                        Circle().fill(model.videoMode ? .red : accent).frame(width: 52, height: 52)
                        Image(systemName: model.videoMode ? "video.fill" : "camera.fill").font(.title3).foregroundStyle(model.videoMode ? .white : .black)
                    }
                }
            }.disabled(model.finishingRecording || (model.videoMode ? (!model.recording && !model.canStartRecording) : (model.picture == nil || model.savingCapture)))
                .accessibilityLabel(model.videoMode ? (model.recording ? "Stop recording" : "Start thermal recording") : "Save thermal capture to gallery")
                .accessibilityIdentifier(model.videoMode ? "recordVideo" : "saveCapture")
                .accessibilityValue(model.videoMode ? "\(model.recordingFrames) frames" : "\(model.savedCaptureCount) captures saved")
            .matchedGeometryEffect(id: transitionID("capture"), in: fullscreenTransition)
    }
    private var rotateButton: some View {
        Button(action: model.rotateImage) {
            Image(systemName: "rotate.right").font(.title3)
                .frame(width: 44, height: 44)
                .background(fullscreen ? .black.opacity(0.55) : panel, in: Circle())
        }.disabled(model.image == nil).accessibilityIdentifier("rotateImage")
            .accessibilityLabel("Rotate clockwise. Current rotation \(model.imageRotation.rawValue * 90) degrees")
    }
    private var mirrorButton: some View {
        Button(action: model.toggleMirror) {
            Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right").font(.title3)
                .frame(width: 44, height: 44)
                .background(model.mirrored ? accent.opacity(0.3) : .black.opacity(0.55), in: Circle())
        }.disabled(model.image == nil).accessibilityIdentifier("mirrorImage")
            .accessibilityLabel(model.mirrored ? "Turn off mirroring" : "Mirror image horizontally")
            .accessibilityAddTraits(model.mirrored ? .isSelected : [])
    }
    private var cameraMenu: some View {
        CameraQuickControls(model: model, fullscreen: fullscreen).fixedSize()
    }
    private var actionBar: some View {
        VStack(spacing: 8) {
            captureModeControl
            ZStack {
            HStack {
                cameraMenu
                Spacer()
                galleryButton
            }
            captureButton
            }.frame(height: 76)
        }.frame(height: 116).padding(.horizontal, 12)
    }

}

// Do not reapply selection on every preview frame while a finger is tracking.
private struct CaptureModePicker: UIViewRepresentable {
    @Binding var video: Bool
    final class Coordinator: NSObject {
        var selection: Binding<Bool>
        var lastValue: Bool?
        init(_ selection: Binding<Bool>) { self.selection = selection }
        @objc func changed(_ sender: UISegmentedControl) { selection.wrappedValue = sender.selectedSegmentIndex == 1 }
    }
    func makeCoordinator() -> Coordinator { Coordinator($video) }
    func makeUIView(context: Context) -> UISegmentedControl {
        let view = UISegmentedControl(items: ["Photo", "Video"])
        view.accessibilityIdentifier = "captureMode"
        view.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return view
    }
    func updateUIView(_ view: UISegmentedControl, context: Context) {
        context.coordinator.selection = $video
        guard context.coordinator.lastValue != video else { return }
        context.coordinator.lastValue = video
        view.selectedSegmentIndex = video ? 1 : 0
    }
}

// Keep a persistent native menu and update its actions only when control state
// changes. Replacing a presented SwiftUI Menu during live frames interrupts taps.
private struct CameraQuickControls: UIViewRepresentable {
    let model: CameraModel
    let fullscreen: Bool
    private let state: ControlState

    struct ControlState: Equatable {
        let frozen: Bool
        let recording: Bool
        let hasImage: Bool
        let hasTemperatures: Bool
        let superSampling: Bool
        let automaticCalibration: UInt16?
        let canControl: Bool
        let drawingArea: Bool
        let hasArea: Bool
        let showOverlays: Bool
        let scaleLocked: Bool
    }

    init(model: CameraModel, fullscreen: Bool) {
        self.model = model
        self.fullscreen = fullscreen
        state = ControlState(frozen: model.frozen, recording: model.recording || model.finishingRecording, hasImage: model.image != nil,
            hasTemperatures: model.picture != nil, superSampling: model.burstSuperResolution,
            automaticCalibration: model.shutter[.enabled], canControl: model.canControl,
            drawingArea: model.drawingArea, hasArea: model.measurementRegion != nil,
            showOverlays: model.showOverlays, scaleLocked: model.lockedScale != nil)
    }

    final class Coordinator {
        var state: ControlState?
        var fullscreen: Bool?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.showsMenuAsPrimaryAction = true
        button.accessibilityIdentifier = "cameraMenu"
        button.accessibilityLabel = "Camera actions"
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        guard context.coordinator.state != state || context.coordinator.fullscreen != fullscreen else { return }
        context.coordinator.state = state
        context.coordinator.fullscreen = fullscreen
        var configuration = UIButton.Configuration.plain()
        configuration.attributedTitle = AttributedString("Controls", attributes: AttributeContainer([
            .font: UIFont.preferredFont(forTextStyle: .subheadline)]))
        configuration.attributedSubtitle = AttributedString("\(state.frozen ? "Frozen" : "Live") · \(state.scaleLocked ? "Locked" : "Auto")",
            attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: .caption2), .foregroundColor: UIColor.secondaryLabel]))
        configuration.image = UIImage(systemName: "ellipsis.circle")
        configuration.imagePadding = 6
        configuration.titleAlignment = .leading
        configuration.titlePadding = 4
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        configuration.baseForegroundColor = UIColor(accent)
        configuration.background.backgroundColor = fullscreen ? UIColor.black.withAlphaComponent(0.55) : UIColor(panel)
        configuration.background.cornerRadius = 14
        button.configuration = configuration
        button.accessibilityValue = "\(state.frozen ? "Frozen" : "Live"). \(state.scaleLocked ? "Scale locked" : "Automatic scale")"

        func action(_ title: String, _ symbol: String, _ id: String,
                    enabled: Bool = true, checked: Bool? = nil, perform: @escaping () -> Void) -> UIAction {
            let item = UIAction(title: title, image: UIImage(systemName: symbol),
                attributes: enabled ? [] : .disabled, state: checked == true ? .on : .off) { _ in perform() }
            item.accessibilityIdentifier = id
            return item
        }
        let freeze = action(state.frozen ? "Resume" : "Freeze", state.frozen ? "play.fill" : "pause.fill", "freeze",
                            enabled: state.hasImage && !state.recording, perform: model.toggleFreeze)
        let sampling = action("Super sampling", "square.stack.3d.up", "quickSuperSampling", checked: state.superSampling) {
            model.burstSuperResolution.toggle()
        }
        let calibration = action("Auto-calibration", "camera.aperture", "quickAutoCalibration",
            enabled: state.canControl && state.automaticCalibration != nil, checked: state.automaticCalibration.map { $0 != 0 }) {
            model.setShutter(.enabled, value: (model.shutter[.enabled] ?? 0) == 0 ? 1 : 0)
        }
        let recenter = action("Re-center crosshair", "scope", "recenterCrosshair", enabled: state.hasTemperatures) {
            model.point = ThermalPixel(normalizedX: 0.5, normalizedY: 0.5)
        }
        let area: UIMenuElement
        if state.drawingArea {
            area = action("Cancel area", "xmark.rectangle", "measurementArea", enabled: state.hasTemperatures) {
                model.drawingArea = false
            }
        } else if state.hasArea {
            area = UIMenu(title: "Area", image: UIImage(systemName: "rectangle.inset.filled"), children: [
                action("Draw new area", "rectangle.dashed", "drawNewArea", enabled: state.hasTemperatures, perform: model.beginDrawingArea),
                action("Clear area", "xmark", "clearArea", enabled: state.hasTemperatures, perform: model.clearMeasurementArea)
            ])
            area.accessibilityIdentifier = "measurementArea"
        } else {
            area = action("Draw area", "rectangle.dashed", "measurementArea", enabled: state.hasTemperatures, perform: model.beginDrawingArea)
        }
        let overlays = action(state.showOverlays ? "Hide overlays" : "Show overlays", state.showOverlays ? "eye" : "eye.slash", "measurementOverlays") {
            model.showOverlays.toggle()
        }
        button.menu = UIMenu(children: [
            UIMenu(options: .displayInline, children: [freeze, sampling, calibration]),
            UIMenu(title: "Measurements", options: .displayInline, children: [recenter, area, overlays])
        ])
    }
}

struct SnapshotCard: View {
    let picture: ThermalPicture
    let palette: ThermalPalette
    let point: ThermalPixel
    let fahrenheit: Bool
    let demo: Bool
    let orientation: ThermalOrientation
    let showExtrema: Bool
    var region: ThermalRegion? = nil
    var mirrored = false
    var showOverlays = true
    var imageWidth: Double = 512
    private func label(_ c: Double) -> String { String(format: "%.1f %@", fahrenheit ? c*1.8+32 : c, fahrenheit ? "°F" : "°C") }
    var body: some View {
        let stats = region?.statistics(in: picture.frame)
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(demo ? "Toastscope / Demo" : "Toastscope").font(.title2.weight(.semibold))
                Spacer(); Text(picture.capturedAt, style: .date); Text(picture.capturedAt, style: .time)
            }
            ThermalCanvas(image: picture.image, picture: picture, orientation: orientation, point: point,
                showExtrema: showExtrema, fahrenheit: fahrenheit,
                size: CGSize(width: imageWidth, height: imageWidth / orientation.aspectRatio), region: region, mirrored: mirrored,
                showOverlays: showOverlays, areaStatistics: stats)
            HStack {
                Text("MIN  \(label(stats?.minimum ?? picture.frame.minimum))")
                Spacer(); Text("SPOT  \(label(picture.frame.celsius[point.index]))").foregroundStyle(accent)
                Spacer(); Text("MAX  \(label(stats?.maximum ?? picture.frame.maximum))")
            }.font(.title2).monospacedDigit()
            if let region {
                let stats = region.statistics(in: picture.frame)
                Text("AREA  MIN \(label(stats.minimum))   AVG \(label(stats.average))   MAX \(label(stats.maximum))")
                    .font(.headline).monospacedDigit()
            }
            HStack {
                Text("\(palette.name) · Scale \(label(picture.scale.lower)) – \(label(picture.scale.upper))")
                Spacer(); Text("256 × 192")
            }.font(.subheadline).foregroundStyle(.gray)
            Text("Camera-reported temperatures · Absolute accuracy not independently calibrated").font(.caption).foregroundStyle(.gray)
        }.padding(32).background(Color(rgb: 0x10131b)).foregroundStyle(.white).environment(\.colorScheme, .dark)
    }
}
