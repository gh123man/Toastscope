import SwiftUI
import ThermalProbeCore

struct TemperatureHistogram: View {
    let picture: ThermalPicture?
    let fahrenheit: Bool
    let frozen: Bool
    var compact = false

    private func temperature(_ value: Double) -> String {
        String(format: "%.1f", fahrenheit ? value * 1.8 + 32 : value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("HISTOGRAM").tracking(1.3)
                Spacer(minLength: 4)
                if picture != nil { Text(frozen ? "Frozen" : "Pixels") }
            }.font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            if let picture {
                let histogram = picture.histogram
                HStack {
                    Text("Peak \(Double(histogram.peakCount) / Double(histogram.sampleCount) * 100, specifier: "%.1f")%")
                    Spacer()
                }.font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                Canvas { context, size in
                    let step = size.width / Double(histogram.counts.count)
                    let colors = picture.palette.lookup
                    for (index, count) in histogram.counts.enumerated() where count > 0 {
                        let height = size.height * Double(count) / Double(histogram.peakCount)
                        let midpoint = histogram.lower + (Double(index) + 0.5) / Double(histogram.counts.count) * (histogram.upper - histogram.lower)
                        let bar = CGRect(x: Double(index) * step, y: size.height - height,
                                         width: max(0.5, step - 1), height: height)
                        context.fill(Path(bar), with: .color(Color(rgb: colors[picture.scale.index(for: midpoint)])))
                    }
                }
                .frame(height: compact ? 48 : 88)
                .background(.white.opacity(0.04))
                .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.2)).frame(height: 1) }
                HStack {
                    Text(temperature(histogram.lower))
                    Spacer(minLength: 4)
                    Text(fahrenheit ? "°F" : "°C")
                    Spacer(minLength: 4)
                    Text(temperature(histogram.upper))
                }.font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Text("No temperature data")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: compact ? 80 : 120)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("temperatureHistogram")
        .accessibilityLabel("Temperature histogram")
        .accessibilityValue(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        guard let histogram = picture?.histogram else { return "No temperature data" }
        let unit = fahrenheit ? "degrees Fahrenheit" : "degrees Celsius"
        let peak = String(format: "%.1f", Double(histogram.peakCount) / Double(histogram.sampleCount) * 100)
        return "\(frozen ? "Frozen. " : "")\(histogram.sampleCount) pixels, \(temperature(histogram.lower)) to \(temperature(histogram.upper)) \(unit). Most populated bin: \(peak) percent."
    }
}
