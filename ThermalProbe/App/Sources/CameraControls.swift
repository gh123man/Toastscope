import SwiftUI
import P2CameraKit

struct CameraControls: View {
    @ObservedObject var model: CameraModel
    @Environment(\.dismiss) private var dismiss
    @State private var diagnostics = false
    var body: some View {
        NavigationStack {
            Form {
                if model.settingsAuditRunning { Text("Camera settings audit is running. Settings will be restored when it finishes.").foregroundStyle(.orange) }
                Section("Display") {
                    Picker("Temperature unit", selection: $model.fahrenheit) { Text("Celsius · °C").tag(false); Text("Fahrenheit · °F").tag(true) }.accessibilityIdentifier("temperatureUnit")
                    Toggle("Hot and cold markers", isOn: $model.showExtrema)
                    Button("Center spot measurement") { model.point = .init(normalizedX: 0.5, normalizedY: 0.5) }
                }
                Section {
                    if let raw = model.measurements[.emissivity] {
                        CameraSlider(title: "Emissivity", raw: raw, range: 1...128, format: { String(format: "%.3f", $0/128) }) { model.setMeasurement(.emissivity, value: $0) }
                    }
                    if let raw = model.measurements[.transmittance] {
                        CameraSlider(title: "Transmittance", raw: raw, range: 1...128, format: { String(format: "%.3f", $0/128) }) { model.setMeasurement(.transmittance, value: $0) }
                    }
                    if let raw = model.measurements[.reflectedTemperature] {
                        CameraSlider(title: "Reflected temperature", raw: raw, range: 230...max(373, Double(raw)), format: { model.temperature($0-273.15) }) { model.setMeasurement(.reflectedTemperature, value: $0) }
                    }
                    if let raw = model.measurements[.atmosphericTemperature] {
                        CameraSlider(title: "Ambient temperature", raw: raw, range: 230...max(373, Double(raw)), format: { model.temperature($0-273.15) }) { model.setMeasurement(.atmosphericTemperature, value: $0) }
                    }
                    if let raw = model.measurements[.gain] {
                        Picker("Sensor gain", selection: Binding(get: { raw }, set: { model.setMeasurement(.gain, value: $0) })) {
                            Text("Low").tag(UInt16(0)); Text("High").tag(UInt16(1))
                        }
                    }
                    if model.measurements.isEmpty { Text(model.busy ? "Reading camera settings…" : "Connect the camera to adjust measurement settings.").foregroundStyle(.secondary) }
                } header: { Text("Measurement") } footer: {
                    Text("Settings are read from the camera. Changes are applied when you release a slider and checked against camera readback. Temperatures are camera estimates; absolute accuracy has not been independently calibrated.")
                }.disabled(!model.canControl)
                Section {
                    Button { model.correctSensor() } label: { Label("Correct sensor now", systemImage: "camera.aperture") }
                    if let raw = model.shutter[.enabled] {
                        Toggle("Automatic correction", isOn: Binding(get: { raw != 0 }, set: { model.setShutter(.enabled, value: $0 ? 1 : 0) }))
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
                    DisclosureGroup("Camera video processing") {
                        Text("These settings affect the camera’s separate video output. The main view uses raw temperatures and its own palettes, so these effects are not shown there.").font(.caption).foregroundStyle(.secondary)
                        if let palette = model.hardwarePalette {
                            Picker("Video palette", selection: Binding(get: { palette }, set: model.setHardwarePalette)) {
                                ForEach(CameraPalette.allCases, id: \.self) { Text(String(describing: $0)).tag($0) }
                            }
                        }
                        ForEach([ImageParameter.temporalNoiseReduction, .spatialNoiseReduction, .detailEnhancement, .brightness, .contrast], id: \.self) { key in
                            if let raw = model.images[key] {
                                CameraSlider(title: imageTitle(key), raw: raw, range: 0...imageMaximum(key), format: { String(Int($0)) }) { model.setImage(key, value: $0) }
                            }
                        }
                    }
                }.disabled(!model.canControl)
                Section {
                    HStack {
                        Button("Refresh camera settings") { Task { await model.refreshControls() } }.disabled(!model.canControl)
                        Spacer(); if model.busy { ProgressView() }
                    }
                    if let notice = model.notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
                    if let error = model.error { Text(error).font(.caption).foregroundStyle(.orange) }
                    Text(model.frameRate).font(.caption).monospacedDigit()
                    Button("Reconnect camera") { model.scan() }.disabled(model.busy || model.demo)
                    Button("Open driver settings", action: model.openSettings)
                    Button("Diagnostics") { diagnostics = true }
                } header: { Text("Connection") }
            }
            .navigationTitle("Camera controls").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await model.refreshControls() }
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
    private func imageTitle(_ key: ImageParameter) -> String {
        switch key { case .temporalNoiseReduction: return "Temporal noise reduction"; case .spatialNoiseReduction: return "Spatial noise reduction"; case .detailEnhancement: return "Detail enhancement"; case .brightness: return "Brightness"; default: return "Contrast" }
    }
    private func imageMaximum(_ key: ImageParameter) -> Double {
        switch key { case .temporalNoiseReduction, .spatialNoiseReduction: return 3; case .detailEnhancement: return 6; default: return 255 }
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
                else { editing = false; apply(UInt16(draft)) }
            }.accessibilityLabel(title).accessibilityValue(format(editing ? draft : Double(raw)))
                .onAppear { draft = Double(raw) }
        }.padding(.vertical, 4)
    }
}
