import Foundation
import P2CameraKit

/// Explicit developer audit. Every mutation is journaled before USB I/O and
/// restored/read back before moving to the next property. Never flashes firmware.
enum CameraSettingsAudit {
    struct Setting {
        let name: String
        let read: () async throws -> UInt16
        let write: (UInt16) async throws -> Void
        let values: (UInt16) -> [UInt16]
    }
    struct Trial: Codable {
        var requested: UInt16
        var actual: UInt16?
        var error: String?
    }
    struct Result: Codable {
        var name: String
        var original: UInt16?
        var trials: [Trial] = []
        var restored = false
        var error: String?
    }
    struct Journal: Codable {
        var started = Date()
        var complete = false
        var results: [Result] = []
    }
    static func run(camera: P2Camera, log: @escaping @Sendable (String) -> Void) async {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("P2-settings-audit.json")
        var journal = Journal()
        func save() throws { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; try encoder.encode(journal).write(to: url, options: .atomic) }
        if let data = try? Data(contentsOf: url), let previous = try? JSONDecoder().decode(Journal.self, from: data),
           previous.results.contains(where: { $0.original != nil && !$0.restored }) {
            log("SETTINGS_AUDIT aborted: previous unrestored setting; recover from journal before another run")
            return
        }
        func neighbors(_ original: UInt16) -> [UInt16] { [original, original == UInt16.max ? original-1 : original+1] }
        var settings: [Setting] = []
        settings.append(Setting(name: "palette.path0", read: { UInt16(try await camera.palette().rawValue) }, write: { value in
            guard let p = CameraPalette(rawValue: UInt8(value)) else { throw CameraError.invalidArgument("palette") }
            try await camera.setPalette(p)
        }, values: { _ in CameraPalette.allCases.map { UInt16($0.rawValue) } }))
        for p in ImageParameter.allCases {
            let maxima: [UInt16] = [3,3,6,255,255,5,255,255,1,3]
            settings.append(Setting(name: "image.\(p)", read: { try await camera.image(p) }, write: { try await camera.setImage(p, value: $0) }, values: { _ in Array(0...maxima[Int(p.rawValue)]) }))
        }
        for p in MeasurementParameter.allCases {
            settings.append(Setting(name: "measurement.\(p)", read: { try await camera.measurement(p) }, write: { try await camera.setMeasurement(p, rawValue: $0) }, values: { original in
                switch p {
                case .emissivity, .transmittance: return Array(1...128)
                case .reflectedTemperature, .atmosphericTemperature: return Array(230...max(373, original))
                case .gain: return [0,1]
                case .distance: return neighbors(original) // unit encoding still unresolved; no UI range claimed
                }
            }))
        }
        // Respect the camera's paired min/max constraint while enumerating intervals.
        let minimum = (try? await camera.autoShutter(.minimumInterval)) ?? 5
        let maximum = (try? await camera.autoShutter(.maximumInterval)) ?? 60
        for p in AutoShutterParameter.allCases {
            settings.append(Setting(name: "shutter.\(p)", read: { try await camera.autoShutter(p) }, write: { try await camera.setAutoShutter(p, value: $0) }, values: { original in
                switch p {
                case .enabled, .protectionEnabled: return [0,1]
                case .minimumInterval: return Array(5...max(5, maximum))
                case .maximumInterval: return Array(max(5, minimum)...655)
                default: return neighbors(original)
                }
            }))
        }
        // Protection fields have no published verified P2 ranges: changed-value
        // spot checks, not a false claim of exhaustive 16-bit range validation.
        for p in OverexposureParameter.allCases {
            settings.append(Setting(name: "overexposure.\(p)", read: { try await camera.overexposure(p) }, write: { try await camera.setOverexposure(p, value: $0) }, values: { p == .enabled ? [0,1] : neighbors($0) }))
        }
        log("SETTINGS_AUDIT begin properties=\(settings.count); video and UI ranges exhaustive; other fields changed-value spot checks")
        for setting in settings {
            var result = Result(name: setting.name)
            do { result.original = try await setting.read() }
            catch { result.error = "read: \(error)"; journal.results.append(result); try? save(); log("SETTINGS_AUDIT \(setting.name) UNREADABLE \(error)"); continue }
            let original = result.original!
            journal.results.append(result)
            let index = journal.results.count-1
            do { try save() } catch { log("SETTINGS_AUDIT aborted: cannot save restoration journal"); return }
            log("SETTINGS_AUDIT \(setting.name) begin original=\(original)")
            var failures = 0
            for value in setting.values(original) {
                var trial = Trial(requested: value)
                do {
                    try await setting.write(value)
                    trial.actual = try await setting.read()
                } catch {
                    trial.error = String(describing: error); failures += 1
                    // Let the mailbox settle, then independently record the value
                    // rather than treating a failed request as an unchanged setting.
                    try? await Task.sleep(for: .milliseconds(80))
                    trial.actual = try? await setting.read()
                }
                journal.results[index].trials.append(trial)
                do { try save() } catch { log("SETTINGS_AUDIT journal write failed; restoring and aborting"); failures = Int.max; break }
                if let error = trial.error { log("SETTINGS_AUDIT \(setting.name) value=\(value) REJECTED \(error) actual=\(trial.actual.map(String.init) ?? "unknown")") }
                else if trial.actual != value { log("SETTINGS_AUDIT \(setting.name) value=\(value) CLAMPED actual=\(trial.actual.map(String.init) ?? "unknown")") }
                if trial.actual == nil { break } // broken connection: restore before doing anything else
                try? await Task.sleep(for: .milliseconds(15))
            }
            do {
                try await setting.write(original)
                let restored = try await setting.read()
                guard restored == original else { throw CameraError.invalidArgument("restore expected \(original), got \(restored)") }
                journal.results[index].restored = true
                try save()
                log("SETTINGS_AUDIT \(setting.name) RESTORED trials=\(journal.results[index].trials.count) rejected=\(failures)")
            } catch {
                journal.results[index].error = "restore: \(error)"; try? save()
                log("SETTINGS_AUDIT aborted: \(setting.name) RESTORE FAILED original=\(original) error=\(error)")
                return
            }
            if failures == Int.max { return }
        }
        journal.complete = true
        do { try save(); log("SETTINGS_AUDIT complete; all readable settings restored") }
        catch { log("SETTINGS_AUDIT aborted: final journal write failed") }
    }
}
