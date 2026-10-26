import Foundation
import ThermalProbeCore

/// Recording receives acquisition frames before display coalescing. The bounded
/// queue stops with a visible error rather than silently dropping raw frames.
final class ThermalVideoRecorder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "thermal.video.record", qos: .userInitiated)
    private let lock = NSLock()
    private var accepting = false
    private var pending = 0
    private var presentation: CapturePresentation?
    private var writer: ThermalVideoWriter?
    private var firstTime: Double?
    private var failure: Error?
    var onProgress: (@Sendable (Double, Int) -> Void)?
    var onFinish: (@Sendable (URL?, String?) -> Void)?

    func start(directory: URL, header: ThermalVideoHeader) throws {
        let url = directory.appendingPathComponent(header.id.uuidString).appendingPathExtension("thermalvideo")
        try queue.sync {
            writer = try ThermalVideoWriter(url: url, header: header)
            firstTime = nil; failure = nil
        }
        lock.lock(); presentation = header.initialPresentation; pending = 0; accepting = true; lock.unlock()
    }
    func configure(_ value: CapturePresentation) {
        lock.lock(); presentation = value; lock.unlock()
    }
    func submit(_ frame: ThermalFrame) {
        let timestamp = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard accepting, let state = presentation else { lock.unlock(); return }
        guard pending < 12 else { lock.unlock(); stop(reason: ThermalVideoError.overloaded); return }
        pending += 1
        // Enqueue under the same lock as stop so no accepted frame can land after
        // the finalization block.
        queue.async {
            defer { self.lock.lock(); self.pending -= 1; self.lock.unlock() }
            guard let writer = self.writer, self.failure == nil else { return }
            do {
                if self.firstTime == nil { self.firstTime = timestamp }
                let time = timestamp - self.firstTime!
                if writer.count % 25 == 0 {
                    let free = (try FileManager.default.attributesOfFileSystem(forPath: writer.url.deletingLastPathComponent().path)[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
                    guard free > 100_000_000 else { throw ThermalVideoError.storage }
                }
                try writer.append(frame: frame, time: time, presentation: state)
                if writer.count % 5 == 0 { self.onProgress?(time, writer.count) }
            } catch { self.failure = error; self.stop(reason: error) }
        }
        lock.unlock()
    }
    func stop(reason: Error? = nil) {
        lock.lock()
        guard accepting else { lock.unlock(); return }
        accepting = false
        queue.async {
            let writer = self.writer
            var error = self.failure ?? reason
            do { try writer?.finish() } catch let finishError { if error == nil { error = finishError } }
            let url = (writer?.count ?? 0) > 0 ? writer?.url : nil
            self.writer = nil
            self.onFinish?(url, error?.localizedDescription)
        }
        lock.unlock()
    }
}
