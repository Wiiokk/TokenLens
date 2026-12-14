import AppKit
import QuartzCore
import SwiftUI

/// The origin is the actual switch, even with the sidebar hidden or a resized window.
/// The only animated layer is a soft, translucent wave. It never snapshots the dashboard.
struct BoostWave: NSViewRepresentable {
    let on: Bool
    let animated: Bool

    static func radius(from point: CGPoint, in size: CGSize) -> CGFloat {
        hypot(max(point.x, size.width - point.x), max(point.y, size.height - point.y))
    }

    func makeNSView(context: Context) -> Source { Source(initial: on) }
    func updateNSView(_ view: Source, context: Context) { view.update(on, animated: animated) }
    static func dismantleNSView(_ view: Source, coordinator: ()) { view.clear() }

    final class Source: NSView {
        private let cadence: MotionCadence<Bool>
        private var enabled: Bool
        private weak var wave: CAGradientLayer?

        init(initial: Bool) {
            enabled = initial
            cadence = MotionCadence(initial: initial)
            super.init(frame: .zero)
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            clear()
            super.viewWillMove(toWindow: newWindow)
        }

        func clear() {
            wave?.removeFromSuperlayer()
            wave = nil
        }

        func update(_ on: Bool, animated: Bool) {
            let changed = enabled != on
            enabled = on
            guard animated else { clear(); return }
            guard changed else { return }
            guard cadence.observe(on, at: CACurrentMediaTime()).animated, !ProcessInfo.processInfo.isLowPowerModeEnabled else { clear(); return }
            guard let root = window?.contentView, let host = root.layer,
                  window?.occlusionState.contains(.visible) == true, !isHiddenOrHasHiddenAncestor else { return }
            let point = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: root)
            guard root.bounds.contains(point) else { return }
            let radius = BoostWave.radius(from: point, in: root.bounds.size)
            let previous = wave?.presentation()
            let start = previous?.transform.m11 ?? (on ? 0.025 : radius / 235)
            let alpha = previous?.opacity ?? 0
            clear()

            let light = CAGradientLayer()
            light.type = .radial
            light.bounds = CGRect(x: 0, y: 0, width: 512, height: 512)
            light.position = point
            light.startPoint = CGPoint(x: 0.5, y: 0.5)
            light.endPoint = CGPoint(x: 1, y: 1)
            light.locations = [0, 0.48, 0.76, 0.88, 0.92, 1]
            light.colors = [0.025, 0.04, 0.085, 0.16, 0.095, 0].map {
                NSColor(srgbRed: 1, green: 0.48, blue: 0.14, alpha: $0).cgColor
            }
            light.opacity = 0
            let duration = on ? 0.62 : 0.46
            let bloom = CABasicAnimation(keyPath: "transform.scale")
            bloom.fromValue = start
            bloom.toValue = on ? radius / 215 : 0.025
            bloom.timingFunction = on ? CAMediaTimingFunction(controlPoints: 0.25, 0.10, 0.32, 1)
                                      : CAMediaTimingFunction(controlPoints: 0.45, 0.12, 0.45, 1)
            bloom.duration = duration
            let intensity = CAKeyframeAnimation(keyPath: "opacity")
            intensity.values = [alpha, 1, 0.88, 0]
            intensity.keyTimes = [0, 0.16, 0.55, 1]
            intensity.duration = duration
            let animation = CAAnimationGroup()
            animation.animations = [bloom, intensity]
            animation.duration = duration

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            CATransaction.setCompletionBlock { [weak light] in light?.removeFromSuperlayer() }
            host.addSublayer(light)
            light.add(animation, forKey: "boostWave")
            CATransaction.commit()
            wave = light
        }
    }
}
