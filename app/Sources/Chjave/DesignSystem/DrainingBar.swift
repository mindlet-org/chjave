import AppKit
import SwiftUI

/// A bar that empties without a jolt, from `start` to `end`. Core Animation
/// moves it: the app asks once and does nothing more, where a bar drawn ten
/// times a second would lay the window out ten times a second.
struct DrainingBar: View {
    let start: Date
    let end: Date
    var color: Color = .ink
    var track: Color = .hairline

    var body: some View {
        Bar(start: start, end: end, color: NSColor(color)).background(track).accessibilityHidden(true)
    }

    private struct Bar: NSViewRepresentable {
        let start: Date
        let end: Date
        let color: NSColor

        func makeNSView(context: Context) -> BarView { BarView() }

        func updateNSView(_ view: BarView, context: Context) { view.show(self) }
    }

    private final class BarView: NSView {
        private let bar = CALayer()
        private var shown: (start: Date, end: Date)?
        private var color = NSColor.clear

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            bar.anchorPoint = .zero
            // Empty is where it ends, whatever becomes of the animation.
            bar.transform = CATransform3DMakeScale(0, 1, 1)
            layer?.addSublayer(bar)
        }

        required init?(coder: NSCoder) { nil }

        func show(_ content: Bar) {
            if color != content.color {
                color = content.color
                needsDisplay = true
            }
            guard shown?.start != content.start || shown?.end != content.end else { return }
            shown = (content.start, content.end)
            drain()
        }

        override var wantsUpdateLayer: Bool { true }

        /// Called with the colours of the theme in use.
        override func updateLayer() { still { bar.backgroundColor = color.cgColor } }

        override func layout() {
            super.layout()
            still { bar.bounds = bounds }
        }

        private func drain() {
            bar.removeAllAnimations()
            guard let shown else { return }
            let left = shown.end.timeIntervalSinceNow
            guard left > 0 else { return }
            let animation = CABasicAnimation(keyPath: "transform.scale.x")
            animation.fromValue = min(left / shown.end.timeIntervalSince(shown.start), 1)
            animation.toValue = 0
            animation.duration = left
            // A slow move: no need for each frame of the screen.
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
            bar.add(animation, forKey: "drain")
        }

        /// Changes the bar at once: Core Animation would make it slide.
        private func still(_ change: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            change()
            CATransaction.commit()
        }
    }
}
