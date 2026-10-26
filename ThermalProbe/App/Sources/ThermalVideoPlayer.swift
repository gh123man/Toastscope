import SwiftUI
import Photos
import ThermalProbeCore

@MainActor final class ThermalVideoPlayerModel: ScaleRangeControlling {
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
    @Published var thumbnails: [RenderedVideoFrame] = []
    @Published private(set) var scrubbing = false
    private(set) var scrubPreviewUpdates = 0
    private(set) var previewUpdates = 0
    private var previewWorker: ThermalVideoRenderWorker?
    private var seekTask: Task<Void, Never>?
    private var enhancementTask: Task<Void, Never>?
    private var thumbnailTask: Task<Void, Never>?
    private var thumbnailRevision = 0
    private var pendingSeek: Int?
    private var seekRevision = 0
    private var worker: ThermalVideoRenderWorker?
    private var times: [Double] = []
    private var renderTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var revision = 0
    var time: Double { times.indices.contains(index) ? times[index] : 0 }
    var presentation: CapturePresentation {
        var state = rendered?.presentation ?? item.header.initialPresentation
        state.showOverlays = options.overlays
        if let point = options.point { state.spotIndex = point.index }
        return state
    }
    var scaleValue: ThermalScale { options.scaleMode == .locked ? options.scale : presentation.scale }
    var scaleIsLocked: Bool { options.scaleMode == .locked }
    var scaleModeName: String { options.scaleMode == .recorded ? "Recorded" : scaleIsLocked ? "Locked" : "Auto" }
    var scalePalette: ThermalPalette { options.recordedPalette ? presentation.resolvedPalette ?? .iron : options.palette }
    var scaleFahrenheit: Bool { presentation.fahrenheit }
    var scaleFrame: ThermalFrame? { rendered?.picture.frame }
    func applyScale(_ scale: ThermalScale?, interactive: Bool) {
        var updated = options
        if let scale { updated.scale = scale; updated.scaleMode = .locked }
        else { updated.scaleMode = .automatic }
        options = updated
    }
    func selectPalette(_ palette: ThermalPalette) {
        var updated = options; updated.palette = palette; updated.recordedPalette = false; options = updated
    }
    func restoreRecordedAppearance() {
        var updated = options; updated.recordedPalette = true; updated.scaleMode = .recorded; options = updated
    }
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
            self.worker = worker
            previewWorker = try await Task.detached(priority: .userInitiated) { try ThermalVideoRenderWorker(url: url) }.value
            times = await worker.timing(); try Task.checkCancellation(); loading = false
            loadThumbnails()
            if item.recovered { message = "Recovered complete frames from an interrupted recording." }
            seek(index: 0)
        } catch { loading = false; message = error.localizedDescription }
    }
    func pause() {
        playing = false; scrubbing = false; renderTask?.cancel(); enhancementTask?.cancel(); seekTask?.cancel()
        pendingSeek = nil; seekTask = nil; revision += 1; seekRevision += 1
    }
    func beginScrubbing() { pause(); scrubbing = true; scrubPreviewUpdates = 0 }
    func endScrubbing() { guard scrubbing else { return }; scrubbing = false; seek(index: index) }
    func optionsChanged(from old: VideoRenderOptions) {
        // Measurement overlays never invalidate pixels or wait for reconstruction.
        if !options.hasSamePixels(as: old) { seek(index: index) }
        if !options.hasSameAppearance(as: old) { loadThumbnails() }
    }
    func seek(time: Double) {
        var low = 0, high = times.count
        while low < high { let mid = (low + high) / 2; if times[mid] <= time { low = mid + 1 } else { high = mid } }
        seek(index: max(0, low - 1))
    }
    func seek(index: Int) {
        if playing { pause() }
        guard let previewWorker, times.indices.contains(index) else { return }
        self.index = index; pendingSeek = index; seekRevision += 1
        enhancementTask?.cancel()
        guard seekTask == nil else { return }
        let revision = revision
        // One active preview and one replaceable request. Completed previews remain
        // visible during the gesture, instead of being cancelled by every movement.
        seekTask = Task {
            defer { if self.revision == revision { seekTask = nil } }
            while let target = pendingSeek, !Task.isCancelled {
                pendingSeek = nil
                let options = options
                do {
                    let frame = try await previewWorker.render(index: target, options: options, interactive: true)
                    try Task.checkCancellation()
                    guard revision == self.revision else { return }
                    if options.hasSamePixels(as: self.options), scrubbing || target == self.index {
                        publish(frame)
                    }
                    if pendingSeek == nil, !scrubbing, target == self.index, options.hasSamePixels(as: self.options) {
                        refine(index: target)
                    }
                } catch is CancellationError { return }
                catch { if !Task.isCancelled { message = error.localizedDescription } }
            }
        }
    }
    private func publish(_ frame: RenderedVideoFrame) {
        previewUpdates += 1
        if scrubbing, rendered?.time != frame.time { scrubPreviewUpdates += 1 }
        rendered = frame
    }
    private func refine(index: Int) {
        guard options.superSampling, let worker else { return }
        let options = options, seekRevision = seekRevision
        enhancementTask = Task {
            do {
                let frame = try await worker.render(index: index, options: options)
                guard !Task.isCancelled, self.seekRevision == seekRevision, !scrubbing else { return }
                publish(frame)
            } catch is CancellationError {} catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }
    private func loadThumbnails() {
        thumbnailTask?.cancel(); thumbnailRevision += 1
        let revision = thumbnailRevision, url = item.url, count = times.count
        guard count > 0 else { return }
        var options = options; options.superSampling = false
        thumbnailTask = Task {
            do {
                // Coalesce slider edits; publish one consistent strip and reject old palettes.
                try await Task.sleep(for: .milliseconds(120))
                let worker = try await Task.detached(priority: .utility) { try ThermalVideoRenderWorker(url: url) }.value
                var frames: [RenderedVideoFrame] = []
                for slot in 0..<12 {
                    try Task.checkCancellation()
                    frames.append(try await worker.render(index: min(count - 1, Int(Double(count - 1) * Double(slot) / 11)), options: options))
                }
                try Task.checkCancellation()
                guard revision == thumbnailRevision else { return }
                thumbnails = frames
            } catch { /* Retain the last complete strip; scrubbing remains available. */ }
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
                    index = next; publish(frame)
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
            let target = FileManager.default.temporaryDirectory.appendingPathComponent("Toastscope-\(UUID().uuidString).thermalvideo")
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
    func close() { pause(); thumbnailTask?.cancel(); cancelExport() }
}

struct ThermalVideoPlayer: View {
    @StateObject private var player: ThermalVideoPlayerModel
    @ObservedObject var store: CaptureGalleryStore
    @ObservedObject private var palettes = PaletteStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var editingScale = false
    @State private var typingScale = false
    @State private var deleting = false
    @State private var showingExport = false
    init(item: ThermalVideoSummary, store: CaptureGalleryStore) {
        _player = StateObject(wrappedValue: ThermalVideoPlayerModel(item: item)); self.store = store
    }
    var body: some View {
        GeometryReader { geo in
            if geo.size.width > 750 {
                HStack(spacing: 16) { playback; settings.frame(width: 300) }.padding(16)
            } else { VStack { playback.frame(minHeight: 380); settings }.padding(12) }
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
        .onChange(of: player.options) { old, _ in player.optionsChanged(from: old) }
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
                HStack(spacing: 12) {
                    if let rendered = player.rendered {
                        let state = player.presentation, picture = rendered.picture
                        let scaleWidth = editingScale ? 168 : ScaleRangeEditor.compactWidth(for: player)
                        let width: CGFloat = min(max(1, geo.size.width - scaleWidth - 12), geo.size.height * CGFloat(state.orientation.aspectRatio))
                        let height = width / CGFloat(state.orientation.aspectRatio)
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
                        ScaleRangeEditor(model: player, editing: $editingScale, typing: $typingScale, identifierPrefix: "video.")
                            .frame(width: scaleWidth, height: max(editingScale ? 268 : 280, height))
                            .disabled(player.exporting)
                    } else if player.loading { ProgressView("Opening recording…") }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Button(action: player.togglePlayback) { Image(systemName: player.playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44) }
                    .accessibilityIdentifier("videoPlayPause").accessibilityLabel(player.playing ? "Pause recording" : "Play recording")
                VStack(spacing: 4) {
                    ThermalVideoTimeline(time: player.time, duration: player.item.duration, thumbnails: player.thumbnails,
                        onBegin: player.beginScrubbing, onSeek: { player.seek(time: $0) }, onEnd: player.endScrubbing)
                        .frame(height: 60)
                    HStack {
                        Text(videoPreciseTime(player.time))
                        Spacer()
                        Text(videoPreciseTime(player.item.duration)).foregroundStyle(.secondary)
                    }.font(.caption.monospacedDigit())
                }

            }.disabled(player.loading || player.exporting)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--video-interaction-diagnostics") {
                Text("\(player.scrubPreviewUpdates),\(player.previewUpdates),\(player.rendered?.time ?? -1),\(player.time)")
                    .font(.caption2).accessibilityIdentifier("videoInteractionDiagnostics")
                Text(player.thumbnails.map { "\($0.picture.palette.id):\($0.picture.scale.lower):\($0.picture.scale.upper)" }.joined(separator: ";"))
                    .font(.system(size: 1)).frame(height: 1).clipped().accessibilityIdentifier("videoThumbnailDiagnostics")
            }
            #endif
        }
    }
    private var settings: some View {
        Form {
            if player.item.header.demo { Text("Demo · simulated temperatures").foregroundStyle(.orange) }
            Section("Playback & export") {
                Toggle("Super sampling", isOn: $player.options.superSampling).accessibilityIdentifier("videoSuperSampling")
                if let frame = player.rendered {
                    Text(frame.picture.upscalingStatus).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("videoProcessingStatus")
                    Text("\(frame.picture.image.cgImage?.width ?? 0) × \(frame.picture.image.cgImage?.height ?? 0)")
                        .accessibilityIdentifier("videoResolution")
                    let celsius = frame.picture.frame.celsius[player.presentation.spotIndex]
                    Text(String(format: "Spot  %.1f %@", frame.presentation.fahrenheit ? celsius * 1.8 + 32 : celsius, frame.presentation.fahrenheit ? "°F" : "°C"))
                        .monospacedDigit().accessibilityIdentifier("videoSpot")
                }
                Toggle("Measurement overlays", isOn: $player.options.overlays)
                HStack {
                    Text("Palette")
                    Spacer()
                    PaletteSelectionMenu(selection: Binding(get: { player.scalePalette }, set: { player.selectPalette($0) }),
                        palettes: palettes.collection.palettes, identifier: "videoPalette")
                        .frame(maxWidth: 180, minHeight: 44)
                }
                Button("Use recorded palette & scale", action: player.restoreRecordedAppearance)
                    .accessibilityIdentifier("videoRecordedAppearance")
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
}

func videoTime(_ seconds: Double) -> String {
    let value = max(0, Int(seconds)); return String(format: "%02d:%02d", value / 60, value % 60)
}

func videoPreciseTime(_ seconds: Double) -> String {
    let tenths = max(0, Int(seconds * 10))
    return String(format: "%02d:%02d.%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
}
