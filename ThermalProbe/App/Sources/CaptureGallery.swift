import SwiftUI
import Photos
import UniformTypeIdentifiers
import ImageIO
import ThermalProbeCore

extension UTType {
    static let thermalVideo = UTType(exportedAs: "io.opensnek.thermalvideo", conformingTo: .data)
    static let thermalCapture = UTType(exportedAs: "io.opensnek.thermalcapture", conformingTo: .data)
}

@MainActor final class CaptureGalleryStore: ObservableObject {
    let repository = CaptureRepository(directory: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ThermalCaptures", isDirectory: true))
    static let videoDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ThermalRecordings", isDirectory: true)
    let videoRepository = ThermalVideoRepository(directory: videoDirectory)
    @Published var videos: [ThermalVideoSummary] = []
    @Published var items: [CaptureSummary] = []
    @Published private(set) var latestThumbnail: UIImage?
    @Published var path: [UUID] = []
    @Published var loading = false
    @Published var message: String?
    func refresh() async {
        loading = true; defer { loading = false }
        do {
            let result = try await repository.list(); items = result.items
            videos = try await videoRepository.list()
            let latestPhoto = items.max { $0.capturedAt < $1.capturedAt }
            if let video = videos.first, video.header.createdAt > (latestPhoto?.capturedAt ?? .distantPast) {
                latestThumbnail = CaptureImageExporter.thumbnail(video.header.previewPNG)
            } else { latestThumbnail = latestPhoto.flatMap { CaptureImageExporter.thumbnail($0.previewPNG) } }
            message = nil
        } catch { message = "Could not load the gallery: \(error.localizedDescription)" }
    }
    func save(_ capture: ThermalCapture) async throws {
        try await repository.save(capture); await refresh()
    }
    func importFile(_ url: URL) async {
        path = []
        do {
            if url.pathExtension.lowercased() == "thermalvideo" {
                try await videoRepository.importVideo(url); await refresh(); return
            }
            let data = try await Task.detached {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 2_000_000 else { throw CaptureFileError.tooLarge }
                return try Data(contentsOf: url)
            }.value
            let id = try await repository.importCapture(data)
            await refresh(); path = [id]
        } catch { message = "Could not import capture: \(error.localizedDescription)" }
    }
}

@MainActor enum CaptureImageExporter {
    static func png(picture: ThermalPicture, presentation: CapturePresentation, demo: Bool, annotated: Bool, width: Double = 1024) throws -> Data {
        let renderer: ImageRenderer<AnyView>
        if annotated {
            renderer = ImageRenderer(content: AnyView(SnapshotCard(picture: picture, palette: picture.palette,
                point: presentation.point, fahrenheit: presentation.fahrenheit, demo: demo,
                orientation: presentation.orientation, showExtrema: presentation.showExtrema,
                region: presentation.region, mirrored: presentation.mirrored, showOverlays: presentation.showOverlays).frame(width: 1024)))
        } else {
            renderer = ImageRenderer(content: AnyView(ThermalCanvas(image: picture.image, picture: nil,
                orientation: presentation.orientation, point: presentation.point, showExtrema: false,
                fahrenheit: presentation.fahrenheit, size: CGSize(width: width, height: width / presentation.orientation.aspectRatio), mirrored: presentation.mirrored)))
        }
        renderer.scale = 1
        guard let data = renderer.uiImage?.pngData() else { throw CaptureFileError.invalidCapture }
        return data
    }
    static func thumbnail(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 512] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

private enum GalleryItem: Identifiable {
    case photo(CaptureSummary)
    case video(ThermalVideoSummary)
    var id: UUID { switch self { case .photo(let item): item.id; case .video(let item): item.id } }
    var date: Date { switch self { case .photo(let item): item.capturedAt; case .video(let item): item.header.createdAt } }
}

struct CaptureGalleryScreen: View {
    @ObservedObject var store: CaptureGalleryStore
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @Environment(\.calendar) private var calendar
    private var days: [(date: Date, captures: [GalleryItem])] {
        let items = store.items.map(GalleryItem.photo) + store.videos.map(GalleryItem.video)
        return Dictionary(grouping: items) { calendar.startOfDay(for: $0.date) }
            .map { (date: $0.key, captures: $0.value.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date }) }
            .sorted { $0.date > $1.date }
    }
    var body: some View {
        NavigationStack(path: $store.path) {
            Group {
                if store.loading && store.items.isEmpty && store.videos.isEmpty { ProgressView("Loading captures…") }
                else if store.items.isEmpty && store.videos.isEmpty {
                    ContentUnavailableView("Your thermal gallery", systemImage: "square.stack.3d.up", description: Text("Captures keep their temperature data, so you can measure and recolor them later. Use the camera button to save your first capture."))
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 8)], spacing: 8) {
                            ForEach(days, id: \.date) { day in
                                Section {
                                    ForEach(day.captures) { item in
                                        switch item {
                                        case .photo(let photo):
                                            NavigationLink(value: photo.id) { CaptureThumbnail(item: photo) }
                                                .buttonStyle(.plain)
                                                .accessibilityIdentifier("galleryCapture")
                                                .accessibilityLabel("\(photo.demo ? "Demo capture" : "Thermal capture"), \(photo.capturedAt.formatted(date: .complete, time: .shortened)), \(photo.palette)")
                                        case .video(let video):
                                            NavigationLink(value: video.id) { VideoThumbnail(item: video) }
                                                .buttonStyle(.plain).accessibilityIdentifier("galleryVideo")
                                                .accessibilityLabel("Thermal recording, \(video.header.createdAt.formatted()), \(videoTime(video.duration))")
                                        }
                                    }
                                } header: {
                                    Text(day.date, format: .dateTime.weekday(.wide).month(.wide).day().year())
                                        .font(.headline)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 12)
                                        .accessibilityAddTraits(.isHeader)
                                        .accessibilityIdentifier("galleryDayHeader")
                                }
                            }
                        }.padding(.horizontal, 16).padding(.bottom, 16)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { if let message = store.message { Text(message).font(.caption).padding().frame(maxWidth: .infinity).background(.ultraThinMaterial) } }
            .navigationTitle("Gallery")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Camera") { dismiss() }.accessibilityIdentifier("closeGallery") }
                ToolbarItem(placement: .topBarTrailing) { Button { importing = true } label: { Label("Import", systemImage: "square.and.arrow.down") } }
            }
            .navigationDestination(for: UUID.self) { id in
                if let video = store.videos.first(where: { $0.id == id }) { ThermalVideoPlayer(item: video, store: store) }
                else { CaptureDetailLoader(store: store, id: id) }
            }
            .task { await store.refresh() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.thermalCapture, .thermalVideo]) { result in
                switch result {
                case .success(let url): Task { await store.importFile(url) }
                case .failure(let error): store.message = error.localizedDescription
                }
            }
        }.preferredColorScheme(.dark)
    }
}

