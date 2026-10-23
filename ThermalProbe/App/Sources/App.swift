import SwiftUI
import AVFoundation
import ExternalAccessory
import ThermalProbeCore
import P2CameraKit

@main struct ThermalProbeApp: App {
    @StateObject private var model = ProbeModel()
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(model.status).font(.headline)
                        if !model.frameRate.isEmpty { Text(model.frameRate).monospacedDigit().font(.subheadline) }
                        if let image = model.image {
                            Text(model.temperatures).font(.title3).monospacedDigit()
                            Image(uiImage: image).resizable().interpolation(.none).scaledToFit().frame(maxHeight: 500)
                            if !model.temperatures.hasPrefix("Image only") {
                                Text("Reported temperatures; calibration and camera effects have not been independently validated.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Button("Scan / Capture") { model.scan() }.buttonStyle(.borderedProminent)
                            ShareLink("Export report", item: model.reportURL).buttonStyle(.bordered)
                        }
                        Button("Open driver settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        Text("First scan with no camera attached. Then plug the P2 Pro directly into this unlocked iPhone or iPad and scan again. Allow camera access when asked.").font(.callout)
                        Text(model.log).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }.padding()
                }.navigationTitle("P2 Pro USB Test")
            }.onAppear {
                model.scan()
                if ProcessInfo.processInfo.arguments.contains("--open-driver-settings"),
                   let url = URL(string: UIApplication.openSettingsURLString) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { UIApplication.shared.open(url) }
                }
            }
        }
    }
}

@MainActor final class ProbeModel: ObservableObject {
    @Published var log = ""
    @Published var status = "Ready"
    @Published var image: UIImage?
    @Published var temperatures = ""
    @Published var frameRate = ""
    let reportURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ThermalProbe-report.txt")
    private let capture = Capture()
    private var observers: [NSObjectProtocol] = []
    init() {
        capture.onLog = { [weak self] message in Task { @MainActor in self?.append(message) } }
        capture.onRate = { [weak self] value in Task { @MainActor in self?.frameRate = value } }
        capture.onStatus = { [weak self] message in Task { @MainActor in self?.status = message } }
        capture.onFrame = { [weak self] image, values in Task { @MainActor in
            self?.image = image; self?.temperatures = values; self?.status = "Receiving thermal frames"
        } }
        for name in [NSNotification.Name.AVCaptureDeviceWasConnected, .AVCaptureDeviceWasDisconnected, .EAAccessoryDidConnect, .EAAccessoryDidDisconnect] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                Task { @MainActor in self?.append("EVENT \(n.name.rawValue)"); self?.scan() }
            })
        }
        EAAccessoryManager.shared().registerForLocalNotifications()
    }
    func append(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        log += line
        if log.count > 80000 { log = String(log.suffix(60000)) }
        if !FileManager.default.fileExists(atPath: reportURL.path) { FileManager.default.createFile(atPath: reportURL.path, contents: nil) }
        do {
            let handle = try FileHandle(forWritingTo: reportURL)
            defer { try? handle.close() }
            try handle.seekToEnd(); try handle.write(contentsOf: Data(line.utf8))
        } catch { status = "Report write failed: \(error.localizedDescription)" }
    }
    func scan() {
        image = nil
        temperatures = ""
        frameRate = ""
        let device = UIDevice.current
        var system = utsname(); uname(&system)
        let machine = withUnsafePointer(to: &system.machine) { p in p.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) } }
        append("SCAN hardware=\(machine) system=\(device.systemName) \(device.systemVersion) os=\(ProcessInfo.processInfo.operatingSystemVersionString)")
        let accessories = EAAccessoryManager.shared().connectedAccessories
        append("ExternalAccessory count=\(accessories.count)")
        for a in accessories { append("EA name=\(a.name) model=\(a.modelNumber) firmware=\(a.firmwareRevision) protocols=\(a.protocolStrings)") }
        if ProcessInfo.processInfo.arguments.contains("--usb-diagnostics") {
            append(ThermalUSBProbe())
        } else {
            append("Supported camera and DriverKit APIs enabled. Experimental USB diagnostics disabled.")
        }
        status = "Scanning for P2 Pro"
        capture.scan()
    }
}

