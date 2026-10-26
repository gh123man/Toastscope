import SwiftUI
import P2CameraKit

struct CameraControls: View {
    @ObservedObject var model: CameraModel
    let onClose: () -> Void
    @State private var diagnostics = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { cameraControls } label: {
                        settingsRow("Camera Controls", symbol: "camera", detail: "Measurement and shutter correction")
                    }.accessibilityIdentifier("settingsCamera")
                    NavigationLink { postProcessing } label: {
                        settingsRow("Post-processing", symbol: "wand.and.stars", detail: "Resolution and color scale")
                    }.accessibilityIdentifier("settingsProcessing")
                    NavigationLink { display } label: {
                        settingsRow("Display", symbol: "thermometer.medium", detail: "Units and measurement markers")
                    }.accessibilityIdentifier("settingsDisplay")
                    NavigationLink { connection } label: {
                        settingsRow("Connection", symbol: "cable.connector", detail: "Driver and diagnostics")
                    }.accessibilityIdentifier("settingsConnection")
                    NavigationLink { help } label: {
                        settingsRow("Help", symbol: "questionmark.circle", detail: "Viewfinder and temperature guide")
                    }.accessibilityIdentifier("settingsHelp")
                    NavigationLink { about } label: {
                        settingsRow("About Toastscope", symbol: "info.circle", detail: "Compatibility and app information")
                    }.accessibilityIdentifier("settingsAbout")
                }
            }
            .modifier(SettingsPage(title: "Settings", onClose: onClose))
        }
        .task(id: model.live) { if model.live { await model.refreshControls() } }
        .sheet(isPresented: $diagnostics) {
            NavigationStack {
                ScrollView {
                    Text(model.log.isEmpty ? "No diagnostic entries yet." : model.log)
                        .font(.system(.caption, design: .monospaced)).textSelection(.enabled).padding()
                }
                .navigationTitle("Diagnostics").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { ShareLink("Export", item: model.reportURL) }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { diagnostics = false } }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func settingsRow(_ title: String, symbol: String, detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical, 4)
        } icon: { Image(systemName: symbol) }
    }

    private var cameraControls: some View {
        Form {
            Section {
                NavigationLink("Measurement") { measurementSettings }
                    .accessibilityIdentifier("settingsMeasurement")
                NavigationLink("Shutter Correction") { shutterSettings }
                    .accessibilityIdentifier("settingsShutter")
            } footer: { Text("Controls applied directly to the connected camera.") }
            Section {
                HStack {
                    Button("Refresh camera settings") { Task { await model.refreshControls() } }
                        .disabled(!model.canControl)
                    Spacer()
                    if model.busy { ProgressView() }
                }
                if let notice = model.notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .modifier(SettingsPage(title: "Camera Controls", onClose: onClose))
    }

    private var measurementSettings: some View {
        Form {
            Section {
                if let raw = model.measurements[.emissivity] {
                    CameraSlider(title: "Emissivity", raw: raw, range: 1...128, format: { String(format: "%.3f", $0/128) }) { model.setMeasurement(.emissivity, value: $0) }
                }
                if let raw = model.measurements[.transmittance] {
                    CameraSlider(title: "Transmittance", raw: raw, range: 1...128, format: { String(format: "%.3f", $0/128) }) { model.setMeasurement(.transmittance, value: $0) }
                }
                if let raw = model.measurements[.reflectedTemperature] {
                    CameraSlider(title: "Reflected temperature", raw: raw, range: 230...max(373, Double(raw)), format: { model.temperature($0-273.15) }) { model.setMeasurement(.reflectedTemperature, value: $0) }
                    if model.measurements[.emissivity] == 128 { SettingHelp(text: "Emissivity is 1.000, so reflected compensation is expected to have no effect.") }
                }
                if let raw = model.measurements[.atmosphericTemperature] {
                    CameraSlider(title: "Ambient temperature", raw: raw, range: 230...max(373, Double(raw)), format: { model.temperature($0-273.15) }) { model.setMeasurement(.atmosphericTemperature, value: $0) }
                    if model.measurements[.transmittance] == 128 { SettingHelp(text: "Transmittance is 1.000, so ambient compensation is expected to have no effect.") }
                }
                if let raw = model.measurements[.gain] {
                    Picker("Sensor gain", selection: Binding(get: { raw }, set: { model.setMeasurement(.gain, value: $0) })) {
                        Text("Low").tag(UInt16(0)); Text("High").tag(UInt16(1))
                    }
                }
                if model.measurements.isEmpty {
                    Text(model.busy ? "Reading camera settings…" : "Connect the camera to adjust measurement settings.").foregroundStyle(.secondary)
                }
            } header: { Text("Measurement") } footer: {
                Text("Settings are read from the camera. Changes are applied when you release a slider and checked against camera readback. Temperatures are camera estimates; absolute accuracy has not been independently calibrated.")
            }.disabled(!model.canControl)
            Section {
                NavigationLink("About temperature compensation") { compensationHelp }
            }
        }
        .modifier(SettingsPage(title: "Measurement", onClose: onClose))
    }

    private var shutterSettings: some View {
        Form {
            Section {
                Button { model.correctSensor() } label: { Label("Correct sensor now", systemImage: "camera.aperture") }
                SettingHelp(text: "Briefly closes the shutter to correct uneven response and sensor drift. Expect a click and a short pause. This is not an absolute temperature calibration and does not change factory calibration.")
                if let raw = model.shutter[.enabled] {
                    Toggle("Automatic correction", isOn: Binding(get: { raw != 0 }, set: { model.setShutter(.enabled, value: $0 ? 1 : 0) }))
                    SettingHelp(text: "Lets the camera perform shutter correction automatically as it operates. Turning it off avoids periodic pauses but can allow drift or unevenness to build up.")
                }
                if let raw = model.shutter[.minimumInterval] {
                    CameraSlider(title: "Minimum interval", raw: raw, range: 5...Double(model.shutter[.maximumInterval] ?? 655), format: { "\(Int($0)) s" }) { model.setShutter(.minimumInterval, value: $0) }
                }
                if let raw = model.shutter[.maximumInterval] {
                    CameraSlider(title: "Maximum interval", raw: raw, range: Double(model.shutter[.minimumInterval] ?? 5)...655, format: { "\(Int($0)) s" }) { model.setShutter(.maximumInterval, value: $0) }
                }
            } header: { Text("Shutter correction") } footer: {
                Text("Correction briefly closes the shutter to reduce sensor drift. It does not write factory calibration.")
            }.disabled(!model.canControl)
            Section {
                DisclosureGroup("About shutter timing") {
                    SettingHelp(text: ControlHelp.minimumInterval)
                    SettingHelp(text: ControlHelp.maximumInterval)
                }
            }
        }
        .modifier(SettingsPage(title: "Shutter Correction", onClose: onClose))
    }

    private var postProcessing: some View {
        Form {
            Section("Enhancements") {
                Toggle("Multi-frame super-resolution", isOn: $model.burstSuperResolution)
                    .accessibilityIdentifier("burstSuperResolution")
                if model.burstSuperResolution {
                    Text(model.picture?.burstRequested == true ? model.picture!.upscalingStatus : "Waiting for raw thermal frames")
                        .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("burstSuperResolutionStatus")
                }
                Toggle("MetalFX temporal upscaling", isOn: $model.temporalUpscaling)
                    .disabled(!model.temporalUpscalingSupported || model.burstSuperResolution)
                    .accessibilityIdentifier("temporalUpscaling")
                Text(model.burstSuperResolution ? "Paused" : !model.temporalUpscalingSupported ? "Unavailable on this device" :
                    model.temporalUpscaling ? (model.picture?.upscalingStatus ?? "Waiting for raw thermal frames") : "Off · native preview")
                    .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("temporalUpscalingStatus")
            }
            Section("Automatic Color Scale") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Minimum color span"); Spacer()
                        Text(String(format: "%.1f %@", model.minimumColorSpan * (model.fahrenheit ? 1.8 : 1), model.unit)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $model.minimumColorSpan, in: 0.5...10, step: 0.5)
                        .accessibilityLabel("Minimum color span")
                        .accessibilityValue(String(format: "%.1f %@", model.minimumColorSpan * (model.fahrenheit ? 1.8 : 1), model.unit))
                    SettingHelp(text: "Higher spans keep colors calmer; lower spans reveal subtler differences. Scale lock overrides this setting.")
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Scale smoothing"); Spacer()
                        Text(model.scaleSmoothing == 0 ? "Off" : String(format: "%.1f s", model.scaleSmoothing)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $model.scaleSmoothing, in: 0...3, step: 0.1).accessibilityLabel("Scale smoothing")
                    SettingHelp(text: "Slows color-range narrowing to reduce flicker. The range still widens immediately for new extremes. Measurements are unchanged.")
                }
            }
        }
        .modifier(SettingsPage(title: "Post-processing", onClose: onClose))
    }

    private var display: some View {
        Form {
            Section {
                Picker("Temperature unit", selection: $model.fahrenheit) {
                    Text("Celsius · °C").tag(false)
                    Text("Fahrenheit · °F").tag(true)
                }.accessibilityIdentifier("temperatureUnit")
            } footer: { Text("Changes displayed units only. The camera measurement stays the same.") }
            Section("Measurements") {
                Toggle("Measurement overlays", isOn: $model.showOverlays)
                Toggle("Hot and cold markers", isOn: $model.showExtrema).disabled(!model.showOverlays)
                Button("Center spot measurement") { model.point = .init(normalizedX: 0.5, normalizedY: 0.5) }
            }
        }
        .modifier(SettingsPage(title: "Display", onClose: onClose))
    }

    private var connection: some View {
        Form {
            Section {
                Text(model.status).foregroundStyle(.secondary)
                Text(model.frameRate).font(.caption).monospacedDigit()
                Button("Reconnect camera") { model.scan() }.disabled(model.busy || model.demo)
            } footer: { Text("Restarts discovery and capture. Plug and unplug events are detected automatically.") }
            Section {
                Button("Open driver settings", action: model.openSettings)
            } footer: { Text("Enable Toastscope USB Camera under Drivers in system settings, then reconnect the camera.") }
            Section {
                Button("Diagnostics") { diagnostics = true }
            } footer: { Text("View connection and command logs, or export a diagnostic report.") }
        }
        .modifier(SettingsPage(title: "Connection", onClose: onClose))
    }

    private var help: some View {
        Form {
            Section {
                NavigationLink("Viewfinder controls") { viewfinderHelp }
                NavigationLink("Temperature compensation") { compensationHelp }
            }
        }
        .modifier(SettingsPage(title: "Help", onClose: onClose))
    }

    private var about: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image("ToastscopeMark").resizable().scaledToFit().frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 14)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Toastscope").font(.title2.weight(.semibold))
                        Text("Thermal Camera & Recorder").foregroundStyle(.secondary)
                        Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—") · Build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 8)
            }
            Section("Compatible hardware") {
                Text("Requires a compatible USB-C thermal camera. Supports the USB-C InfiRay P2 Pro with USB identifier 0bda:5830.")
                Text("Direct USB capture requires an M-series iPad and has been verified on an M4 iPad Pro. Direct iPhone USB capture is not supported.")
                    .foregroundStyle(.secondary)
            }
            Section("Independent app") {
                Text("Toastscope is independently developed and is not affiliated with, endorsed by, or sponsored by InfiRay or the camera manufacturer. Third-party product names identify compatible hardware and belong to their respective owners.")
            }
        }
        .modifier(SettingsPage(title: "About Toastscope", onClose: onClose))
    }

    private var viewfinderHelp: some View {
        Form {
            Section {
                SettingHelp(text: "Palettes recolor the temperature image in the app without changing measurements. Your last palette choice is remembered. Tap + at the end of the palette strip to create a custom gradient. Use Manage palettes to reorder palettes, clone a default, or delete a custom palette. Default palettes cannot be deleted. Saved captures keep their original colors even if you delete a palette.\n\nAuto scale uses a minimum span and gradual narrowing to keep colors stable, while widening immediately for new extremes. Tap it to lock that range so the same temperature keeps the same color; tap again to resume automatic scaling.\n\nFreeze holds the displayed frame and its measurements. Resume returns to the live camera.\n\nRotate turns the image and measurement positions 90° clockwise. It does not change temperatures.\n\nThe camera button saves an editable capture in Gallery with the original camera frame, temperatures and available settings. Open Gallery to measure points or areas, change colors and scale, or export a clean or annotated image to Photos. Share a thermal capture to keep the editable data.")
            }
            Section("Measurement Markers") {
                SettingHelp(text: "Hot and cold markers show warm and cool points. A small tolerance keeps markers from jumping between nearly equal pixels; the side readings still show the frame’s exact minimum and maximum.")
                SettingHelp(text: "Tap or drag on the image to measure a point. Draw area in the bottom controls lets you drag a box that limits the high and low readings and markers. Tap Area to redraw or clear it. The color scale and histogram still use the entire image. Hide overlays hides the box, high, low and spot markers while keeping measurements active. Center spot measurement in Display moves the spot back to the center.")
            }
        }
        .modifier(SettingsPage(title: "Viewfinder", onClose: onClose))
    }

    private var compensationHelp: some View {
        Form {
            Section {
                SettingHelp(text: "Emissivity\n" + ControlHelp.emissivity + "\n\nTransmittance\n" + ControlHelp.transmittance + "\n\nReflected temperature\n" + ControlHelp.reflected + "\n\nAmbient temperature\n" + ControlHelp.ambient + "\n\nSensor gain\n" + ControlHelp.gain)
                SettingHelp(text: "These controls are sent to the camera. Acceptance and readback have been tested, but their effect on this camera’s streamed temperature values has not been independently verified. A setting being accepted does not prove compensation is active.\n\nAuto scale can hide changes in the colors. Watch the spot temperature, or lock the scale, when comparing readings. A frozen frame will not show new camera settings until you resume.")
            }
        }
        .modifier(SettingsPage(title: "Temperature Guide", onClose: onClose))
    }
}

private struct SettingsPage: ViewModifier {
    let title: String
    let onClose: () -> Void
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .accessibilityLabel("Close camera controls")
                }
            }
    }
}

private struct CameraSlider: View {
    let title: String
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
