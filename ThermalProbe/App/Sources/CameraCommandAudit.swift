import Foundation
import P2CameraKit

// Explicit diagnostic launch mode; the normal app never probes or changes settings.
enum CameraCommandAudit {
    static func run(camera: P2Camera, nuc: Bool, writes: Bool, log: @escaping @Sendable (String) -> Void) async {
        log("AUDIT begin writes=\(writes)")
        for item in DeviceInfo.allCases {
            do { let data=try await camera.deviceInformation(item); log("AUDIT info.\(item) OK bytes=\(data.count)") }
            catch { log("AUDIT info.\(item) ERROR \(error)") }
        }
        do { let value=try await camera.palette(); log("AUDIT palette OK \(value)") }
        catch { log("AUDIT palette ERROR \(error)") }
        for p in MeasurementParameter.allCases {
            do { let value=try await camera.measurement(p); log("AUDIT measurement.\(p) OK raw=\(value)") }
            catch { log("AUDIT measurement.\(p) ERROR \(error)") }
        }
        for p in AutoShutterParameter.allCases {
            do { let value=try await camera.autoShutter(p); log("AUDIT autoShutter.\(p) OK raw=\(value)") }
            catch { log("AUDIT autoShutter.\(p) ERROR \(error)") }
        }
        for p in ImageParameter.allCases {
            do { let value=try await camera.image(p); log("AUDIT image.\(p) OK raw=\(value)") }
            catch { log("AUDIT image.\(p) ERROR \(error)") }
        }
        for p in OverexposureParameter.allCases {
            do { let value=try await camera.overexposure(p); log("AUDIT overexposure.\(p) OK raw=\(value)") }
            catch { log("AUDIT overexposure.\(p) ERROR \(error)") }
        }
        await check("shutterState", log) { String(describing:try await camera.shutterState()) }
        await check("shutterReferenceSDK", log) { String(try await camera.shutterReference(sdkVariant:true)) }
        await check("shutterReferenceLegacy", log) { String(try await camera.shutterReference(sdkVariant:false)) }
        await check("sensorReference", log) { String(try await camera.sensorReference()) }
        await check("firmwareMaximum", log) { String(try await camera.firmwareMaximum()) }
        await check("firmwareMinimum", log) { String(try await camera.firmwareMinimum()) }
        await check("firmwareExtrema", log) { (try await camera.firmwareExtrema()).map { String(format:"%02x",$0) }.joined() }
        let a=try! CameraPoint(x:128,y:96), b=try! CameraPoint(x:130,y:98)
        await check("firmwarePoint", log) { String(try await camera.firmwareTemperature(at:a)) }
        await check("firmwareLine", log) { String((try await camera.firmwareLine(from:a,to:b)).count) }
        await check("firmwareRectangle", log) { String((try await camera.firmwareRectangle(from:a,to:b)).count) }
        if writes { await roundtrip(camera,log) }
        if nuc {
            await check("calibrateShutter",log) { try await camera.calibrateShutter(); return "accepted (explicitly approved single test)" }
        }
        log("AUDIT complete")
    }
    static func check(_ name: String, _ log: (String)->Void, _ block: () async throws -> String) async {
        do { log("AUDIT \(name) OK \(try await block())") } catch { log("AUDIT \(name) ERROR \(error)") }
    }
    static func roundtrip(_ camera: P2Camera, _ log: @escaping @Sendable (String)->Void) async {
        do {
            let saved=try await camera.palette()
            do {
                for palette in CameraPalette.allCases {
                    try await camera.setPalette(palette)
                    guard try await camera.palette() == palette else { throw CameraError.malformedResponse }
                    log("AUDIT setPalette.\(palette) PASS")
                }
            } catch { log("AUDIT setPalette ERROR \(error)") }
            try await camera.setPalette(saved); log("AUDIT palette RESTORED")
        } catch { log("AUDIT palette restore/read ERROR \(error)") }
        for p in MeasurementParameter.allCases {
            do {
                let saved=try await camera.measurement(p)
                let changed: UInt16 = p == .gain ? (saved == 0 ? 1 : 0) : (p == .emissivity || p == .transmittance) ? (saved > 1 ? saved-1 : 2) : saved+1
                do {
                    try await camera.setMeasurement(p,rawValue:changed)
                    guard try await camera.measurement(p) == changed else { throw CameraError.malformedResponse }
                    log("AUDIT setMeasurement.\(p) PASS")
                } catch { log("AUDIT setMeasurement.\(p) ERROR \(error)") }
                try await camera.setMeasurement(p,rawValue:saved)
                guard try await camera.measurement(p) == saved else { throw CameraError.malformedResponse }
                log("AUDIT measurement.\(p) RESTORED")
            } catch { log("AUDIT measurement.\(p) restore/read ERROR \(error)") }
        }
        // Write original values to verify setters without altering protection behavior.
        for p in AutoShutterParameter.allCases {
            await check("setAutoShutter.\(p)",log) { let old=try await camera.autoShutter(p); try await camera.setAutoShutter(p,value:old); guard try await camera.autoShutter(p) == old else { throw CameraError.malformedResponse }; return "PASS same-value readback" }
        }
        for p in ImageParameter.allCases {
            await check("setImage.\(p)",log) { let old=try await camera.image(p); try await camera.setImage(p,value:old); guard try await camera.image(p) == old else { throw CameraError.malformedResponse }; return "PASS same-value readback" }
        }
        for p in OverexposureParameter.allCases {
            await check("setOverexposure.\(p)",log) { let old=try await camera.overexposure(p); try await camera.setOverexposure(p,value:old); guard try await camera.overexposure(p) == old else { throw CameraError.malformedResponse }; return "PASS same-value readback" }
        }
    }
}