final class Capture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    var onLog: ((String) -> Void)?
    var onStatus: ((String) -> Void)?
    var onRate: ((String) -> Void)?
    var onFrame: ((UIImage, String) -> Void)?
    let queue = DispatchQueue(label: "thermal.capture")
    let session = AVCaptureSession()
    var frames = 0
    var lastDisplay = Date.distantPast
    let camera = P2Camera()
    var rawConnected = false
    var auditStarted = false
    var nucTestConsumed = false
    var rawGeneration = 0
    var rawReads = 0
    var rateTime = 0.0
    var rateFrames = 0
    var rateCaptured: UInt64 = 0
    var lastRawSequence: UInt64 = 0
    var sequenceGaps: UInt64 = 0
    var lastRawFrameTime = 0.0
    func scan() {
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            self.queue.async {
                self.onLog?("Camera permission=\(allowed)")
                guard allowed else { self.onStatus?("Camera permission denied — enable it in Settings"); return }
                self.configure()
            }
        }
    }
    func configure() {
        rawGeneration += 1
        camera.disconnect(); rawConnected = false; auditStarted = false
        session.stopRunning()
        do { try camera.connect(); rawConnected = true }
        catch { onLog?("Camera library discovery: \(error)") }
        if rawConnected {
            frames = 0; rawReads = 0
            rateTime = 0; rateFrames = 0; rateCaptured = 0
            lastRawSequence = 0; sequenceGaps = 0
            lastRawFrameTime = ProcessInfo.processInfo.systemUptime
            onStatus?("Reading original USB data")
            readRawFrame(generation: rawGeneration)
            return
        }
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.external, .builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices
        for d in all { onLog?("Camera name=\(d.localizedName) type=\(d.deviceType.rawValue) model=\(d.modelID)") }
        let external = all.filter { $0.deviceType == .external }
        onLog?("External camera count=\(external.count)")
        for device in external {
            for format in device.formats {
                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
                let rates = format.videoSupportedFrameRateRanges.map { "\($0.minFrameRate)-\($0.maxFrameRate)" }.joined(separator: ",")
                onLog?("External format \(dimensions.width)x\(dimensions.height) subtype=\(String(subtype, radix: 16)) fps=\(rates)")
            }
        }
        guard let device = external.first(where: { $0.formats.contains(where: Self.matches) }) else {
            session.stopRunning()
            onStatus?("No accessible P2 Pro camera found")
            onLog?("No external camera advertising 256x384. This result alone does not prove hardware absence or universal impossibility.")
            return
        }
        session.stopRunning()
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { throw ProbeError.input }
            session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            guard session.canAddOutput(output) else { throw ProbeError.output }
            session.addOutput(output)
            session.sessionPreset = .inputPriority
            try device.lockForConfiguration()
            let matchingFormats = device.formats.filter(Self.matches)
            device.activeFormat = matchingFormats.first {
                CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_422YpCbCr8_yuvs
            } ?? matchingFormats[0]
            device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 25)
            device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 25)
            device.unlockForConfiguration()
            onLog?("Selected \(device.activeFormat); output formats=\(output.availableVideoPixelFormatTypes)")
            let supported = output.availableVideoPixelFormatTypes
            let preferred = [kCVPixelFormatType_422YpCbCr8_yuvs,
                             kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                             kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            guard let pixelFormat = preferred.first(where: supported.contains) else { throw ProbeError.rawFormat }
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat]
            onLog?(pixelFormat == kCVPixelFormatType_422YpCbCr8_yuvs ?
                "Packed YUYV output: temperature decoder enabled" :
                "Converted output: image preview only; temperature decoder disabled")
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            session.commitConfiguration()
            frames = 0
            session.startRunning()
            onStatus?("Capture started — waiting for frames")
            onLog?("Capture running=\(session.isRunning)")
        } catch {
            session.commitConfiguration()
            onStatus?("Capture configuration failed")
            onLog?("Capture configuration failed: \(error)")
        }
    }
    func readRawFrame(generation: Int) {
        guard generation == rawGeneration, rawConnected else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let sample: CameraFrame?
        do { sample = try camera.readFrame() }
        catch {
            onLog?("Camera read failed: \(error)"); onStatus?("Camera disconnected or driver unavailable — reconnect and scan")
            rawConnected = false; camera.disconnect(); return
        }
        let bytes = sample?.raw
        let sequence = sample?.sequence ?? lastRawSequence
        let captured = sample?.statistics.captured ?? rateCaptured
        let dropped = sample?.statistics.queueDrops ?? 0
        let report = sample.map { "RAW library sequence=\($0.sequence) captured=\($0.statistics.captured) queueDrops=\($0.statistics.queueDrops) errors=\($0.statistics.packetErrors) malformed=\($0.statistics.malformedPackets) transferErrors=\($0.statistics.transferErrors)" }
        rawReads += 1
        if let bytes {
            if lastRawSequence != 0 && sequence > lastRawSequence + 1 { sequenceGaps += sequence - lastRawSequence - 1 }
            lastRawSequence = sequence
            lastRawFrameTime = now
            frames += 1
            if !auditStarted && ProcessInfo.processInfo.arguments.contains("--camera-command-audit") {
                auditStarted = true
                let testNUC = !nucTestConsumed && ProcessInfo.processInfo.arguments.contains("--camera-nuc-test")
                nucTestConsumed = nucTestConsumed || testNUC
                Task { await CameraCommandAudit.run(camera: camera, nuc: testNUC, writes: ProcessInfo.processInfo.arguments.contains("--camera-command-roundtrip"), log: { [weak self] in self?.onLog?($0) }) }
            }
            if rateTime == 0 { rateTime = now; rateFrames = frames; rateCaptured = captured }
            if frames == 1 {
                let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("P2-first-raw-frame.yuyv")
                do { try bytes.write(to: url); onLog?("Saved first direct USB frame: \(bytes.count) unchanged bytes") }
                catch { onLog?("Raw frame save failed: \(error)") }
            }
            if sample?.hasValidRadiometry == true {
                renderThermal(bytes, stride: 512, evidenceFrame: frames == 1 || frames % 250 == 0)
            } else { onStatus?("Camera warming up — waiting for temperature data") }
        }
        if sample != nil && rateTime > 0 && now - rateTime >= 5 {
            let elapsed = now - rateTime
            let deliveredFPS = Double(frames - rateFrames) / elapsed
            let capturedFPS = Double(captured >= rateCaptured ? captured - rateCaptured : 0) / elapsed
            onRate?(String(format: "%.1f fps • USB %.1f fps • %llu skipped", deliveredFPS, capturedFPS, sequenceGaps))
            onLog?(String(format: "RATE seconds=%.3f delivered=%d fps=%.3f usbFPS=%.3f sequence=%llu gaps=%llu queueDrops=%llu", elapsed, frames - rateFrames, deliveredFPS, capturedFPS, sequence, sequenceGaps, dropped))
            onLog?(report ?? "No frame ready")
            rateTime = now; rateFrames = frames; rateCaptured = captured
        }
        if now - lastRawFrameTime > 2 && rawReads % 200 == 0 {
            onStatus?("Waiting for raw USB frames — reconnect camera if needed")
            onLog?(report ?? "No frame ready")
        }
        // Drain queued frames immediately; otherwise yield while USB runs independently.
        queue.asyncAfter(deadline: .now() + (bytes == nil ? 0.005 : 0)) { self.readRawFrame(generation: generation) }
    }
    static func matches(_ format: AVCaptureDevice.Format) -> Bool {
        let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        return d.width == 256 && d.height == 384 && format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 25 && $0.maxFrameRate >= 25 }
    }
    enum ProbeError: Error { case input, output, rawFormat }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        frames += 1
        if frames == 1 || frames % 250 == 0 { onLog?("FRAME \(frames) \(CVPixelBufferGetWidth(buffer))x\(CVPixelBufferGetHeight(buffer)) pixelFormat=\(String(CVPixelBufferGetPixelFormatType(buffer),radix:16))") }
        let evidenceFrame = frames == 1 || frames % 250 == 0
        guard evidenceFrame || Date().timeIntervalSince(lastDisplay) >= 0.1 else { return }
        lastDisplay = Date()
        guard CVPixelBufferGetWidth(buffer) == 256, CVPixelBufferGetHeight(buffer) == 384 else { return }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let pixelFormat = CVPixelBufferGetPixelFormatType(buffer)
        if pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
            pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange {
            // The top 192 rows are the camera's visual image. Never interpret
            // the converted bottom half as the original radiometric bytes.
            guard CVPixelBufferGetPlaneCount(buffer) == 2,
                  CVPixelBufferGetWidthOfPlane(buffer, 0) == 256,
                  CVPixelBufferGetHeightOfPlane(buffer, 0) >= 192,
                  let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return }
            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            guard stride >= 256 else { return }
            let source = base.assumingMemoryBound(to: UInt8.self)
            var gray = [UInt8](repeating: 0, count: 256 * 192)
            var checksum: UInt64 = 14695981039346656037
            for row in 0..<192 {
                for column in 0..<256 {
                    let sample = source[row * stride + column]
                    checksum = (checksum ^ UInt64(sample)) &* 1099511628211
                    gray[row * 256 + column] = pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ?
                        UInt8(clamping: (Int(sample) - 16) * 255 / 219) : sample
                }
            }
            guard let provider = CGDataProvider(data: Data(gray) as CFData),
                  let cg = CGImage(width: 256, height: 192, bitsPerComponent: 8, bitsPerPixel: 8,
                      bytesPerRow: 256, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
            if evidenceFrame {
                onLog?("PREVIEW frame=\(frames) stride=\(stride) lumaChecksum=\(String(checksum, radix: 16)); no temperature decoding")
            }
            if frames == 1 { onStatus?("Live thermal image") }
            onFrame?(UIImage(cgImage: cg), "Image only — temperature readings unavailable in this camera mode")
            return
        }
        guard pixelFormat == kCVPixelFormatType_422YpCbCr8_yuvs else { return }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let bytes = Data(bytes: base, count: stride * 384)
        renderThermal(bytes, stride: stride, evidenceFrame: evidenceFrame)
    }
    func renderThermal(_ bytes: Data, stride: Int, evidenceFrame: Bool) {
        guard let frame = try? ThermalFrame(yuyv: bytes, bytesPerRow: stride) else { return }
        if evidenceFrame {
            onLog?(String(format: "THERMAL frame=%d stride=%d min=%.3f center=%.3f max=%.3f Celsius", frames, stride, frame.minimum, frame.center, frame.maximum))
        }
        if frames == 1 { onStatus?("Live thermal camera") }
        let span = max(0.5, frame.maximum - frame.minimum)
        var rgba = [UInt8](); rgba.reserveCapacity(256 * 192 * 4)
        for t in frame.celsius {
            let v = UInt8(max(0, min(255, (t - frame.minimum) / span * 255)))
            rgba.append(contentsOf: [v, v, v, 255])
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData), let cg = CGImage(width: 256, height: 192, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 1024, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        onFrame?(UIImage(cgImage: cg), String(format: "Min %.2f °C • Center %.2f °C • Max %.2f °C", frame.minimum, frame.center, frame.maximum))
    }
}
