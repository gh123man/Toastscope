import SwiftUI
import ThermalProbeCore

/// Draft edits stay local until Apply, including switching between automatic and locked.
struct ScaleRangeEditor: View {
    @ObservedObject var model: CameraModel
    @Environment(\.dismiss) private var dismiss
    @State private var automatic: Bool
    @State private var low: String
    @State private var midpoint: String
    @State private var high: String
    private let fahrenheit: Bool
    private let locale = Locale.current
    private enum Field: String { case low = "Low", midpoint = "Midpoint", high = "High" }
    @FocusState private var focused: Field?

    init(model: CameraModel) {
        self.model = model
        fahrenheit = model.fahrenheit
        let scale = model.lockedScale ?? model.picture?.scale ?? ThermalScale(minimum: 20, maximum: 30)
        let lower = model.fahrenheit ? scale.lower * 1.8 + 32 : scale.lower
        let upper = model.fahrenheit ? scale.upper * 1.8 + 32 : scale.upper
        _automatic = State(initialValue: model.lockedScale == nil)
        _low = State(initialValue: Self.format(lower))
        _midpoint = State(initialValue: Self.format((lower + upper) / 2))
        _high = State(initialValue: Self.format(upper))
    }

    private static func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...3)))
    }
    private var unit: String { fahrenheit ? "°F" : "°C" }
    private func number(_ text: String) -> Double? {
        guard let value = try? Double(text, format: .number.locale(locale), lenient: false), value.isFinite else { return nil }
        return value
    }
    private func celsius(_ value: Double) -> Double { fahrenheit ? (value - 32) / 1.8 : value }
    private var range: ThermalScale? {
        guard let lower = number(low), let upper = number(high), number(midpoint) != nil,
              celsius(lower) >= -1000, celsius(upper) <= 2000,
              celsius(upper) - celsius(lower) >= 0.499999 else { return nil }
        return ThermalScale(minimum: celsius(lower), maximum: celsius(upper))
    }
    private func value(_ field: Field) -> String {
        switch field { case .low: low; case .midpoint: midpoint; case .high: high }
    }
    private func binding(_ field: Field) -> Binding<String> {
        switch field { case .low: $low; case .midpoint: $midpoint; case .high: $high }
    }
    private func synchronize(_ field: Field) {
        if field == .midpoint {
            if let center = number(midpoint), let lower = number(low), let upper = number(high) {
                let halfSpan = (upper - lower) / 2
                low = Self.format(center - halfSpan)
                high = Self.format(center + halfSpan)
            }
        } else if let lower = number(low), let upper = number(high) {
            midpoint = Self.format((lower + upper) / 2)
        }
    }
    private func fitFrame() {
        guard let frame = model.picture?.frame else { return }
        let scale = ThermalAutoScale.target(minimum: frame.minimum, maximum: frame.maximum, minimumSpan: model.minimumColorSpan)
        let lower = fahrenheit ? scale.lower * 1.8 + 32 : scale.lower
        let upper = fahrenheit ? scale.upper * 1.8 + 32 : scale.upper
        low = Self.format(lower); high = Self.format(upper); midpoint = Self.format((lower + upper) / 2)
        automatic = false
        focused = nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Scale mode", selection: $automatic) {
                        Text("Automatic").tag(true)
                        Text("Locked").tag(false)
                    }.pickerStyle(.segmented).accessibilityIdentifier("scaleMode")
                } footer: {
                    Text(automatic ? "The color range follows the scene. Lock it to use your own temperatures." : "The color range stays fixed as the scene changes. Temperature readings are unchanged.")
                }
                Section {
                    VStack(spacing: 8) {
                        LinearGradient(colors: model.palette.stops.map(Color.init(rgb:)), startPoint: .leading, endPoint: .trailing)
                            .frame(height: 18).clipShape(RoundedRectangle(cornerRadius: 5))
                        HStack {
                            Text(low); Spacer(); Text(midpoint); Spacer(); Text(high + " " + unit)
                        }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }.accessibilityHidden(true)
                    rangeField(.low)
                    rangeField(.midpoint)
                    rangeField(.high)
                } header: { Text("Temperature range · \(unit)") }
                footer: {
                    if !automatic, range == nil {
                        Text("Enter valid temperatures with High at least \(fahrenheit ? "0.9°F" : "0.5°C") above Low, between \(fahrenheit ? "−1768°F and 3632°F" : "−1000°C and 2000°C").")
                            .foregroundStyle(.orange).accessibilityIdentifier("scaleRangeError")
                    } else {
                        Text("Move Midpoint to shift the entire range without changing its width. Change Low or High to widen or narrow it.")
                    }
                }.disabled(automatic)
                Section {
                    Button("Fit current frame", systemImage: "arrow.up.left.and.arrow.down.right", action: fitFrame)
                        .disabled(model.picture == nil)
                } footer: {
                    Text("Choose a starting range from the current image, then adjust it. Changes take effect when you tap Apply.")
                }
            }
            .navigationTitle("Scale range")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        model.setScale(automatic ? nil : range)
                        dismiss()
                    }.disabled(!automatic && range == nil).accessibilityIdentifier("applyScaleRange")
                }
            }
        }.presentationDetents([.large])
    }

    private func rangeField(_ field: Field) -> some View {
        HStack(spacing: 12) {
            Text(field.rawValue).frame(width: 76, alignment: .leading)
            TextField(field.rawValue, text: binding(field))
                .keyboardType(.numbersAndPunctuation).submitLabel(.done).multilineTextAlignment(.trailing)
                .monospacedDigit().focused($focused, equals: field)
                .accessibilityIdentifier("scale\(field.rawValue)")
                .accessibilityLabel("\(field.rawValue) temperature in \(unit)")
                .onChange(of: value(field)) { _, _ in
                    if focused == field { synchronize(field) }
                }
                .onSubmit { synchronize(field); focused = nil }
            if focused == field, !value(field).isEmpty {
                Button { binding(field).wrappedValue = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 32, height: 44)
                }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Clear \(field.rawValue.lowercased()) temperature")
                    .accessibilityIdentifier("scale\(field.rawValue)Clear")
            }
            Text(unit).foregroundStyle(.secondary)
            HStack(spacing: 0) {
                Button { step(field, by: -0.5) } label: { Image(systemName: "minus").frame(width: 44, height: 44) }
                    .accessibilityLabel("Decrease \(field.rawValue.lowercased())")
                Divider().frame(height: 20)
                Button { step(field, by: 0.5) } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                    .accessibilityLabel("Increase \(field.rawValue.lowercased())")
            }.buttonStyle(.borderless).background(.quaternary, in: Capsule())
        }
    }
    private func step(_ field: Field, by amount: Double) {
        guard let current = number(value(field)) else { return }
        focused = nil
        binding(field).wrappedValue = Self.format(current + amount)
        synchronize(field)
    }
}
