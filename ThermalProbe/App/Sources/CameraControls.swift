import SwiftUI
import P2CameraKit

struct CameraControls: View {
    @ObservedObject var model: CameraModel
    @State private var diagnostics = false
    var body: some View {
        Group {
            Form {
                if model.settingsAuditRunning { Text("Camera settings audit is running. Settings will be restored when it finishes.").foregroundStyle(.orange) }
                Section("Enhancements") {
                    Toggle("MetalFX temporal upscaling", isOn: $model.temporalUpscaling)
                        .disabled(!model.temporalUpscalingSupported)
                        .accessibilityIdentifier("temporalUpscaling")
                    Text(!model.temporalUpscalingSupported ? "Unavailable on this device (requires iOS 17.4+ and a supported GPU)" :
                        model.temporalUpscaling ? (model.picture?.upscalingStatus ?? "Waiting for raw thermal frames") : "Off · native preview")
                        .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("temporalUpscalingStatus")
                    SettingHelp(text: "Combines frames for a 2× preview. Does not generate extra frames.")
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text("Noise reduction"); Spacer(); Text(model.previewNoiseReduction == 0 ? "Off" : String(format: "%.0f%%", model.previewNoiseReduction * 100)).monospacedDigit().foregroundStyle(.secondary) }
                        Slider(value: $model.previewNoiseReduction, in: 0...1, step: 0.05)
                            .accessibilityLabel("Preview noise reduction")
                        SettingHelp(text: "Smooths small variations while preserving edges. Try 25%.")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text("Edge sharpening"); Spacer(); Text(model.previewSharpness == 0 ? "Off" : String(format: "%.0f%%", model.previewSharpness * 100)).monospacedDigit().foregroundStyle(.secondary) }
                        Slider(value: $model.previewSharpness, in: 0...1, step: 0.05)
                            .accessibilityLabel("Preview edge sharpening")
                        SettingHelp(text: "Makes edges clearer while limiting halos. Try 25–40%.")
                    }
                    if model.previewEnhancements.isEnabled {
                        Text(model.picture?.enhancementStatus ?? "Waiting for raw thermal frames")
                            .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("previewFiltersStatus")
                    }
                    Button("Turn off enhancements") {
                        model.temporalUpscaling = false; model.previewNoiseReduction = 0; model.previewSharpness = 0
                    }
                    DisclosureGroup("About enhancements") {
                        SettingHelp(text: "MetalFX combines current and previous frames at 512 × 384. Slow motion can contribute detail; fast movement may leave artifacts. It does not add temperature samples or generate extra frames.\n\nNoise reduction smooths similar colors while preserving strong boundaries. High levels can soften fine texture. Edge sharpening detects boundaries and boosts local contrast, with limits to reduce halos and noise.\n\nPreview only, including Freeze. The filters work with or without MetalFX; temperature readings and saved source data remain unchanged. Gallery edits and exports use the original frame. Image-only camera mode is unaffected. Higher settings may use more power.")
                    }
                }
                Section("Display") {
                    Picker("Temperature unit", selection: $model.fahrenheit) { Text("Celsius · °C").tag(false); Text("Fahrenheit · °F").tag(true) }.accessibilityIdentifier("temperatureUnit")
                    SettingHelp(text: "Changes displayed units only. The camera measurement stays the same.")
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Minimum color span"); Spacer()
                            Text(String(format: "%.1f %@", model.minimumColorSpan * (model.fahrenheit ? 1.8 : 1), model.unit)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: $model.minimumColorSpan, in: 0.5...10, step: 0.5)
                            .accessibilityLabel("Minimum color span")
                            .accessibilityValue(String(format: "%.1f %@", model.minimumColorSpan * (model.fahrenheit ? 1.8 : 1), model.unit))
                        SettingHelp(text: "Keeps a nearly uniform scene from spreading tiny temperature differences across every color. Higher spans look calmer; lower spans reveal subtler differences. Default: 3°C (5.4°F). Changes colors only, across all palettes. Scale lock overrides this setting.")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Scale smoothing"); Spacer()
                            Text(model.scaleSmoothing == 0 ? "Off" : String(format: "%.1f s", model.scaleSmoothing)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: $model.scaleSmoothing, in: 0...3, step: 0.1).accessibilityLabel("Scale smoothing")
                        SettingHelp(text: "Slows automatic narrowing of the color range to reduce flicker. Higher values settle more slowly; 0 turns smoothing off. The range still widens immediately to include a new hot or cold object. At the default 1.2-second setting, narrowing is mostly settled after about 3.6 seconds. Does not smooth temperature measurements. Frozen and locked scales stay fixed.")
                    }
                    Toggle("Hot and cold markers", isOn: $model.showExtrema)
                    SettingHelp(text: "Marks warm and cool points with their temperatures. A small tolerance keeps the markers from jumping between nearly equal pixels; the side readings still show the frame’s exact minimum and maximum.")
                    Button("Center spot measurement") { model.point = .init(normalizedX: 0.5, normalizedY: 0.5) }
                    SettingHelp(text: "Moves the spot back to the center. Tap or drag anywhere on the image to measure that point.")
                    DisclosureGroup("Viewfinder controls explained") {
                        SettingHelp(text: "Palettes recolor the temperature image in the app without changing measurements. Iron is the default; your later palette choices are remembered.\n\nAuto scale uses a minimum span and gradual narrowing to keep colors stable, while widening immediately for new extremes. Tap it to lock that range so the same temperature keeps the same color; tap again to resume automatic scaling.\n\nFreeze holds the displayed frame and its measurements. Resume returns to the live camera.\n\nRotate turns the image and measurement positions 90° clockwise. It does not change temperatures.\n\nThe camera button saves an editable capture in Gallery with the original camera frame, temperatures and available settings. Open Gallery to measure points or areas, change colors and scale, or export a clean or annotated image to Photos. Share a thermal capture to keep the editable data.")
                    }
                }
                Section {
                    if let raw = model.measurements[.emissivity] {
                        CameraSlider(title: "Emissivity", help: ControlHelp.emissivity, raw: raw, range: 1...128, format: { String(format: "%.3f", $0/128) }) { model.setMeasurement(.emissivity, value: $0) }
                    }
                    if let raw = model.measurements[.transmittance] {
                        CameraSlider(title: "Transmittance", help: ControlHelp.transmittance, raw: raw, range: 1...128, format: { String(format: "%.3f", $0/128) }) { model.setMeasurement(.transmittance, value: $0) }
                    }
                    if let raw = model.measurements[.reflectedTemperature] {
                        CameraSlider(title: "Reflected temperature", help: ControlHelp.reflected, raw: raw, range: 230...max(373, Double(raw)), format: { model.temperature($0-273.15) }) { model.setMeasurement(.reflectedTemperature, value: $0) }
                        if model.measurements[.emissivity] == 128 { SettingHelp(text: "Emissivity is 1.000, so reflected compensation is expected to have no effect.") }
                    }
                    if let raw = model.measurements[.atmosphericTemperature] {
                        CameraSlider(title: "Ambient temperature", help: ControlHelp.ambient, raw: raw, range: 230...max(373, Double(raw)), format: { model.temperature($0-273.15) }) { model.setMeasurement(.atmosphericTemperature, value: $0) }
                        if model.measurements[.transmittance] == 128 { SettingHelp(text: "Transmittance is 1.000, so ambient compensation is expected to have no effect.") }
                    }
                    if let raw = model.measurements[.gain] {
                        Picker("Sensor gain", selection: Binding(get: { raw }, set: { model.setMeasurement(.gain, value: $0) })) {
                            Text("Low").tag(UInt16(0)); Text("High").tag(UInt16(1))
                        }
                        SettingHelp(text: ControlHelp.gain)
                    }
                    if model.measurements.isEmpty {
                        Text(model.busy ? "Reading camera settings…" : "Connect the camera to adjust measurement settings.").foregroundStyle(.secondary)
                    }
                } header: { Text("Measurement") } footer: {
                    Text("Settings are read from the camera. Changes are applied when you release a slider and checked against camera readback. Temperatures are camera estimates; absolute accuracy has not been independently calibrated.")
                }.disabled(!model.canControl)
                Section {
                    DisclosureGroup("Understanding temperature compensation") {
                        SettingHelp(text: "Emissivity\n" + ControlHelp.emissivity + "\n\nTransmittance\n" + ControlHelp.transmittance + "\n\nReflected temperature\n" + ControlHelp.reflected + "\n\nAmbient temperature\n" + ControlHelp.ambient + "\n\nSensor gain\n" + ControlHelp.gain)
                        SettingHelp(text: "These controls are sent to the camera. Acceptance and readback have been tested, but their effect on this camera’s streamed temperature values has not been independently verified. A setting being accepted does not prove compensation is active.\n\nAuto scale can hide changes in the colors. Watch the spot temperature, or lock the scale, when comparing readings. A frozen frame will not show new camera settings until you resume.")
                    }
                }
                Section {
                    Button { model.correctSensor() } label: { Label("Correct sensor now", systemImage: "camera.aperture") }
                    SettingHelp(text: "Briefly closes the shutter to correct uneven response and sensor drift. Expect a click and a short pause. This is not an absolute temperature calibration and does not change factory calibration.")
                    if let raw = model.shutter[.enabled] {
                        Toggle("Automatic correction", isOn: Binding(get: { raw != 0 }, set: { model.setShutter(.enabled, value: $0 ? 1 : 0) }))
                        SettingHelp(text: "Lets the camera perform shutter correction automatically as it operates. Turning it off avoids periodic pauses but can allow drift or unevenness to build up.")
                    }
                    if let raw = model.shutter[.minimumInterval] {
                        CameraSlider(title: "Minimum interval", help: ControlHelp.minimumInterval, raw: raw, range: 5...Double(model.shutter[.maximumInterval] ?? 655), format: { "\(Int($0)) s" }) { model.setShutter(.minimumInterval, value: $0) }
                    }
                    if let raw = model.shutter[.maximumInterval] {
                        CameraSlider(title: "Maximum interval", help: ControlHelp.maximumInterval, raw: raw, range: Double(model.shutter[.minimumInterval] ?? 5)...655, format: { "\(Int($0)) s" }) { model.setShutter(.maximumInterval, value: $0) }
                    }
                } header: { Text("Shutter correction") } footer: {
                    Text("Correction briefly closes the shutter to reduce sensor drift. It does not write factory calibration.")
                }.disabled(!model.canControl)
                Section {
                    HStack {
                        Button("Refresh camera settings") { Task { await model.refreshControls() } }.disabled(!model.canControl)
                        Spacer(); if model.busy { ProgressView() }
                    }
                    SettingHelp(text: "Reads back the camera’s current settings without changing them.")
                    if let notice = model.notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
                    if let error = model.error { Text(error).font(.caption).foregroundStyle(.orange) }
                    Text(model.frameRate).font(.caption).monospacedDigit()
                    Button("Reconnect camera") { model.scan() }.disabled(model.busy || model.demo)
                    SettingHelp(text: "Restarts camera discovery and capture if the stream gets stuck. Normal plug and unplug events are detected automatically.")
                    Button("Open driver settings", action: model.openSettings)
                    SettingHelp(text: "Opens this app’s system settings. Enable P2 Pro Raw USB under Drivers for temperature readings, then reconnect the camera.")
                    Button("Diagnostics") { diagnostics = true }
                    SettingHelp(text: "Shows connection and command logs for troubleshooting. Export shares the diagnostic report.")
                } header: { Text("Connection") }
            }
            .scrollContentBackground(.hidden)
            .task(id: model.live) { if model.live { await model.refreshControls() } }
            .sheet(isPresented: $diagnostics) {
                NavigationStack {
                    ScrollView { Text(model.log.isEmpty ? "No diagnostic entries yet." : model.log).font(.system(.caption, design: .monospaced)).textSelection(.enabled).padding() }
                        .navigationTitle("Diagnostics").navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) { ShareLink("Export", item: model.reportURL) }
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { diagnostics = false } }
                        }
                }
            }
        }.preferredColorScheme(.dark)
    }

}

