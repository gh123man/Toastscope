import SwiftUI
import Combine
import AVFoundation
import ExternalAccessory
import ThermalProbeCore
import P2CameraKit

@MainActor final class CameraModel: ObservableObject {
    @Published var picture: ThermalPicture? { didSet { updateAreaMeasurements() } }
    @Published var fallbackImage: UIImage?
    @Published var status = "Connect your P2 Pro"
    @Published var live = false
    @Published var connecting = false
    @Published var frozen = false
    @Published var frameRate = "Waiting for camera"
    let paletteStore = PaletteStore.shared
    private var paletteSubscription: AnyCancellable?
    @Published private(set) var palette: ThermalPalette = .iron {
        didSet { updateDisplay() }
    }
    func selectPalette(_ palette: ThermalPalette) { paletteStore.select(palette.id) }
    let temporalUpscalingSupported = TemporalPreviewUpscaler.isSupported
    @Published var temporalUpscaling = false {
        didSet { UserDefaults.standard.set(temporalUpscaling, forKey: "temporalUpscaling"); updateDisplay() }
    }
    @Published var burstSuperResolution = false {
        didSet { UserDefaults.standard.set(burstSuperResolution, forKey: "burstSuperResolution"); updateDisplay() }
    }
    @Published var fahrenheit = false { didSet { UserDefaults.standard.set(fahrenheit, forKey: "fahrenheit") } }
    @Published var showExtrema = true
    @Published var showOverlays = true {
        didSet {
            UserDefaults.standard.set(showOverlays, forKey: "showMeasurementOverlays")
            if !showOverlays { drawingArea = false }
        }
    }
    @Published var drawingArea = false
    @Published var measurementRegion: ThermalRegion? { didSet { updateAreaMeasurements() } }
    @Published private(set) var areaStatistics: ThermalRegionStatistics?
    var minimumTemperature: Double? { areaStatistics?.minimum ?? picture?.frame.minimum }
    var maximumTemperature: Double? { areaStatistics?.maximum ?? picture?.frame.maximum }
    private func updateAreaMeasurements() {
        areaStatistics = picture.flatMap { picture in measurementRegion.map { $0.statistics(in: picture.frame) } }
    }
    func beginDrawingArea() { showOverlays = true; drawingArea = true }
    func clearMeasurementArea() { drawingArea = false; measurementRegion = nil }
    @Published var point = ThermalPixel(normalizedX: 0.5, normalizedY: 0.5)
    @Published var lockedScale: ThermalScale?
    @Published var minimumColorSpan = 3.0 {
        didSet { UserDefaults.standard.set(minimumColorSpan, forKey: "minimumColorSpan"); updateDisplay(recalculateScale: true) }
    }
    @Published var scaleSmoothing = 1.2 {
        didSet { UserDefaults.standard.set(scaleSmoothing, forKey: "scaleSmoothing"); updateDisplay() }
    }
    @Published var log = ""
    @Published var error: String?
    @Published var notice: String?
    @Published var busy = false
    @Published var settingsAuditRunning = ProcessInfo.processInfo.arguments.contains("--settings-audit")
    @Published var measurements: [MeasurementParameter: UInt16] = [:]
    @Published var shutter: [AutoShutterParameter: UInt16] = [:]
    @Published var images: [ImageParameter: UInt16] = [:]
    @Published var hardwarePalette: CameraPalette?
    let gallery = CaptureGalleryStore()
    @Published var showGallery = false
    @Published var savingCapture = false
    @Published private(set) var savedCaptureCount = 0
    private var pictureCameraMetadata: [String: String] = [:]
    private var controlsReadAt: Date?
    @Published var mirrored = false {
        didSet { UserDefaults.standard.set(mirrored, forKey: "cameraMirrored") }
    }
    func toggleMirror() { mirrored.toggle() }
    @Published var orientation: ThermalOrientation = .clockwise
    @Published private(set) var imageRotation: ThermalOrientation = .upright {
        didSet { UserDefaults.standard.set(imageRotation.rawValue, forKey: "cameraRotation") }
    }
    // Keep turns unwrapped so the fourth tap animates 270 → 360, never back to 0.
    @Published private(set) var imageRotationSteps = 0
    var displayRotationDegrees: Double {
        Double((frozen || !live ? heldOrientation : orientation).rawValue * 90 + imageRotationSteps * 90)
    }
    private var heldOrientation: ThermalOrientation = .clockwise
    var displayOrientation: ThermalOrientation {
        (frozen || !live ? heldOrientation : orientation).rotated(by: imageRotation)
    }
    func rotateImage() {
        imageRotationSteps += 1
        imageRotation = imageRotation.rotated(by: .clockwise)
    }
    let reportURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ThermalProbe-report.txt")
    private let capture = Capture()
    private let pipeline = DisplayPipeline()
    let videoRecorder = ThermalVideoRecorder()
    @Published var videoMode = false
    @Published private(set) var recording = false
    @Published private(set) var finishingRecording = false
    @Published private(set) var recordingElapsed = 0.0
    @Published private(set) var recordingFrames = 0
    private var recordingBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    var canStartRecording: Bool { live && picture != nil && !frozen && !finishingRecording }
    func recordingPresentation() -> CapturePresentation? {
        guard let picture else { return nil }
        var state = CapturePresentation(palette: palette, scale: lockedScale ?? picture.scale,
            orientation: displayOrientation, point: point, fahrenheit: fahrenheit, showExtrema: showExtrema,
            mirrored: mirrored, usesSuperSampling: burstSuperResolution)
        state.region = measurementRegion; state.showOverlays = showOverlays
        return state
    }
    func toggleRecording() {
        if recording { stopRecording(); return }
        guard canStartRecording, let picture, let state = recordingPresentation() else { return }
        do {
            let preview = try CaptureImageExporter.png(picture: picture, presentation: state, demo: demo, annotated: false, width: 256)
            let header = ThermalVideoHeader(demo: demo, metadata: cameraMetadata(), presentation: state, previewPNG: preview)
            try videoRecorder.start(directory: CaptureGalleryStore.videoDirectory, header: header)
            recordingElapsed = 0; recordingFrames = 0; recording = true
            UIApplication.shared.isIdleTimerDisabled = true
        } catch { self.error = "Could not start recording: \(error.localizedDescription)" }
    }
    func stopRecording(reason: Error? = nil) {
        guard recording else { return }
        recording = false; finishingRecording = true
        recordingBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish thermal recording") { [weak self] in
            guard let self else { return }
            UIApplication.shared.endBackgroundTask(self.recordingBackgroundTask); self.recordingBackgroundTask = .invalid
        }
        videoRecorder.stop(reason: reason)
    }
    private var active = false
    private var observers: [NSObjectProtocol] = []
    private var previewWindowStart = 0.0
    private var previewLastUpdate = 0.0
    private var previewWindowKey = ""
    private var reportedBurstFailure: String?
    private var previewUpdates = 0
    private var previewEnhancedUpdates = 0
    private var previewProcessingSeconds = 0.0
    private var previewAgeSeconds = 0.0
    private var previewStageSeconds = [Double](repeating:0,count:7)
    private var displayRevision = 0
    private var scalePreviewEpoch = 0
    private var scalePreviewSequence = 0
    private var displayedScaleSequence = 0
    private var connectionRevision = 0
    private var lastAttempt = Date.distantPast
    private var lastFrame = Date.distantPast
    private var watchdog: Task<Void, Never>?
    private(set) var demo = ProcessInfo.processInfo.arguments.contains("--demo")
    var image: UIImage? { picture?.image ?? fallbackImage }
    var canControl: Bool { live && picture != nil && !demo && !busy && !settingsAuditRunning }
    var unit: String { fahrenheit ? "°F" : "°C" }
    func temperature(_ value: Double?, unit: Bool = true) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f", fahrenheit ? value * 1.8 + 32 : value) + (unit ? " \(self.unit)" : "")
    }
    var spotTemperature: Double? { picture?.frame.celsius[point.index] }
    init() {
        palette = paletteStore.collection.selected
        paletteSubscription = paletteStore.$collection.dropFirst().sink { [weak self] collection in
            guard let self, self.palette != collection.selected else { return }
            self.palette = collection.selected
        }
        showOverlays = UserDefaults.standard.object(forKey: "showMeasurementOverlays") as? Bool ?? true
        fahrenheit = UserDefaults.standard.bool(forKey: "fahrenheit")
        imageRotation = ThermalOrientation(rawValue: UserDefaults.standard.integer(forKey: "cameraRotation")) ?? .upright
        imageRotationSteps = imageRotation.rawValue
        mirrored = UserDefaults.standard.bool(forKey: "cameraMirrored")
        let span = UserDefaults.standard.object(forKey: "minimumColorSpan") as? Double ?? 3
        minimumColorSpan = span.isFinite ? min(10, max(0.5, span)) : 3
        let smoothing = UserDefaults.standard.object(forKey: "scaleSmoothing") as? Double ?? 1.2
        scaleSmoothing = smoothing.isFinite ? min(3, max(0, smoothing)) : 1.2
        if demo && ProcessInfo.processInfo.arguments.contains("--demo-reset-enhancements") {
            UserDefaults.standard.removeObject(forKey: "temporalUpscaling")
            UserDefaults.standard.removeObject(forKey: "burstSuperResolution")
        }
        // New installations prefer multi-frame reconstruction; retain explicit saved choices.
        let defaults = UserDefaults.standard
        temporalUpscaling = temporalUpscalingSupported && defaults.bool(forKey: "temporalUpscaling")
        burstSuperResolution = defaults.object(forKey: "burstSuperResolution") == nil || defaults.bool(forKey: "burstSuperResolution")
        pipeline.configure(palette: palette, scale: nil, minimumSpan: minimumColorSpan, smoothing: scaleSmoothing, temporalUpscaling: temporalUpscaling && !burstSuperResolution, burstSuperResolution: burstSuperResolution)
        capture.onLog = { [weak self] text in Task { @MainActor in self?.append(text) } }
        capture.onRate = { [weak self] text in Task { @MainActor in self?.frameRate = text } }
        capture.onLoading = { [weak self] loading in Task { @MainActor in
            guard let self, self.active else { return }
            self.connecting = loading
        } }
        capture.onStatus = { [weak self] text in Task { @MainActor in
            guard let self, self.active else { return }
            self.status = text
            if text.contains("permission denied") || text.contains("configuration failed") { self.connecting = false }
            if text.contains("disconnected") || text.contains("No accessible") || text.contains("Waiting") { self.live = false }
        } }
        videoRecorder.onProgress = { [weak self] elapsed, count in Task { @MainActor in
            guard let self, self.recording else { return }
            self.recordingElapsed = elapsed; self.recordingFrames = count
        } }
        videoRecorder.onFinish = { [weak self] url, failure in Task { @MainActor in
            guard let self else { return }
            self.recording = false; self.finishingRecording = false
            UIApplication.shared.isIdleTimerDisabled = self.settingsAuditRunning
            if self.recordingBackgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(self.recordingBackgroundTask); self.recordingBackgroundTask = .invalid
            }
            if let failure { self.error = failure }
            if url != nil { self.notice = "Thermal recording saved"; await self.gallery.refresh() }
        } }
        capture.onThermal = { [weak pipeline, weak videoRecorder] frame in
            videoRecorder?.submit(frame); pipeline?.submit(frame)
        }
        pipeline.output = { [weak self] picture in Task { @MainActor in
            guard let self, self.active, self.pipeline.isCurrent(picture) else { return }
            self.lastFrame = Date(); self.live = true; self.connecting = false; self.status = "P2 Pro connected"
            if !self.frozen && picture.upscalingRequested == (self.temporalUpscaling && !self.burstSuperResolution) && picture.burstRequested == self.burstSuperResolution { self.heldOrientation = self.orientation; self.picture = picture; self.pictureCameraMetadata = self.cameraMetadata(); self.fallbackImage = nil; self.recordBurstPreview(picture) }
            if self.recording, let state = self.recordingPresentation() { self.videoRecorder.configure(state) }
        } }
        capture.onFrame = { [weak self] image, _ in Task { @MainActor in
            guard let self, self.active else { return }
            self.lastFrame = Date(); self.live = true; self.connecting = false; self.status = "Video only · enable the raw driver for measurements"
            if !self.frozen { self.heldOrientation = self.orientation; self.picture = nil; self.fallbackImage = image }
        } }
        for name in [NSNotification.Name.AVCaptureDeviceWasConnected, .AVCaptureDeviceWasDisconnected, .EAAccessoryDidConnect, .EAAccessoryDidDisconnect] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.reconnectIfNeeded() }
            })
        }
        EAAccessoryManager.shared().registerForLocalNotifications()
    }
    func start() {
        guard !active else { return }; active = true
        if settingsAuditRunning { UIApplication.shared.isIdleTimerDisabled = true }
        if demo { loadDemo() } else { scan() }
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                if !self.demo && Date().timeIntervalSince(self.lastFrame) > 2.5 && self.live {
                    self.live = false; self.connecting = false; self.status = "Camera disconnected · waiting for P2 Pro"
                }
                self.reconnectIfNeeded()
            }
        }
    }
    private func reconnectIfNeeded() {
        if recording && !live { stopRecording() }
        guard active, !demo, !live, !busy, !settingsAuditRunning,
              Date().timeIntervalSince(lastAttempt) >= 3 else { return }
        connect(automatic: true)
    }
    func stop() {
        stopRecording()
        active = false; live = false; connecting = false; connectionRevision += 1
        watchdog?.cancel(); watchdog = nil; demoStream?.cancel(); demoStream = nil; capture.stop()
    }
    func scan() { stopRecording(); connect(automatic: false) }
    private func connect(automatic: Bool) {
        guard !demo else { loadDemo(); return }
        lastAttempt = Date(); connectionRevision += 1; live = false; connecting = false
        if !automatic {
            frozen = false; pipeline.setBurstPaused(false)
            lockedScale = nil; updateDisplay()
        }
        measurements = [:]; shutter = [:]; images = [:]; hardwarePalette = nil; controlsReadAt = nil
        pipeline.resetTracking(); frameRate = "Waiting for camera"
        append("\(automatic ? "AUTO CONNECT" : "SCAN") camera UI build \(Bundle.main.infoDictionary?["CFBundleVersion"] ?? "?")")
        status = picture == nil ? "Waiting for P2 Pro · connect camera anytime" : "Camera disconnected · reconnecting automatically"
        capture.scan()
    }
    // Count accepted live UI updates separately from the USB acquisition counter.
    // Frame age starts at app receipt, not sensor exposure; this is not display-scanout latency.
    private func recordBurstPreview(_ picture: ThermalPicture) {
        guard let seconds = picture.burstProcessingSeconds, let backend = picture.burstBackend else {
            previewWindowKey = ""; return
        }
        if let reason = picture.burstFailureReason, reason != reportedBurstFailure {
            reportedBurstFailure = reason; append("BURST_GPU_FALLBACK \(reason)")
        }
        let now = ProcessInfo.processInfo.systemUptime
        let key = "\(backend)-\(picture.processingRevision)"
        if key != previewWindowKey || now-previewLastUpdate > 1 {
            previewWindowKey = key; previewWindowStart = now
            previewUpdates = 0; previewEnhancedUpdates = 0; previewProcessingSeconds = 0; previewAgeSeconds = 0; previewStageSeconds = Array(repeating:0,count:7)
        } else {
            previewUpdates += 1; previewProcessingSeconds += seconds
            if picture.burstReconstructed { previewEnhancedUpdates += 1 }
            previewAgeSeconds += max(0,Date().timeIntervalSince(picture.frame.receivedAt))
            let stages = picture.burstStageTimings
            var durations: [Double] = [picture.displayProcessingSeconds,picture.extremaProcessingSeconds]
            durations.append(stages?.alignment ?? 0)
            durations.append(stages?.masks ?? 0)
            durations.append(stages?.coverage ?? 0)
            durations.append(stages?.solve ?? 0)
            durations.append(stages?.blend ?? 0)
            for i in durations.indices { previewStageSeconds[i] += durations[i] }
        }
        previewLastUpdate = now
        let elapsed = now-previewWindowStart
        if elapsed >= 5, previewUpdates > 0 {
            append(String(format:"BURST_PREVIEW backend=%@ seconds=%.3f updates=%d enhanced=%d fps=%.2f processingMs=%.1f receiptToPublicationMs=%.1f",
                backend,elapsed,previewUpdates,previewEnhancedUpdates,Double(previewUpdates)/elapsed,
                previewProcessingSeconds/Double(previewUpdates)*1000,previewAgeSeconds/Double(previewUpdates)*1000))
            let ms = previewStageSeconds.map { $0/Double(previewUpdates)*1000 }
            append(String(format:"BURST_STAGES sortSIMD=%d renderMs=%.2f extremaMs=%.2f alignmentMs=%.2f masksMs=%.2f coverageMs=%.2f solveMs=%.2f blendMs=%.2f",picture.burstStageTimings?.simdAlignment == true ? 1 : 0,ms[0],ms[1],ms[2],ms[3],ms[4],ms[5],ms[6]))
            previewWindowStart = now; previewUpdates = 0; previewEnhancedUpdates = 0; previewProcessingSeconds = 0; previewAgeSeconds = 0; previewStageSeconds = Array(repeating:0,count:7)
        }
    }

    func append(_ text: String) {
        if text.hasPrefix("SETTINGS_AUDIT complete") || text.hasPrefix("SETTINGS_AUDIT aborted") {
            settingsAuditRunning = false; UIApplication.shared.isIdleTimerDisabled = false
        }
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
        log += line; if log.count > 60000 { log = String(log.suffix(45000)) }
        if !FileManager.default.fileExists(atPath: reportURL.path) { FileManager.default.createFile(atPath: reportURL.path, contents: nil) }
        if let handle = try? FileHandle(forWritingTo: reportURL) {
            defer { try? handle.close() }; _ = try? handle.seekToEnd(); try? handle.write(contentsOf: Data(line.utf8))
        }
    }
    func toggleFreeze() { if recording || finishingRecording { return }; if !frozen { heldOrientation = orientation }; frozen.toggle(); pipeline.setBurstPaused(frozen); displayRevision += 1 }
    func toggleScale() {
        setScale(lockedScale == nil ? picture?.scale : nil)
    }
    func setScale(_ scale: ThermalScale?, interactive: Bool = false) {
        if let scale {
            guard scale.lower.isFinite, scale.upper.isFinite, scale.lower >= -1000, scale.upper <= 2000 else { return }
        }
        if interactive && lockedScale == scale { return }
        lockedScale = scale
        if interactive, let scale, let source = picture {
            displayRevision += 1
            pipeline.configure(palette: palette, scale: scale, minimumSpan: minimumColorSpan, smoothing: scaleSmoothing,
                               temporalUpscaling: temporalUpscaling && !burstSuperResolution, burstSuperResolution: burstSuperResolution)
            scalePreviewSequence += 1
            let sequence = scalePreviewSequence, epoch = scalePreviewEpoch, palette = palette
            pipeline.recolor(source, palette: palette, scale: scale) { [weak self] result in
                Task { @MainActor in
                    guard let self, let result, self.active, self.scalePreviewEpoch == epoch,
                          sequence > self.displayedScaleSequence, self.lockedScale != nil, self.palette == palette,
                          self.picture?.capturedAt == source.capturedAt else { return }
                    guard self.picture?.scale != self.lockedScale || result.scale == self.lockedScale else { return }
                    self.displayedScaleSequence = sequence
                    self.picture = result
                }
            }
            return
        }
        updateDisplay(recalculateScale: scale == nil)
    }
    private func updateDisplay(recalculateScale: Bool = false) {
        scalePreviewEpoch += 1
        pipeline.configure(palette: palette, scale: lockedScale, minimumSpan: minimumColorSpan, smoothing: scaleSmoothing, temporalUpscaling: temporalUpscaling && !burstSuperResolution, burstSuperResolution: burstSuperResolution)
        displayRevision += 1
        if frozen || demo || !live, let frame = picture?.frame {
            let revision = displayRevision, palette = palette, capturedAt = picture?.capturedAt ?? Date()
            // Recoloring a frozen frame must preserve its displayed smoothed scale.
            let target = ThermalAutoScale.target(minimum: frame.minimum, maximum: frame.maximum, minimumSpan: minimumColorSpan)
            let scale = lockedScale ?? (recalculateScale ? target : picture?.scale ?? target)
            let extrema = picture.map { (cold: $0.cold, hot: $0.hot) }
            let retained = picture?.burstRequested == true ? picture?.reconstructedTemperatures : nil
            let retainedStatus = retained == nil ? nil : picture?.upscalingStatus
            pipeline.renderStill(frame, palette: palette, scale: scale, capturedAt: capturedAt, extrema: extrema,
                                 temporalUpscaling: temporalUpscaling && !burstSuperResolution, burstSuperResolution: burstSuperResolution,
                                 reconstructedTemperatures: retained, burstStatus: retainedStatus) { [weak self] result in
                Task { @MainActor in
                    guard let self, revision == self.displayRevision else { return }
                    self.picture = result
                }
            }
        }
    }
    func refreshAutomaticCalibration() async {
        guard canControl else { return }
        busy = true; defer { busy = false }
        let revision = connectionRevision
        let enabled = try? await capture.camera.autoShutter(.enabled)
        guard revision == connectionRevision else { return }
        shutter[.enabled] = enabled
    }
    func refreshControls() async {
        guard canControl else { return }
        busy = true; defer { busy = false }
        let revision = connectionRevision
        var m: [MeasurementParameter: UInt16] = [:], s: [AutoShutterParameter: UInt16] = [:], i: [ImageParameter: UInt16] = [:]
        for parameter in MeasurementParameter.allCases { m[parameter] = try? await capture.camera.measurement(parameter) }
        for parameter in [AutoShutterParameter.enabled, .minimumInterval, .maximumInterval] { s[parameter] = try? await capture.camera.autoShutter(parameter) }
        for parameter in [ImageParameter.temporalNoiseReduction, .spatialNoiseReduction, .detailEnhancement, .brightness, .contrast] { i[parameter] = try? await capture.camera.image(parameter) }
        let p = try? await capture.camera.palette()
        guard revision == connectionRevision else { return }
        measurements = m; shutter = s; images = i; hardwarePalette = p; controlsReadAt = Date()
        if m.isEmpty { error = "Camera controls could not be read. Check the connection, then try Refresh." }
        append("UI controls read: measurement=\(m.count) shutter=\(s.count) image=\(i.count) palette=\(p != nil)")
    }
    private func perform(_ title: String, operation: @escaping (P2Camera) async throws -> Void) {
        guard canControl else { return }
        busy = true; error = nil; notice = nil; let revision = connectionRevision
        Task {
            defer { busy = false }
            do {
                try await operation(capture.camera)
                guard revision == connectionRevision else { return }
                pipeline.resetTracking()
                notice = title; append("UI command success: \(title)")
            } catch {
                guard revision == connectionRevision else { return }
                self.error = "Could not apply \(title). \(error)"
                append("UI command failed: \(title): \(error)")
            }
        }
    }
    /// Always query the actual value after a write attempt. A rejected or
    /// interrupted request must not leave an optimistic UI value on screen.
    private func setValue(_ title: String, value: UInt16,
                          read: @escaping (P2Camera) async throws -> UInt16,
                          write: @escaping (P2Camera, UInt16) async throws -> Void,
                          receive: @escaping (UInt16?) -> Void) {
        let revision = connectionRevision
        perform("\(title) = \(value)") { [weak self] camera in
            var failure: Error?
            do { try await write(camera, value) } catch { failure = error }
            let actual = try? await read(camera)
            guard self?.connectionRevision == revision else { throw CameraError.disconnected }
            receive(actual)
            self?.controlsReadAt = Date()
            self?.append("UI readback \(title) requested=\(value) actual=\(actual.map(String.init) ?? "unavailable")")
            if let failure { throw failure }
            guard actual == value else { throw CameraError.invalidArgument("Requested \(value); camera reported \(actual.map(String.init) ?? "unavailable")") }
        }
    }
    func setMeasurement(_ key: MeasurementParameter, value: UInt16) {
        setValue("Measurement \(key)", value: value,
                 read: { try await $0.measurement(key) }, write: { try await $0.setMeasurement(key, rawValue: $1) },
                 receive: { [weak self] in self?.measurements[key] = $0 })
    }
    func setShutter(_ key: AutoShutterParameter, value: UInt16) {
        setValue("Shutter \(key)", value: value,
                 read: { try await $0.autoShutter(key) }, write: { try await $0.setAutoShutter(key, value: $1) },
                 receive: { [weak self] in self?.shutter[key] = $0 })
    }
    func setImage(_ key: ImageParameter, value: UInt16) {
        setValue("Video \(key)", value: value,
                 read: { try await $0.image(key) }, write: { try await $0.setImage(key, value: $1) },
                 receive: { [weak self] in self?.images[key] = $0 })
    }
    func setHardwarePalette(_ palette: CameraPalette) {
        setValue("Video palette", value: UInt16(palette.rawValue),
                 read: { UInt16(try await $0.palette().rawValue) },
                 write: { camera, _ in try await camera.setPalette(palette) },
                 receive: { [weak self] value in self?.hardwarePalette = value.flatMap { UInt8(exactly: $0) }.flatMap(CameraPalette.init(rawValue:)) })
    }
    func correctSensor() { perform("Sensor correction complete") { try await $0.calibrateShutter() } }
    func openSettings() { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
    private func cameraMetadata() -> [String: String] {
        var metadata = ["Camera": demo ? "Simulated scene" : "InfiRay P2 Pro", "Encoding": "Packed YUYV 256×384; lower 192 rows are little-endian UInt16 Kelvin × 64", "Timestamp basis": "App frame receipt time; camera UTC timestamp unavailable", "App version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown", "App build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown", "OS": UIDevice.current.systemVersion, "Delivery rate": frameRate, "Minimum color span (°C)": String(minimumColorSpan), "Scale smoothing (s)": String(scaleSmoothing)]
        if !demo { metadata["USB vendor/product"] = "0bda:5830" }
        for (key, value) in measurements { metadata["Measurement.\(key) (raw)"] = String(value) }
        for (key, value) in shutter { metadata["Shutter.\(key) (raw)"] = String(value) }
        for (key, value) in images { metadata["Video.\(key) (raw)"] = String(value) }
        if let hardwarePalette { metadata["Hardware palette"] = String(describing: hardwarePalette) }
        if let controlsReadAt { metadata["Last settings observation"] = ISO8601DateFormatter().string(from: controlsReadAt) }
        return metadata
    }
    func saveSnapshot() {
        guard let picture, !savingCapture else { return }
        do {
            let superSampled = try picture.reconstructedTemperatures.map { try ThermalSuperSampledPlane(celsius: $0) }
            var presentation = CapturePresentation(palette: picture.palette, scale: picture.scale, orientation: displayOrientation,
                point: point, fahrenheit: fahrenheit, showExtrema: showExtrema, hot: picture.hot, cold: picture.cold, mirrored: mirrored, usesSuperSampling: superSampled != nil)
            presentation.region = measurementRegion
            presentation.showOverlays = showOverlays
            let preview = try CaptureImageExporter.png(picture: picture, presentation: presentation, demo: demo, annotated: false, width: 256)
            var metadata = pictureCameraMetadata
            metadata["Preview enhancement when saved"] = picture.upscalingStatus
            metadata["Frozen when saved"] = String(frozen)
            metadata["Connected when saved"] = String(live)
            metadata["Scale locked when saved"] = String(lockedScale != nil)
            let capture = ThermalCapture(frame: picture.frame, capturedAt: picture.capturedAt, metadata: metadata,
                demo: demo, presentation: presentation, previewPNG: preview, superSampled: superSampled)
            savingCapture = true
            Task {
                defer { savingCapture = false }
                do {
                    try await gallery.save(capture)
                    savedCaptureCount += 1
                    if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .announcement, argument: "Capture saved") }
                    append("Rich capture saved locally with original frame, temperature data and metadata")
                } catch { self.error = "Could not save capture: \(error.localizedDescription)" }
            }
        } catch { self.error = "Could not prepare capture: \(error.localizedDescription)" }
    }
    private var demoStream: Task<Void, Never>?
    private func loadDemo() {
        var data = Data(repeating: 0, count: 196608)
        for y in 0..<192 { for x in 0..<256 {
            let dx = Double(x)-128, dy = Double(y)-98
            let heat = 16 * exp(-(dx*dx/2000 + dy*dy/3000)) + 6 * exp(-(pow(Double(x)-70,2)/400 + pow(Double(y)-110,2)/1200))
            let celsius = ProcessInfo.processInfo.arguments.contains("--demo-low-contrast") ? 22 + heat * 0.02 : 19 + heat + Double(y)/150
            let value = UInt16((273.15 + celsius) * 64), offset = 98304 + (y*256+x)*2
            data[offset] = UInt8(value & 255); data[offset+1] = UInt8(value >> 8)
        } }
        if ProcessInfo.processInfo.arguments.contains("--demo-burst"),
           let base = try? ThermalFrame(yuyv:data) {
            let offsets: [(Double,Double)] = [(-0.65,0.2),(0.12,-0.45),(0.55,0.4),(-0.3,-0.35),(0.8,-0.1),(0.25,0.65),(-0.55,0.55),(0,0)]
            let now = Date()
            for (index, offset) in offsets.enumerated() {
                var shifted = data
                for y in 0..<192 { for x in 0..<256 {
                    let sx = min(255,max(0,Double(x)+offset.0)), sy = min(191,max(0,Double(y)+offset.1))
                    let ix = Int(sx), iy = Int(sy), fx = sx-Double(ix), fy = sy-Double(iy)
                    let jx = min(255,ix+1), jy = min(191,iy+1)
                    let value = (base.celsius[iy*256+ix]*(1-fx)+base.celsius[iy*256+jx]*fx)*(1-fy)
                        + (base.celsius[jy*256+ix]*(1-fx)+base.celsius[jy*256+jx]*fx)*fy
                    let raw = UInt16(((value+273.15)*64).rounded()), i = 98304+(y*256+x)*2
                    shifted[i] = UInt8(raw & 255); shifted[i+1] = UInt8(raw >> 8)
                } }
                if let frame = try? ThermalFrame(yuyv:shifted, receivedAt:now.addingTimeInterval(Double(index-7)*0.04),
                                                transportMetadata:["sequence":String(index)]) { pipeline.submit(frame) }
            }
        } else if let frame = try? ThermalFrame(yuyv: data) { pipeline.submit(frame) }
        status = "Demo · simulated data"; frameRate = "DEMO · 256 × 192"; live = true
        if ProcessInfo.processInfo.arguments.contains("--demo-live") {
            demoStream?.cancel()
            demoStream = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(40))
                    guard let self, self.active, !Task.isCancelled else { return }
                    if !self.frozen, let frame = try? ThermalFrame(yuyv: data) {
                        self.videoRecorder.submit(frame); self.pipeline.submit(frame)
                    }
                }
            }
        }
    }
}
