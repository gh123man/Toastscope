import SwiftUI
import ThermalProbeCore

/// An inline legend that expands into a range slider; values edit in their handles.
struct ScaleRangeEditor: View {
    @ObservedObject var model: CameraModel
    @Binding var editing: Bool
    @Binding var typing: Bool
    @State private var viewport = ThermalScaleViewport()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var domain: ThermalScale? { viewport.domain }
    @State private var dragStart: ThermalScale?
    @State private var dragTravel: Double?
    @State private var dragTranslation = 0.0
    @Namespace private var sliderCoordinates
    @State private var activeField: ThermalScale.Handle?
    @State private var entryScale: ThermalScale?
    @State private var text = ""
    @State private var error: String?

    private var scale: ThermalScale { entryScale ?? model.lockedScale ?? model.picture?.scale ?? ThermalScale(minimum: 20, maximum: 30) }
    private var span: Double { scale.upper - scale.lower }
    @MainActor static func compactWidth(for model: CameraModel) -> CGFloat {
        let scale = model.lockedScale ?? model.picture?.scale ?? ThermalScale(minimum: 20, maximum: 30)
        let font = UIFont.monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .regular)
        let labels = [scale.lower, (scale.lower + scale.upper) / 2, scale.upper]
        let width = labels.map { (model.temperature($0, unit: false) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let minimum = ("-999.9" as NSString).size(withAttributes: [.font: font]).width
        return max(44, 20 + ceil(max(minimum, width)))
    }
    private func gradient(in limits: ThermalScale) -> LinearGradient {
        let axisSpan = limits.upper - limits.lower
        // Preserve temperature/color positions even when the live range moves
        // outside the held axis during the reframe cooldown.
        return LinearGradient(colors: model.palette.stops.reversed().map(Color.init(rgb:)),
            startPoint: UnitPoint(x: 0.5, y: (limits.upper - scale.upper) / axisSpan),
            endPoint: UnitPoint(x: 0.5, y: (limits.upper - scale.lower) / axisSpan))
    }
    private func displayed(_ value: Double) -> Double { model.fahrenheit ? value * 1.8 + 32 : value }
    private func celsius(_ value: Double) -> Double { model.fahrenheit ? (value - 32) / 1.8 : value }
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
                    model.toggleScale()
                    reframe()
                } label: {
                    Image(systemName: model.lockedScale == nil ? "lock.open" : "lock.fill")
                        .frame(width: 44, height: 44)
                }.accessibilityIdentifier("toggleScaleLock")
                    .accessibilityLabel(model.lockedScale == nil ? "Lock scale" : "Use automatic scale")
                    .accessibilityValue(model.lockedScale == nil ? "Automatic" : "Locked")
                Button {
                    guard commitEntry() else { return }
                    editing.toggle()
                } label: {
                    Image(systemName: editing ? "checkmark" : "pencil").frame(width: 44, height: 44)
                }.accessibilityIdentifier("editScaleRange")
                    .accessibilityLabel(editing ? "Finish editing scale" : "Edit scale range")
                    .accessibilityValue(editing ? "Editing" : "Closed")
            }.font(.body.weight(.medium)).foregroundStyle(.tint).buttonStyle(.plain)
            slider
            if let error {
                Text(error).font(.caption2).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("scaleRangeError")
            } else {
                Text(editing ? "\(model.lockedScale == nil ? "Auto" : "Locked") · \(model.unit)" : "\(model.lockedScale == nil ? "Auto" : "Locked")\n\(model.unit)")
                    .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if editing {
                if typing {
                    Button("Cancel entry", action: cancelEntry).font(.caption).frame(minHeight: 44)
                        .accessibilityIdentifier("cancelScaleEntry")
                } else {
                    Button("Fit scene") {
                        cancelEntry()
                        if let frame = model.picture?.frame {
                            model.setScale(ThermalAutoScale.target(minimum: frame.minimum, maximum: frame.maximum, minimumSpan: model.minimumColorSpan))
                            reframe()
                        }
                    }.font(.caption).frame(minHeight: 44).accessibilityIdentifier("fitScaleRange")
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("colorScale")
        .accessibilityLabel("Color scale")
        .accessibilityValue("\(model.temperature(scale.lower)) to \(model.temperature(scale.upper)). Span " + String(format: "%.1f %@", span * (model.fahrenheit ? 1.8 : 1), model.unit))
        .onAppear { if domain == nil { reframe() } }
        .onChange(of: editing) { _, open in if !open { cancelEntry() } }
        .onChange(of: model.fahrenheit) { _, _ in cancelEntry() }
        .task {
            // Sampling tolerates small live-camera fluctuations without continuously
            // restarting a debounce timer. Monotonic time avoids wall-clock changes.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                    viewport.update(scale, interacting: dragStart != nil || activeField != nil,
                                    now: ProcessInfo.processInfo.systemUptime)
                }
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
                    .accessibilityIdentifier("scaleColorRail")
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
                            Text(model.temperature(value(field, in: scale), unit: false))
                                .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                                .accessibilityIdentifier("scale\(identifier(field))Label")
                                .accessibilityLabel("\(title(field)) temperature")
                                .accessibilityValue(model.temperature(value(field, in: scale)))
                        }
                    }.frame(width: max(1, geometry.size.width - labelInset), height: 44, alignment: editing ? .center : .leading)
                        .offset(x: labelInset, y: y - 22)
                }
            }.coordinateSpace(name: sliderCoordinates)
        }.frame(minHeight: 144).accessibilityElement(children: .contain).accessibilityIdentifier("scaleTrack")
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
                        dragStart = scale; dragTravel = travel; dragTranslation = 0
                    }
                    guard let initial = dragStart, let domain else { return }
                    let translation = Double(gesture.translation.height)
                    let delta = -(translation - dragTranslation) / max(1, dragTravel ?? travel) * (domain.upper - domain.lower)
                    if let updated = initial.setting(field, celsius: value(field, in: initial) + delta, clamped: true, within: domain) {
                        model.setScale(updated, interactive: true)
                        if viewport.expandForDrag(updated, handle: field, direction: delta,
                                                  now: ProcessInfo.processInfo.systemUptime) {
                            // Rebase at the current finger position. Applying the old
                            // translation to a larger domain would jump temperatures.
                            dragStart = updated; dragTranslation = translation; dragTravel = travel
                        }
                    }
                }.onEnded { _ in
                    dragStart = nil; dragTravel = nil; dragTranslation = 0
                    model.setScale(scale)
                })
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("scale\(identifier(field))Drag")
                .accessibilityLabel("Drag \(title(field).lowercased()) temperature")
                .accessibilityValue(model.temperature(value(field, in: scale)))
                .accessibilityAdjustableAction { direction in
                    let step = model.fahrenheit ? 0.5 / 1.8 : 0.5
                    let target = value(field, in: scale) + (direction == .increment ? step : -step)
                    if let updated = scale.setting(field, celsius: target, clamped: true) { model.setScale(updated); reframe() }
                }
            if activeField == field {
                InlineScaleNumber(text: $text, identifier: "scale\(identifier(field))", label: "\(title(field)) temperature in \(model.unit)", commit: commitEntry)
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                Button {
                    guard commitEntry() else { return }
                    viewport.update(scale, interacting: true, now: ProcessInfo.processInfo.systemUptime)
                    entryScale = scale
                    text = displayed(value(field, in: scale)).formatted(.number.precision(.fractionLength(0...3)))
                    activeField = field; typing = true; error = nil
                } label: {
                    Text(model.temperature(value(field, in: scale), unit: false))
                        .font(.callout.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.plain).accessibilityIdentifier("scale\(identifier(field))Value")
                    .accessibilityLabel("Edit \(title(field).lowercased()) temperature")
                    .accessibilityValue(model.temperature(value(field, in: scale)))
            }
        }.background(.white.opacity(activeField == field ? 0.15 : 0.08), in: RoundedRectangle(cornerRadius: 9))
    }

    @discardableResult private func commitEntry() -> Bool {
        guard let field = activeField else { return true }
        guard let number = try? Double(text, format: .number.locale(.current), lenient: false),
              let updated = scale.setting(field, celsius: celsius(number)) else {
            error = "Use a valid range (at least \(model.fahrenheit ? "0.9°F" : "0.5°C"))."
            return false
        }
        model.setScale(updated)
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
