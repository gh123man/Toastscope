import SwiftUI
import ThermalProbeCore

struct TemperatureSceneRange: View {
    let picture: ThermalPicture?
    let fahrenheit: Bool
    let frozen: Bool

    private var unit: String { fahrenheit ? "°F" : "°C" }
    private func temperature(_ value: Double) -> String {
        String(format: "%.1f", fahrenheit ? value * 1.8 + 32 : value)
    }
    private func difference(_ value: Double) -> String {
        // Temperature intervals change scale, but never receive the Fahrenheit offset.
        String(format: "%.1f", fahrenheit ? value * 1.8 : value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("SCENE RANGE").tracking(1.3)
                Spacer(minLength: 4)
                if frozen, picture != nil { Text("Frozen") }
            }.font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            if let summary = picture?.histogram {
                Text("ΔT \(difference(summary.temperatureDifference)) \(unit)")
                    .font(.system(size: 24, weight: .light, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                GeometryReader { geometry in
                    let width = max(0, geometry.size.width - 10)
                    ZStack(alignment: .leading) {
                        Capsule().fill(LinearGradient(colors: [.cyan, .orange], startPoint: .leading, endPoint: .trailing))
                            .frame(height: 6)
                        // A uniform frame has no spread; show its single value at the center.
                        Circle().fill(.white).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(.black.opacity(0.6), lineWidth: 1))
                            .offset(x: width * summary.averagePosition)
                    }.frame(height: geometry.size.height)
                }.frame(height: 16)
                HStack(alignment: .top) {
                    endpoint("COLDEST", value: summary.minimum, color: .cyan)
                    Spacer(minLength: 8)
                    endpoint("HOTTEST", value: summary.maximum, color: .orange)
                }
                HStack(spacing: 5) {
                    Circle().fill(.white).frame(width: 5, height: 5)
                    Text("Average \(temperature(summary.average)) \(unit)")
                }.font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Text("No temperature data").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 104)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("temperatureSceneRange")
        .accessibilityLabel("Scene temperature range")
        .accessibilityValue(accessibilitySummary)
    }

    private func endpoint(_ label: String, value: Double, color: Color) -> some View {
        VStack(alignment: label == "COLDEST" ? .leading : .trailing, spacing: 3) {
            Text(label).font(.system(size: 9, weight: .semibold)).foregroundStyle(color)
            Text(temperature(value)).font(.system(size: 17, weight: .light, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private var accessibilitySummary: String {
        guard let summary = picture?.histogram else { return "No temperature data" }
        return "\(frozen ? "Frozen. " : "")Coldest \(temperature(summary.minimum)) \(unit), hottest \(temperature(summary.maximum)) \(unit). Difference \(difference(summary.temperatureDifference)) \(unit). Average \(temperature(summary.average)) \(unit)."
    }
}