private struct VideoThumbnail: View {
    let item: ThermalVideoSummary
    var body: some View {
        Color.black.aspectRatio(4.0 / 3.0, contentMode: .fit)
            .overlay {
                if let image = CaptureImageExporter.thumbnail(item.header.previewPNG) {
                    Image(uiImage: image).resizable().scaledToFit()
                }
            }
            .overlay(alignment: .bottomLeading) {
                Label(videoTime(item.duration), systemImage: "play.fill")
                    .font(.caption.monospacedDigit()).padding(8)
                    .background(.black.opacity(0.65), in: Capsule()).padding(8)
            }.clipShape(RoundedRectangle(cornerRadius: 12)).accessibilityHidden(true)
    }
}

private struct CaptureThumbnail: View {
    let item: CaptureSummary
    var body: some View {
        Color.black
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .overlay {
                if let image = CaptureImageExporter.thumbnail(item.previewPNG) {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)
    }
}

private struct CaptureDetailLoader: View {
    @ObservedObject var store: CaptureGalleryStore
    let id: UUID
    @State private var loaded: ThermalCapture?
    @State private var error: String?
    var body: some View {
        Group {
            if let loaded, let frame = try? loaded.frame() { CaptureEditor(capture: loaded, frame: frame, store: store) }
            else if let error { ContentUnavailableView("Capture unavailable", systemImage: "exclamationmark.triangle", description: Text(error)) }
            else { ProgressView("Opening capture…") }
        }.task(id: id) {
            do { loaded = try await store.repository.load(id) } catch { self.error = error.localizedDescription }
        }
    }
}

@MainActor private final class CaptureEditorModel: ObservableObject {
    var capture: ThermalCapture
    let frame: ThermalFrame
    let superSampledTemperatures: [Float]?
    @Published var presentation: CapturePresentation
    @Published var picture: ThermalPicture?
    @Published var busy = false
    @Published var message: String?
    @Published var photoAccessDenied = false
    @Published var share: SharedCaptureFile?
    private var revision = 0
    private var saveTask: Task<Void, Never>?
    init(capture: ThermalCapture, frame: ThermalFrame) {
        self.capture = capture; self.frame = frame; presentation = capture.presentation
        superSampledTemperatures = try? capture.superSampled?.values()
        picture = ThermalRenderer.render(frame, palette: presentation.resolvedPalette ?? .iron,
            scale: presentation.scale, capturedAt: capture.capturedAt, extrema: presentation.extrema,
            reconstructedTemperatures: presentation.usesSuperSampling ? superSampledTemperatures : nil)
    }
    func temperature(_ value: Double) -> String { String(format: "%.1f %@", presentation.fahrenheit ? value * 1.8 + 32 : value, presentation.fahrenheit ? "°F" : "°C") }
    func render() {
        guard presentation.valid else { return }
        revision += 1
        let revision = revision, frame = frame, state = presentation, date = capture.capturedAt
        let temperatures = state.usesSuperSampling ? superSampledTemperatures : nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                ThermalRenderer.render(frame, palette: state.resolvedPalette ?? .iron, scale: state.scale, capturedAt: date, extrema: state.extrema, reconstructedTemperatures: temperatures)
            }.value
            if revision == self.revision { picture = result }
        }
    }
    // Export renders from the current edits, never a possibly stale asynchronous preview.
    private func exportPicture() throws -> ThermalPicture {
        guard presentation.valid, let picture = ThermalRenderer.render(frame, palette: presentation.resolvedPalette ?? .iron,
                scale: presentation.scale, capturedAt: capture.capturedAt, extrema: presentation.extrema,
                reconstructedTemperatures: presentation.usesSuperSampling ? superSampledTemperatures : nil) else { throw CaptureFileError.invalidCapture }
        return picture
    }
    func saveChanges(store: CaptureGalleryStore) {
        guard presentation.valid else { return }
        let state = presentation, previousSave = saveTask
        // Finish queued writes in order, even after native navigation dismisses this view.
        saveTask = Task {
            await previousSave?.value
            guard state != capture.presentation else { return }
            do {
                guard let picture = ThermalRenderer.render(frame, palette: state.resolvedPalette ?? .iron,
                    scale: state.scale, capturedAt: capture.capturedAt, extrema: state.extrema,
                    reconstructedTemperatures: state.usesSuperSampling ? superSampledTemperatures : nil) else { throw CaptureFileError.invalidCapture }
                let preview = try CaptureImageExporter.png(picture: picture, presentation: state, demo: capture.demo, annotated: false, width: 256)
                try await store.repository.update(capture.id, presentation: state, previewPNG: preview)
                capture.presentation = state; capture.previewPNG = preview; capture.modifiedAt = Date()
                await store.refresh()
            } catch {
                let failure = "Could not save changes: \(error.localizedDescription)"
                message = failure; store.message = failure
            }
        }
    }
    func delete(store: CaptureGalleryStore) async throws {
        await saveTask?.value
        try await store.repository.delete(capture.id)
    }
    func export(annotated: Bool, toPhotos: Bool, richFile: Bool = false) {
        guard !busy else { return }; busy = true; message = nil; photoAccessDenied = false
        Task {
            defer { busy = false }
            do {
                let state = presentation, picture = try exportPicture()
                let data: Data
                if richFile {
                    var copy = capture; copy.presentation = state; copy.modifiedAt = Date()
                    copy.previewPNG = try CaptureImageExporter.png(picture: picture, presentation: state, demo: capture.demo, annotated: false, width: 256)
                    data = try copy.encoded()
                } else { data = try CaptureImageExporter.png(picture: picture, presentation: state, demo: capture.demo, annotated: annotated) }
                if toPhotos {
                    let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                    guard authorization == .authorized || authorization == .limited else {
                        photoAccessDenied = true; message = "Allow adding photos in Settings to export."; return
                    }
                    let date = capture.capturedAt
                    try await PHPhotoLibrary.shared().performChanges {
                        let request = PHAssetCreationRequest.forAsset(); request.creationDate = date
                        let options = PHAssetResourceCreationOptions(); options.originalFilename = annotated ? "Thermal-annotated.png" : "Thermal-clean.png"
                        request.addResource(with: .photo, data: data, options: options)
                    }
                    message = annotated ? "Annotated image saved to Photos" : "Clean image saved to Photos"
                } else {
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ThermalExports", isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let name = "Thermal-\(UUID().uuidString)." + (richFile ? "thermalcapture" : "png")
                    let url = folder.appendingPathComponent(name); try data.write(to: url, options: .atomic)
                    share = SharedCaptureFile(url: url)
                }
            } catch { message = "Could not export: \(error.localizedDescription)" }
        }
    }
}
struct SharedCaptureFile: Identifiable { let id = UUID(); let url: URL }
struct CaptureShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.view.accessibilityIdentifier = "captureShareSheet"
        controller.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: url) }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct CaptureEditor: View {
    @ObservedObject private var palettes = PaletteStore.shared
    @StateObject private var editor: CaptureEditorModel
    @ObservedObject var store: CaptureGalleryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var areaMode = false
    @State private var confirmDelete = false
    @State private var deleted = false
    init(capture: ThermalCapture, frame: ThermalFrame, store: CaptureGalleryStore) {
        _editor = StateObject(wrappedValue: CaptureEditorModel(capture: capture, frame: frame)); self.store = store
    }
    var body: some View {
        GeometryReader { geo in
            Group {
                if geo.size.width > 700 { HStack(spacing: 20) { preview; controls.frame(width: min(350, geo.size.width * 0.4)) } }
                else { VStack { preview.frame(minHeight: 230); controls } }
            }.padding(20)
        }
        .background(Color(red: 0.035, green: 0.043, blue: 0.058))
        .safeAreaInset(edge: .bottom) {
            if editor.busy || editor.message != nil {
                HStack {
                    if editor.busy { ProgressView() }
                    if let message = editor.message { Text(message).accessibilityIdentifier("captureEditorStatus") }
                    if editor.photoAccessDenied { Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } } }
                }.font(.caption).padding().frame(maxWidth: .infinity).background(.ultraThinMaterial)
            }
        }
        .navigationTitle(editor.capture.capturedAt.formatted(date: .abbreviated, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Section("Save to Photos") {
                        Button("Clean image to Photos") { editor.export(annotated: false, toPhotos: true) }
                        Button("Annotated image to Photos") { editor.export(annotated: true, toPhotos: true) }
                    }
                    Section("Share") {
                        Button("Share clean image") { editor.export(annotated: false, toPhotos: false) }
                        Button("Share annotated image") { editor.export(annotated: true, toPhotos: false) }
                        Button("Share thermal capture") { editor.export(annotated: false, toPhotos: false, richFile: true) }
                    }
                } label: { Label("Export", systemImage: "square.and.arrow.up") }.disabled(editor.busy || !editor.presentation.valid)
                    .accessibilityIdentifier("exportCapture")
            }
        }
        .onChange(of: editor.presentation) { old, new in
            if old.resolvedPalette != new.resolvedPalette || old.lower != new.lower || old.upper != new.upper || old.usesSuperSampling != new.usesSuperSampling { editor.render() }
        }
        .sheet(item: $editor.share) { file in CaptureShareSheet(url: file.url) }
        .onDisappear { if !deleted { editor.saveChanges(store: store) } }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active && !deleted { editor.saveChanges(store: store) }
        }
        .confirmationDialog("Delete this capture and its temperature data?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete capture", role: .destructive) {
                Task {
                    do { try await editor.delete(store: store); deleted = true; await store.refresh(); dismiss() }
                    catch { editor.message = "Could not delete capture: \(error.localizedDescription)" }
                }
            }
        }
    }
    private var preview: some View {
        GeometryReader { geo in
            let state = editor.presentation
            let width = min(geo.size.width, geo.size.height * state.orientation.aspectRatio)
            let height = width / state.orientation.aspectRatio
            ZStack {
                Color.black
                if let picture = editor.picture {
                    ZStack { ThermalCanvas(image: picture.image, picture: picture, orientation: state.orientation,
                        point: state.point, showExtrema: state.showExtrema, fahrenheit: state.fahrenheit,
                        size: CGSize(width: width, height: height), region: state.region, mirrored: state.mirrored,
                        showOverlays: state.showOverlays, areaStatistics: state.region?.statistics(in: editor.frame)) }
                    .frame(width: width, height: height).contentShape(Rectangle()).allowsHitTesting(true)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        let end = state.orientation.sensorPixel(x: value.location.x / width, y: value.location.y / height, mirrored: state.mirrored)
                        if areaMode {
                            let start = state.orientation.sensorPixel(x: value.startLocation.x / width, y: value.startLocation.y / height, mirrored: state.mirrored)
                            editor.presentation.region = ThermalRegion(from: start, to: end)
                        } else { editor.presentation.spotIndex = end.index }
                    })
                    .accessibilityElement(children: .ignore).accessibilityIdentifier("captureImage")
                    .accessibilityLabel("Saved thermal image. Spot \(editor.temperature(editor.frame.celsius[state.spotIndex]))")
                    .accessibilityValue("Palette \(state.resolvedPalette?.name ?? state.palette)")
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 20))
        }
    }
    private var controls: some View {
        Form {
            Section("Measurements") {
                if editor.capture.demo { Text("Demo · simulated temperatures").foregroundStyle(.orange) }
                Text("Spot  \(editor.temperature(editor.frame.celsius[editor.presentation.spotIndex]))").font(.title2).monospacedDigit()
                Picker("Measure", selection: $areaMode) { Text("Point").tag(false); Text("Area").tag(true) }.pickerStyle(.segmented)
                Text(areaMode ? "Drag a rectangle to measure its minimum, average and maximum." : "Tap or drag on the saved image to measure a point.").font(.caption).foregroundStyle(.secondary)
                if let region = editor.presentation.region {
                    let stats = region.statistics(in: editor.frame)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("AREA · \(stats.count) pixels").font(.caption)
                        Text("Min  \(editor.temperature(stats.minimum))")
                        Text("Average  \(editor.temperature(stats.average))")
                        Text("Max  \(editor.temperature(stats.maximum))")
                    }.monospacedDigit().accessibilityElement(children: .combine).accessibilityIdentifier("areaMeasurements")
                    Button("Clear area") { editor.presentation.region = nil }
                }
            }
            Section("Appearance") {
                if editor.superSampledTemperatures != nil {
                    Toggle("Super-sampling", isOn: $editor.presentation.usesSuperSampling)
                        .accessibilityIdentifier("captureSampling")
                }
                if let image = editor.picture?.image.cgImage {
                    HStack {
                        Text("Resolution")
                        Spacer()
                        Text("\(image.width) × \(image.height)")
                            .foregroundStyle(.secondary).accessibilityIdentifier("captureResolution")
                    }
                }
                Picker("Palette", selection: Binding(get: { editor.presentation.resolvedPalette ?? .iron }, set: { palette in
                    editor.presentation.setPalette(palette)
                })) {
                    ForEach(palettes.collection.palettes) { Text($0.name).tag($0) }
                    if let saved = editor.presentation.resolvedPalette,
                       !palettes.collection.palettes.contains(saved) {
                        Text(saved.name + " (saved)").tag(saved)
                    }
                }.accessibilityIdentifier("capturePalette")
                Picker("Temperature unit", selection: $editor.presentation.fahrenheit) { Text("Celsius").tag(false); Text("Fahrenheit").tag(true) }
                Toggle("Measurement overlays", isOn: $editor.presentation.showOverlays)
                Toggle("Hot and cold markers", isOn: $editor.presentation.showExtrema).disabled(!editor.presentation.showOverlays)
                HStack {
                    Text("Orientation")
                    Spacer()
                    Button { editor.presentation.rotation = (editor.presentation.rotation + 1) % 4 } label: {
                        Image(systemName: "rotate.right").frame(width: 44, height: 44)
                    }.accessibilityLabel("Rotate image 90 degrees clockwise")
                    Button { editor.presentation.mirrored.toggle() } label: {
                        Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right").frame(width: 44, height: 44)
                            .background(editor.presentation.mirrored ? Color.accentColor.opacity(0.2) : .clear, in: Circle())
                    }.accessibilityLabel("Mirror image horizontally").accessibilityIdentifier("captureMirror")
                        .accessibilityValue(editor.presentation.mirrored ? "On" : "Off")
                }.buttonStyle(.borderless)
                scaleField("Scale minimum", lower: true)
                scaleField("Scale maximum", lower: false)
                if !editor.presentation.valid { Text("Use finite scale limits at least 0.5°C (0.9°F) apart.").font(.caption).foregroundStyle(.orange) }
                Button("Fit scale to capture") {
                    let scale = ThermalAutoScale.target(minimum: editor.frame.minimum, maximum: editor.frame.maximum)
                    editor.presentation.lower = scale.lower; editor.presentation.upper = scale.upper
                }
                Text("Colors and scale are editable. The original temperature values are always preserved. PNG exports are pictures; share a thermal capture to retain editable data.").font(.caption).foregroundStyle(.secondary)
                Button("Reset to original") { editor.presentation = editor.capture.original }
            }
            Section {
                DisclosureGroup("Capture metadata") {
                    LabeledContent("Captured", value: editor.capture.capturedAt.formatted())
                    LabeledContent("Saved", value: editor.capture.savedAt.formatted())
                    LabeledContent("Resolution", value: "256 × 192 temperatures")
                    LabeledContent("Original palette", value: editor.capture.original.resolvedPalette?.name ?? editor.capture.original.palette)
                    ForEach(editor.capture.metadata.keys.sorted(), id: \.self) { key in
                        VStack(alignment: .leading) { Text(key).font(.caption).foregroundStyle(.secondary); Text(editor.capture.metadata[key] ?? "").font(.caption).textSelection(.enabled) }
                    }
                    Text("Camera settings are the latest available readbacks at frame delivery, not synchronized sensor metadata. Hardware emissivity or calibration changes cannot be recreated from this saved frame.").font(.caption).foregroundStyle(.secondary)
                }
                Button("Delete capture", role: .destructive) { confirmDelete = true }.disabled(editor.busy)
            }
        }.scrollContentBackground(.hidden).disabled(editor.busy)
    }
    private func scaleField(_ title: String, lower: Bool) -> some View {
        HStack {
            Text(title)
            TextField(title, value: Binding(get: {
                let celsius = lower ? editor.presentation.lower : editor.presentation.upper
                return editor.presentation.fahrenheit ? celsius * 1.8 + 32 : celsius
            }, set: { value in
                let celsius = editor.presentation.fahrenheit ? (value - 32) / 1.8 : value
                if lower { editor.presentation.lower = celsius } else { editor.presentation.upper = celsius }
            }), format: .number.precision(.fractionLength(1))).multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
                .accessibilityIdentifier(lower ? "captureScaleMinimum" : "captureScaleMaximum")
        }
    }
}
