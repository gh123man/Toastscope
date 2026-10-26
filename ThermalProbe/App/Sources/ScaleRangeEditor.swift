import SwiftUI
import ThermalProbeCore

/// Shared by the live camera, saved stills, and recording playback.
@MainActor protocol ScaleRangeControlling: ObservableObject {
    var scaleValue: ThermalScale { get }
    var scaleIsLocked: Bool { get }
    var scaleModeName: String { get }
    var scalePalette: ThermalPalette { get }
    var scaleFahrenheit: Bool { get }
    var scaleFrame: ThermalFrame? { get }
    var scaleMinimumSpan: Double { get }
    func applyScale(_ scale: ThermalScale?, interactive: Bool)
}

extension ScaleRangeControlling {
    var scaleModeName: String { scaleIsLocked ? "Locked" : "Auto" }
    var scaleMinimumSpan: Double { 3 }
    var scaleUnit: String { scaleFahrenheit ? "°F" : "°C" }
    func scaleTemperature(_ value: Double, unit: Bool = true) -> String {
        String(format: "%.1f", scaleFahrenheit ? value * 1.8 + 32 : value) + (unit ? " \(scaleUnit)" : "")
    }
    func applyScale(_ scale: ThermalScale?) { applyScale(scale, interactive: false) }
}

extension CameraModel: ScaleRangeControlling {
    var scaleValue: ThermalScale { lockedScale ?? picture?.scale ?? ThermalScale(minimum: 20, maximum: 30) }
    var scaleIsLocked: Bool { lockedScale != nil }
    var scalePalette: ThermalPalette { palette }
    var scaleFahrenheit: Bool { fahrenheit }
    var scaleFrame: ThermalFrame? { picture?.frame }
    var scaleMinimumSpan: Double { minimumColorSpan }
    func applyScale(_ scale: ThermalScale?, interactive: Bool) { setScale(scale, interactive: interactive) }
}

/// An inline legend that expands into a range slider; values edit in their handles.
struct ScaleRangeEditor<Model: ScaleRangeControlling>: View {
    @ObservedObject var model: Model
    @Binding var editing: Bool
    @Binding var typing: Bool
    var identifierPrefix = ""
    @State private var viewport = ThermalScaleViewport()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var domain: ThermalScale? { viewport.domain }
    @State private var dragStart: ThermalScale?
    @State private var dragTravel: Double?
    @Namespace private var sliderCoordinates
    @State private var activeField: ThermalScale.Handle?
    @State private var entryScale: ThermalScale?
    @State private var text = ""
    @State private var error: String?