private struct CameraSlider: View {
    let title: String
    let help: String
    let raw: UInt16
    let range: ClosedRange<Double>
    let format: (Double) -> String
    let apply: (UInt16) -> Void
    @State private var draft: Double = 0
    @State private var editing = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(title); Spacer(); Text(format(editing ? draft : Double(raw))).foregroundStyle(.secondary).monospacedDigit() }
            Slider(value: Binding(get: { editing ? draft : min(range.upperBound, max(range.lowerBound, Double(raw))) }, set: { draft = $0 }), in: range, step: 1) { changing in
                if changing { editing = true }
                else if editing { editing = false; apply(UInt16(draft)) }
            }.accessibilityLabel(title).accessibilityValue(format(editing ? draft : Double(raw)))
                .onAppear { draft = Double(raw) }
            SettingHelp(text: help)
        }.padding(.vertical, 4)
    }
}

private struct SettingHelp: View {
    let text: String
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private enum ControlHelp {
    static let emissivity = "How strongly the surface emits infrared, from nearly 0 to 1. Skin and matte paint usually have high emissivity; shiny metals are lower and reflect more of their surroundings. Match the material rather than using this as a brightness control."
    static let transmittance = "The fraction of infrared that reaches the camera through the viewing path. 1 means no attenuation in the compensation model. Lower values represent a partially absorbing path. This cannot make ordinary glass transparent to thermal infrared."
    static let reflected = "The apparent temperature of the surroundings reflected by the surface—not the surface itself and not necessarily the air. In the usual compensation model it matters more at lower emissivity; at emissivity 1 its contribution vanishes."
    static let ambient = "The temperature of the air between camera and subject, not the sensor’s temperature. In the usual compensation model its contribution vanishes at transmittance 1 and grows as the path absorbs more infrared."
    static let gain = "High gain favors sensitivity to small temperature differences. Low gain is intended for hotter scenes with a wider measurement range. This is a camera setting, not a display brightness control."
    static let minimumInterval = "The shortest requested time between automatic shutter corrections. A shorter interval allows more frequent interruptions. Used when automatic correction is enabled."
    static let maximumInterval = "The longest requested time between automatic shutter corrections. Keep it at least as long as the minimum interval. Actual timing is controlled by the camera firmware."
}
