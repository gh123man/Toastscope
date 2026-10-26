import SwiftUI
import Photos
import ThermalProbeCore

@MainActor final class ThermalVideoPlayerModel: ObservableObject {
    let item: ThermalVideoSummary
    @Published var options: VideoRenderOptions
    @Published var rendered: RenderedVideoFrame?
    @Published var index = 0
    @Published var playing = false
    @Published var loading = true
    @Published var exporting = false
    @Published var progress = 0.0
    @Published var message: String?
    @Published var share: SharedCaptureFile?
    private var worker: ThermalVideoRenderWorker?
    private var times: [Double] = []
    private var renderTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var revision = 0
    var time: Double { times.indices.contains(index) ? times[index] : 0 }
    init(item: ThermalVideoSummary) {
        self.item = item
        let state = item.header.initialPresentation
        options = VideoRenderOptions(superSampling: state.usesSuperSampling, overlays: state.showOverlays,
            palette: state.resolvedPalette ?? .iron, scale: state.scale, point: nil)
    }
    func open() async {
        do {
            let url = item.url
            let worker = try await Task.detached(priority: .userInitiated) { try ThermalVideoRenderWorker(url: url) }.value
            self.worker = worker; times = await worker.timing(); loading = false
            if item.recovered { message = "Recovered complete frames from an interrupted recording." }
            seek(index: 0)
        } catch { loading = false; message = error.localizedDescription }
    }
    func pause() { playing = false; renderTask?.cancel(); revision += 1 }
    func seek(time: Double) {
        var low = 0, high = times.count
        while low < high { let mid = (low + high) / 2; if times[mid] <= time { low = mid + 1 } else { high = mid } }
        seek(index: max(0, low - 1))
    }
    func seek(index: Int) {
        pause(); guard let worker, times.indices.contains(index) else { return }
        self.index = index; let options = options, revision = revision
        renderTask = Task {
            do {
                let frame = try await worker.render(index: index, options: options)
                guard !Task.isCancelled, revision == self.revision else { return }
                rendered = frame
            } catch is CancellationError {} catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }
    func togglePlayback() {
        if playing { pause(); return }
        guard let worker, !times.isEmpty else { return }
        pause(); if index >= times.count - 1 { index = 0 }
        playing = true
        let start = ProcessInfo.processInfo.systemUptime, origin = times[index], options = options
        renderTask = Task {
            do {
                var next = index
                while !Task.isCancelled {
                    let target = origin + ProcessInfo.processInfo.systemUptime - start
                    while next + 1 < times.count && times[next + 1] <= target { next += 1 }
                    let frame = try await worker.render(index: next, options: options)
                    try Task.checkCancellation()
                    index = next; rendered = frame
                    if next == times.count - 1 { break }
                    next += 1
                    let wait = times[next] - origin - (ProcessInfo.processInfo.systemUptime - start)
                    if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
                }
            } catch is CancellationError {} catch { message = error.localizedDescription }
            if !Task.isCancelled { playing = false }
        }
    }
    func export(toPhotos: Bool) {
        guard !exporting else { return }; pause(); exporting = true; progress = 0; message = nil
        let source = item.url, options = options
        exportTask = Task {
            defer { exporting = false }
            do {
                let url = try await ThermalVideoExporter.export(url: source, options: options) { [weak self] value in
                    await self?.updateExportProgress(value)
                }
                if Task.isCancelled { try? FileManager.default.removeItem(at: url); return }
                if toPhotos {
                    defer { try? FileManager.default.removeItem(at: url) }
                    let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                    guard authorization == .authorized || authorization == .limited else {
                        message = "Allow adding to Photos in Settings to save a video. You can also use Render & Share Video."; return
                    }
                    try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
                    message = "Rendered video saved to Photos"
                } else { share = SharedCaptureFile(url: url); message = "Rendered video ready" }
            } catch is CancellationError { message = "Video export cancelled" }
            catch { message = "Could not render video: \(error.localizedDescription)" }
        }
    }
    func shareRaw() {
        guard !exporting else { return }; pause(); exporting = true
        exportTask = Task {
            defer { exporting = false }
            let target = FileManager.default.temporaryDirectory.appendingPathComponent("Thermal-\(UUID().uuidString).thermalvideo")
            do {
                let source = item.url
                try await Task.detached { try FileManager.default.copyItem(at: source, to: target) }.value
                if Task.isCancelled { try? FileManager.default.removeItem(at: target); return }
                share = SharedCaptureFile(url: target)
            } catch { try? FileManager.default.removeItem(at: target); message = error.localizedDescription }
        }
    }
    private func updateExportProgress(_ value: Double) { progress = value }
    func cancelExport() { exportTask?.cancel() }
    func close() { pause(); cancelExport() }
}

struct ThermalVideoPlayer: View {
    @StateObject private var player: ThermalVideoPlayerModel
    @ObservedObject var store: CaptureGalleryStore
    @ObservedObject private var palettes = PaletteStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var deleting = false
    @State private var showingExport = false
    init(item: ThermalVideoSummary, store: CaptureGalleryStore) {
        _player = StateObject(wrappedValue: ThermalVideoPlayerModel(item: item)); self.store = store
    }
    var body: some View {
        GeometryReader { geo in
            if geo.size.width > 750 {
                HStack(spacing: 16) { playback; settings.frame(width: 300) }.padding(16)
            } else { VStack { playback.frame(minHeight: 250); settings }.padding(12) }
        }
        .navigationTitle("Thermal recording")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { player.pause(); showingExport = true } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .disabled(player.loading || player.rendered == nil || player.exporting).accessibilityIdentifier("exportVideo")
                    .confirmationDialog("Export recording", isPresented: $showingExport, titleVisibility: .visible) {
                        Button("Render & Share Video") { player.export(toPhotos: false) }.accessibilityIdentifier("renderVideoShare")
                        Button("Save Video to Photos") { player.export(toPhotos: true) }
                        Button("Share raw recording") { player.shareRaw() }
                    }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if player.exporting || player.message != nil {
                VStack {
                    if player.exporting {
                        HStack { ProgressView(value: player.progress); Text("\(Int(player.progress * 100))%").monospacedDigit(); Button("Cancel", action: player.cancelExport) }
                    }
                    if let message = player.message { Text(message).font(.caption).accessibilityIdentifier("videoStatus") }
                }.padding().background(.ultraThinMaterial)
            }
        }
        .sheet(item: $player.share) { file in CaptureShareSheet(url: file.url) }
        .task { await player.open() }
        .onChange(of: player.options) { _, _ in player.seek(index: player.index) }
        .onDisappear { player.close() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { player.close() } }
        .confirmationDialog("Delete this recording and its temperature data?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete recording", role: .destructive) { Task {
                do { player.close(); try await store.videoRepository.delete(player.item); await store.refresh(); dismiss() }
                catch { player.message = error.localizedDescription }
            } }
        }
    }
    private var playback: some View {
        VStack(spacing: 12) {
            GeometryReader { geo in
                ZStack {
                    Color.black
                    if let rendered = player.rendered {
                        let state = rendered.presentation, picture = rendered.picture
                        let width = min(geo.size.width, geo.size.height * state.orientation.aspectRatio)
                        let height = width / state.orientation.aspectRatio
                        ThermalCanvas(image: picture.image, picture: picture, orientation: state.orientation,
                            point: state.point, showExtrema: state.showExtrema, fahrenheit: state.fahrenheit,
                            size: CGSize(width: width, height: height), region: state.region, mirrored: state.mirrored,
                            showOverlays: state.showOverlays, areaStatistics: state.region?.statistics(in: picture.frame))
                            .frame(width: width, height: height).contentShape(Rectangle())
                            .allowsHitTesting(true)
                            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                                player.options.point = state.orientation.sensorPixel(x: value.location.x / width, y: value.location.y / height, mirrored: state.mirrored)
                            })
                            .accessibilityElement(children: .ignore).accessibilityIdentifier("videoImage")
                            .accessibilityValue("\(picture.image.cgImage?.width ?? 0) × \(picture.image.cgImage?.height ?? 0)")
                    } else if player.loading { ProgressView("Opening recording…") }
                }.clipShape(RoundedRectangle(cornerRadius: 16))
            }
            HStack {
                Button(action: player.togglePlayback) { Image(systemName: player.playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44) }
                    .accessibilityIdentifier("videoPlayPause").accessibilityLabel(player.playing ? "Pause recording" : "Play recording")
                Slider(value: Binding(get: { player.time }, set: { player.seek(time: $0) }), in: 0...max(0.04, player.item.duration))
                    .accessibilityIdentifier("videoTimeline")
                Text("\(videoTime(player.time)) / \(videoTime(player.item.duration))").font(.caption.monospacedDigit())
            }.disabled(player.loading || player.exporting)
        }
    }
    private var settings: some View {
        Form {
            if player.item.header.demo { Text("Demo · simulated temperatures").foregroundStyle(.orange) }
            Section("Playback & export") {
                Toggle("Super sampling", isOn: $player.options.superSampling).accessibilityIdentifier("videoSuperSampling")
                if let frame = player.rendered {
                    Text(frame.picture.upscalingStatus).font(.caption).foregroundStyle(.secondary)
                    Text("\(frame.picture.image.cgImage?.width ?? 0) × \(frame.picture.image.cgImage?.height ?? 0)")
                        .accessibilityIdentifier("videoResolution")
                    let celsius = frame.picture.frame.celsius[frame.presentation.spotIndex]
                    Text(String(format: "Spot  %.1f %@", frame.presentation.fahrenheit ? celsius * 1.8 + 32 : celsius, frame.presentation.fahrenheit ? "°F" : "°C"))
                        .monospacedDigit().accessibilityIdentifier("videoSpot")
                }
                Toggle("Measurement overlays", isOn: $player.options.overlays)
                Toggle("Recorded palette & scale", isOn: $player.options.recordedAppearance)
                if !player.options.recordedAppearance {
                    Picker("Palette", selection: $player.options.palette) {
                        ForEach(palettes.collection.palettes) { Text($0.name).tag($0) }
                        if !palettes.collection.palettes.contains(player.options.palette) { Text(player.options.palette.name + " (saved)").tag(player.options.palette) }
                    }
                    scaleField("Low", lower: true)
                    scaleField("High", lower: false)
                    Button("Fit to this frame") {
                        if let frame = player.rendered?.picture.frame { player.options.scale = ThermalAutoScale.target(minimum: frame.minimum, maximum: frame.maximum) }
                    }
                }
                Text("Preview and rendered video use these settings. Original temperatures stay unchanged.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Recording") {
                LabeledContent("Duration", value: videoTime(player.item.duration))
                LabeledContent("Frames", value: String(player.item.count))
                Text(player.item.header.createdAt.formatted()).font(.caption)
                Text("Raw 256 × 192 · No audio").font(.caption).foregroundStyle(.secondary)
                Button("Delete recording", role: .destructive) { deleting = true }
            }
        }.scrollContentBackground(.hidden).disabled(player.loading || player.exporting)
    }
    private func scaleField(_ title: String, lower: Bool) -> some View {
        let state = player.rendered?.presentation ?? player.item.header.initialPresentation
        return HStack {
            Text("\(title) · \(state.fahrenheit ? "°F" : "°C")")
            TextField(title, value: Binding(get: {
                let c = lower ? player.options.scale.lower : player.options.scale.upper
                return state.fahrenheit ? c * 1.8 + 32 : c
            }, set: { number in
                let c = state.fahrenheit ? (number - 32) / 1.8 : number
                guard c.isFinite else { return }
                let low = lower ? max(-1000, min(player.options.scale.upper - 0.5, c)) : player.options.scale.lower
                let high = lower ? player.options.scale.upper : min(2000, max(player.options.scale.lower + 0.5, c))
                player.options.scale = ThermalScale(minimum: low, maximum: high)
            }), format: .number.precision(.fractionLength(1))).multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
        }
    }
}

func videoTime(_ seconds: Double) -> String {
    let value = max(0, Int(seconds)); return String(format: "%02d:%02d", value / 60, value % 60)
}
