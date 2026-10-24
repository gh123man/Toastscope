import AVFoundation
import Foundation

func isP2Format(_ f: AVCaptureDevice.Format) -> Bool { let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription); return d.width == 256 && d.height == 384 }

final class Probe: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "thermal.probe")
    let destination: URL
    var count = 0
    var began: Date?
    let streaming = CommandLine.arguments.contains("--stream")
    let burstDirectory: URL?
    let burstCount: Int
    var burstFrames: [[String: Any]] = []
    var firstBurstTime: Double?
    init(destination: URL, burstDirectory: URL? = nil, burstCount: Int = 12) {
        self.destination = destination; self.burstDirectory = burstDirectory; self.burstCount = burstCount
    }
    func start() throws {
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)
        for d in discovery.devices {
            print("DEVICE \(d.localizedName) id=\(d.uniqueID) model=\(d.modelID)")
        }
        guard let d = discovery.devices.first(where: { $0.modelID.contains("22576") || $0.uniqueID.lowercased().contains("0bda5830") || $0.formats.contains(where: { isP2Format($0) }) }) else {
            throw NSError(domain: "P2ProNotFound", code: 1)
        }
        session.beginConfiguration()
        session.addInput(try AVCaptureDeviceInput(device: d))
        for f in d.formats { print("FORMAT \(f)") }
        guard let format = d.formats.first(where: { isP2Format($0) }) else { throw NSError(domain: "NoRadiometricFormat", code: 2) }
        try d.lockForConfiguration()
        d.activeFormat = format
        d.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 25)
        d.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 25)
        d.unlockForConfiguration()
        let output = AVCaptureVideoDataOutput()
        print("OUTPUT_FORMATS \(output.availableVideoPixelFormatTypes)")
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_422YpCbCr8_yuvs]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(output)
        session.commitConfiguration()
        session.startRunning()
        print("RUNNING \(session.isRunning)")
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        count += 1
        if began == nil { began = Date() }
        if count == 75 || (streaming && count >= 25) || (burstDirectory != nil && count >= 25) {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            let type = CVPixelBufferGetPixelFormatType(buffer)
            if count == 75 { print("CAPTURE frames=\(count) seconds=\(Date().timeIntervalSince(began!)) width=\(width) height=\(height) stride=\(stride) format=\(String(type,radix:16))") }
            guard type == kCVPixelFormatType_422YpCbCr8_yuvs, width == 256, height == 384, let base = CVPixelBufferGetBaseAddress(buffer) else { exit(3) }
            var bytes = Data()
            for row in 0..<height { bytes.append(base.advanced(by: row * stride).assumingMemoryBound(to: UInt8.self), count: width * 2) }
            do {
                if let burstDirectory {
                    let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                    guard time.isFinite else { print("INVALID_SAMPLE_TIME"); exit(8) }
                    if firstBurstTime == nil { firstBurstTime = time }
                    let relative = time - firstBurstTime!
                    guard relative >= 0, relative < Double(burstCount)/25 + 0.1 else { print("BURST_TIME_DISCONTINUITY; retry capture"); exit(8) }
                    let sequence = Int((relative*25).rounded())
                    guard sequence == burstFrames.count else { print("BURST_FRAME_GAP; retry capture"); exit(8) }
                    let filename = String(format: "frame-%03d.yuyv", sequence)
                    try bytes.write(to: burstDirectory.appendingPathComponent(filename), options: .atomic)
                    burstFrames.append(["file": filename, "sequence": sequence, "time": relative])
                    if burstFrames.count == burstCount {
                        let manifest: [String: Any] = ["schemaVersion": 1, "width": 256, "height": 192,
                            "format": "packed-yuyv-256x384", "source": "Mac AVFoundation original packed frames; not iPad validation", "frames": burstFrames]
                        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted,.sortedKeys])
                        try data.write(to: burstDirectory.appendingPathComponent("manifest.json"), options: .atomic)
                        print("SAVED \(burstCount) original frames and manifest to \(burstDirectory.path)"); exit(0)
                    }
                } else {
                    try bytes.write(to: destination, options: .atomic)
                }
                if burstDirectory == nil && !streaming { print("SAVED \(bytes.count) bytes \(destination.path)"); exit(0) }
            }
            catch { print(error); exit(4) }
        }
    }
}
let path = CommandLine.arguments.dropFirst().first ?? "research/evidence/frame.yuyv"
var burstCount = 12
if let index = CommandLine.arguments.firstIndex(of: "--frames") {
    guard index+1 < CommandLine.arguments.count, let count = Int(CommandLine.arguments[index+1]), (2...250).contains(count) else { print("Expected --frames 2...250"); exit(2) }
    burstCount = count
}
var burstDirectory: URL?
if let index = CommandLine.arguments.firstIndex(of: "--burst-directory") {
    guard index+1 < CommandLine.arguments.count else { print("Missing burst directory"); exit(2) }
    let url = URL(fileURLWithPath: CommandLine.arguments[index+1])
    guard !FileManager.default.fileExists(atPath: url.path) else { print("Burst directory already exists; choose a new path"); exit(2) }
    do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    catch { print(error); exit(2) }
    burstDirectory = url
}
let probe = Probe(destination: URL(fileURLWithPath: path), burstDirectory: burstDirectory, burstCount: burstCount)
print("CAMERA_AUTH \(AVCaptureDevice.authorizationStatus(for: .video).rawValue)")
AVCaptureDevice.requestAccess(for: .video) { allowed in
    guard allowed else { print("CAMERA_PERMISSION_DENIED"); exit(5) }
    probe.queue.async { do { try probe.start() } catch { print("ERROR \(error)"); exit(6) } }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 45) {
    if !probe.streaming || probe.count == 0 { print("TIMEOUT frames=\(probe.count)"); exit(7) }
}
RunLoop.main.run()