    private var scale: ThermalScale { entryScale ?? model.scaleValue }
    private var span: Double { scale.upper - scale.lower }
    @MainActor static func compactWidth(for model: Model) -> CGFloat {
        let scale = model.scaleValue
        let font = UIFont.monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .regular)
        let labels = [scale.lower, (scale.lower + scale.upper) / 2, scale.upper]
        let width = labels.map { (model.scaleTemperature($0, unit: false) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let minimum = ("-999.9" as NSString).size(withAttributes: [.font: font]).width
        return max(44, 20 + ceil(max(minimum, width)))
    }
    private func gradient(in limits: ThermalScale) -> LinearGradient {
        let axisSpan = limits.upper - limits.lower
        // Preserve temperature/color positions even when the live range moves
        // outside the held axis during the reframe cooldown.
        return LinearGradient(colors: model.scalePalette.stops.reversed().map(Color.init(rgb:)),
            startPoint: UnitPoint(x: 0.5, y: (limits.upper - scale.upper) / axisSpan),
            endPoint: UnitPoint(x: 0.5, y: (limits.upper - scale.lower) / axisSpan))
    }
    private func displayed(_ value: Double) -> Double { model.scaleFahrenheit ? value * 1.8 + 32 : value }
    private func celsius(_ value: Double) -> Double { model.scaleFahrenheit ? (value - 32) / 1.8 : value }
    private func value(_ field: ThermalScale.Handle, in scale: ThermalScale) -> Double {
        switch field { case .low: scale.lower; case .high: scale.upper; case .midpoint: (scale.lower + scale.upper) / 2 }
    }
    private func title(_ field: ThermalScale.Handle) -> String {
        switch field { case .low: "Low"; case .high: "High"; case .midpoint: "Mid" }
    }
    private func identifier(_ field: ThermalScale.Handle) -> String {
        switch field { case .low: "Low"; case .high: "High"; case .midpoint: "Midpoint" }
    }
    private func reframe() {
        viewport.fit(scale)
    }

    var body: some View {
        VStack(spacing: 4) {
            let buttonLayout = editing ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            buttonLayout {
                Button {
                    cancelEntry()
                    model.applyScale(model.scaleIsLocked ? nil : model.scaleValue)
                    reframe()
                } label: {
                    Image(systemName: !model.scaleIsLocked ? "lock.open" : "lock.fill")
                        .frame(width: 44, height: 44)
                }.accessibilityIdentifier(identifierPrefix + "toggleScaleLock")
                    .accessibilityLabel(!model.scaleIsLocked ? "Lock scale" : "Use automatic scale")
                    .accessibilityValue(model.scaleIsLocked ? "Locked" : model.scaleModeName == "Auto" ? "Automatic" : model.scaleModeName)
                Button {
                    guard commitEntry() else { return }
                    editing.toggle()
                } label: {
                    Image(systemName: editing ? "checkmark" : "pencil").frame(width: 44, height: 44)
                }.accessibilityIdentifier(identifierPrefix + "editScaleRange")
                    .accessibilityLabel(editing ? "Finish editing scale" : "Edit scale range")
                    .accessibilityValue(editing ? "Editing" : "Closed")
            }.font(.body.weight(.medium)).foregroundStyle(.tint).buttonStyle(.plain)
            slider
            if let error {
                Text(error).font(.caption2).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(identifierPrefix + "scaleRangeError")
            } else {
                Text(editing ? "\(model.scaleModeName) · \(model.scaleUnit)" : "\(model.scaleModeName)\n\(model.scaleUnit)")
                    .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if editing {
                if typing {
                    Button("Cancel entry", action: cancelEntry).font(.caption).frame(minHeight: 44)
                        .accessibilityIdentifier(identifierPrefix + "cancelScaleEntry")
                } else {
                    Button("Fit scene") {
                        cancelEntry()
                        if let frame = model.scaleFrame {
                            model.applyScale(ThermalAutoScale.target(minimum: frame.minimum, maximum: frame.maximum, minimumSpan: model.scaleMinimumSpan))
                            reframe()
                        }
                    }.font(.caption).frame(minHeight: 44).accessibilityIdentifier(identifierPrefix + "fitScaleRange")
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier(identifierPrefix + "colorScale")
        .accessibilityLabel("Color scale")
        .accessibilityValue("\(model.scaleTemperature(scale.lower)) to \(model.scaleTemperature(scale.upper)). Span " + String(format: "%.1f %@", span * (model.scaleFahrenheit ? 1.8 : 1), model.scaleUnit))
        .onAppear { if domain == nil { reframe() } }
        .onChange(of: editing) { _, open in if !open { cancelEntry() } }
        .onChange(of: model.scaleFahrenheit) { _, _ in cancelEntry() }
        .task {
            // Sampling tolerates small live-camera fluctuations without continuously
            // restarting a debounce timer. Monotonic time avoids wall-clock changes.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
                var updated = viewport
                updated.update(scale, interacting: dragStart != nil || activeField != nil,
                               now: ProcessInfo.processInfo.systemUptime)
                // A stationary rail must not keep menu animations (or UI tracking)
                // alive by publishing identical state every sampling interval.
                if updated.domain != viewport.domain {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { viewport = updated }
                } else if updated != viewport { viewport = updated }
            }
        }
        .onDisappear { cancelEntry() }
    }

    private var slider: some View {
        GeometryReader { geometry in
            let height = max(144, Double(geometry.size.height))
            let limits = domain ?? scale
            let travel = height - 44
            let railInset: CGFloat = editing ? 8 : 0
            let labelInset: CGFloat = editing ? 28 : 20
            let position: (Double) -> Double = { v in
                22 + min(1, max(0, (limits.upper - v) / (limits.upper - limits.lower))) * travel
            }
            // Keep all three hit targets separate even for a very narrow temperature range.
            let middle = min(height - 70, max(70, position(value(.midpoint, in: scale))))
            let high = min(middle - 48, position(scale.upper))
            let low = max(middle + 48, position(scale.lower))
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).fill(gradient(in: limits))
                    .frame(width: 12, height: travel)
                    .accessibilityIdentifier(identifierPrefix + "scaleColorRail")
                    .offset(x: railInset, y: 22)
                ForEach(ThermalScale.Handle.allCases, id: \.self) { field in
                    let y = field == .high ? high : field == .low ? low : middle
                    Path { path in
                        path.move(to: CGPoint(x: railInset + 6, y: position(value(field, in: scale))))
                        path.addLine(to: CGPoint(x: editing ? labelInset : labelInset - 2, y: y))
                    }.stroke(.white.opacity(0.55), lineWidth: 1).allowsHitTesting(false)
                    Group {
                        if editing {
                            handle(field, travel: travel)
                        } else {
                            Text(model.scaleTemperature(value(field, in: scale), unit: false))
                                .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                                .accessibilityIdentifier(identifierPrefix + "scale\(identifier(field))Label")
                                .accessibilityLabel("\(title(field)) temperature")
                                .accessibilityValue(model.scaleTemperature(value(field, in: scale)))
                        }
                    }.frame(width: max(1, geometry.size.width - labelInset), height: 44, alignment: editing ? .center : .leading)
                        .offset(x: labelInset, y: y - 22)
                }
            }.coordinateSpace(name: sliderCoordinates)
        }.frame(minHeight: 144).accessibilityElement(children: .contain).accessibilityIdentifier(identifierPrefix + "scaleTrack")
            .accessibilityValue(domain.map { String(format: "Axis %.3f to %.3f Celsius", $0.lower, $0.upper) } ?? "")
    }

    private func handle(_ field: ThermalScale.Handle, travel: Double) -> some View {
        HStack(spacing: 0) {
            // The grip owns dragging; the number owns tapping, so editing never moves the range.
            HStack(spacing: 2) {
                Text(title(field)).font(.caption2).lineLimit(1)
                Image(systemName: "arrow.up.and.down").font(.system(size: 9))
            }.foregroundStyle(.secondary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(sliderCoordinates)).onChanged { gesture in
                    guard activeField == nil else { return }
                    if dragStart == nil {
                        if domain == nil || scale.lower < domain!.lower || scale.upper > domain!.upper { reframe() }
                        viewport.update(scale, interacting: true, now: ProcessInfo.processInfo.systemUptime)
                        dragStart = scale; dragTravel = travel
                    }
                    guard let initial = dragStart, let domain else { return }
                    let translation = Double(gesture.translation.height)
                    let delta = -translation / max(1, dragTravel ?? travel) * (domain.upper - domain.lower)
                    if let updated = initial.setting(field, celsius: value(field, in: initial) + delta, clamped: true, within: domain) {
                        model.applyScale(updated, interactive: true)
                    }
                }.onEnded { gesture in
                    guard dragStart != nil else { return }
                    let finishedScale = scale
                    dragStart = nil; dragTravel = nil
                    model.applyScale(finishedScale)
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                        _ = viewport.expandAfterDrag(finishedScale, handle: field,
                                                 direction: -Double(gesture.translation.height),
                                                 now: ProcessInfo.processInfo.systemUptime)
                    }
                })
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier(identifierPrefix + "scale\(identifier(field))Drag")
                .accessibilityLabel("Drag \(title(field).lowercased()) temperature")
                .accessibilityValue(model.scaleTemperature(value(field, in: scale)))
                .accessibilityAdjustableAction { direction in
                    let step = model.scaleFahrenheit ? 0.5 / 1.8 : 0.5
                    let target = value(field, in: scale) + (direction == .increment ? step : -step)
                    if let updated = scale.setting(field, celsius: target, clamped: true) { model.applyScale(updated); reframe() }
                }
            if activeField == field {
                InlineScaleNumber(text: $text, identifier: identifierPrefix + "scale\(identifier(field))", label: "\(title(field)) temperature in \(model.scaleUnit)", commit: commitEntry)
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                Button {
                    guard commitEntry() else { return }
                    viewport.update(scale, interacting: true, now: ProcessInfo.processInfo.systemUptime)
                    entryScale = scale
                    text = displayed(value(field, in: scale)).formatted(.number.precision(.fractionLength(0...3)))
                    activeField = field; typing = true; error = nil
                } label: {
                    Text(model.scaleTemperature(value(field, in: scale), unit: false))
                        .font(.callout.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.plain).accessibilityIdentifier(identifierPrefix + "scale\(identifier(field))Value")
                    .accessibilityLabel("Edit \(title(field).lowercased()) temperature")
                    .accessibilityValue(model.scaleTemperature(value(field, in: scale)))
            }
        }.background(.white.opacity(activeField == field ? 0.15 : 0.08), in: RoundedRectangle(cornerRadius: 9))
    }

    @discardableResult private func commitEntry() -> Bool {
        guard let field = activeField else { return true }
        guard let number = try? Double(text, format: .number.locale(.current), lenient: false),
              let updated = scale.setting(field, celsius: celsius(number)) else {
            error = "Use a valid range (at least \(model.scaleFahrenheit ? "0.9°F" : "0.5°C"))."
            return false
        }
        model.applyScale(updated)
        cancelEntry(); reframe()
        return true
    }
    private func cancelEntry() { activeField = nil; entryScale = nil; typing = false; error = nil }
}

/// Select the existing number on entry, allowing replacement with one tap and typing.
private struct InlineScaleNumber: UIViewRepresentable {
    @Binding var text: String
    let identifier: String
    let label: String
    let commit: () -> Bool
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.keyboardType = .numbersAndPunctuation
        field.returnKeyType = .done
        field.textAlignment = .center
        field.font = .monospacedDigitSystemFont(ofSize: 16, weight: .regular)
        field.textColor = .white
        field.adjustsFontSizeToFitWidth = true
        field.minimumFontSize = 12
        field.accessibilityIdentifier = identifier; field.accessibilityLabel = label
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.text = text
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        DispatchQueue.main.async { field.becomeFirstResponder(); field.selectAll(nil) }
        return field
    }
    func updateUIView(_ uiView: UITextField, context: Context) { context.coordinator.parent = self }
    static func dismantleUIView(_ uiView: UITextField, coordinator: Coordinator) { uiView.resignFirstResponder() }
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: InlineScaleNumber
        init(_ parent: InlineScaleNumber) { self.parent = parent }
        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }
        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            if parent.commit() { textField.resignFirstResponder(); return true }
            return false
        }
    }
}
