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
    init(destination: URL) { self.destination = destination }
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
        if count == 75 || (streaming && count >= 25) {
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
                try bytes.write(to: destination, options: .atomic)
                if !streaming { print("SAVED \(bytes.count) bytes \(destination.path)"); exit(0) }
            }
            catch { print(error); exit(4) }
        }
    }
}
let path = CommandLine.arguments.dropFirst().first ?? "research/evidence/frame.yuyv"
let probe = Probe(destination: URL(fileURLWithPath: path))
print("CAMERA_AUTH \(AVCaptureDevice.authorizationStatus(for: .video).rawValue)")
AVCaptureDevice.requestAccess(for: .video) { allowed in
    guard allowed else { print("CAMERA_PERMISSION_DENIED"); exit(5) }
    probe.queue.async { do { try probe.start() } catch { print("ERROR \(error)"); exit(6) } }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 45) {
    if !probe.streaming || probe.count == 0 { print("TIMEOUT frames=\(probe.count)"); exit(7) }
}
RunLoop.main.run()
