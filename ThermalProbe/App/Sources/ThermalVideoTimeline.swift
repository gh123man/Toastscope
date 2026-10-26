import SwiftUI
import UIKit

/// iPad's AVKit player doesn't expose the macOS trimming filmstrip for custom
/// thermal data. This timeline uses a persistent native slider for touch tracking.
struct ThermalVideoTimeline: View {
    let time: Double
    let duration: Double
    let thumbnails: [RenderedVideoFrame]
    let onBegin: () -> Void
    let onSeek: (Double) -> Void
    let onEnd: () -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack {
                HStack(spacing: 1) {
                    ForEach(0..<12) { slot in
                        let frame = thumbnails.indices.contains(slot) ? thumbnails[slot] : thumbnails.first
                        ZStack {
                            Color(white: 0.16)
                            if let frame {
                                let state = frame.presentation
                                Image(uiImage: frame.picture.image).resizable().scaledToFill()
                                    .frame(width: state.orientation.swapsAxes ? 44 : (geo.size.width - 16) / 12,
                                           height: state.orientation.swapsAxes ? (geo.size.width - 16) / 12 : 44)
                                    .rotationEffect(.degrees(Double(state.orientation.rawValue) * 90))
                                    .scaleEffect(x: state.mirrored ? -1 : 1, y: 1)
                            }
                        }.frame(maxWidth: .infinity).frame(height: 44).clipped()
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.25)))
                    .padding(.horizontal, 8).accessibilityHidden(true)
                NativeVideoScrubber(time: time, duration: duration, onBegin: onBegin, onSeek: onSeek, onEnd: onEnd)
            }
        }
    }
}

private struct NativeVideoScrubber: UIViewRepresentable {
    let time: Double
    let duration: Double
    let onBegin: () -> Void
    let onSeek: (Double) -> Void
    let onEnd: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> FilmstripSlider {
        let slider = FilmstripSlider()
        slider.minimumTrackTintColor = .clear; slider.maximumTrackTintColor = .clear
        let thumb = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 56)).image { context in
            UIColor.black.withAlphaComponent(0.55).setFill()
            UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 12, height: 56), cornerRadius: 4).fill()
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 3, y: 1, width: 6, height: 54), cornerRadius: 3).fill()
        }
        slider.setThumbImage(thumb, for: .normal); slider.setThumbImage(thumb, for: .highlighted)
        slider.isContinuous = true
        slider.accessibilityIdentifier = "videoTimeline"
        slider.accessibilityLabel = "Recording timeline"
        slider.accessibilityHint = "Drag to preview frames, or swipe up or down to seek."
        slider.addTarget(context.coordinator, action: #selector(Coordinator.begin), for: .editingDidBegin)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.end), for: .editingDidEnd)
        return slider
    }
    func updateUIView(_ slider: FilmstripSlider, context: Context) {
        context.coordinator.parent = self
        let maximum = Float(max(0.04, duration))
        if slider.maximumValue != maximum { slider.maximumValue = maximum }
        // Never feed an asynchronously rendered position back into an active touch.
        if !slider.isTracking { slider.value = Float(time) }
        slider.accessibilityValue = videoPreciseTime(Double(slider.value))
    }
    final class Coordinator {
        var parent: NativeVideoScrubber
        init(_ parent: NativeVideoScrubber) { self.parent = parent }
        @objc func begin() { parent.onBegin() }
        @objc func changed(_ slider: UISlider) { parent.onSeek(Double(slider.value)) }
        @objc func end() { parent.onEnd() }
    }
}

private final class FilmstripSlider: UISlider {
    private var dragging = false
    override func trackRect(forBounds bounds: CGRect) -> CGRect {
        CGRect(x: 8, y: bounds.midY - 22, width: max(1, bounds.width - 16), height: 44)
    }
    private func seek(_ touch: UITouch) {
        let track = trackRect(forBounds: bounds)
        let fraction = max(0, min(1, (touch.location(in: self).x - track.minX) / track.width))
        value = minimumValue + Float(fraction) * (maximumValue - minimumValue)
        accessibilityValue = videoPreciseTime(Double(value))
        sendActions(for: .valueChanged)
    }
    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        dragging = true; sendActions(for: .editingDidBegin); seek(touch); return true
    }
    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        seek(touch); return true
    }
    private func finish(_ touch: UITouch?) {
        guard dragging else { return }; dragging = false
        if let touch { seek(touch) }
        sendActions(for: .editingDidEnd)
    }
    override func endTracking(_ touch: UITouch?, with event: UIEvent?) { finish(touch) }
    override func cancelTracking(with event: UIEvent?) { finish(nil) }
    // UISlider can consume touch endings without calling UIControl.endTracking
    // when tracking starts on the filmstrip instead of its original thumb.
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event); finish(touches.first)
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event); finish(nil)
    }
}
