import AppKit
import QuartzCore
import SwiftUI

/// The origin is the actual switch, even with the sidebar hidden or a resized window.
/// A single finite CA transaction drives the amber pulse and a group of
/// small orbiting stars. No SwiftUI frame ticks, bitmaps, or idle refreshes.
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
        private weak var sparks: CALayer?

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
            sparks?.removeFromSuperlayer()
            sparks = nil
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
            let stars = CALayer()
            stars.position = point
            if on {
                host.addSublayer(stars)
                flare(in: stars, duration: duration)
                sparks = stars
            }
            CATransaction.setCompletionBlock { [weak light, weak stars] in
                light?.removeFromSuperlayer()
                stars?.removeFromSuperlayer()
            }
            host.addSublayer(light)
            light.add(animation, forKey: "boostWave")
            CATransaction.commit()
            wave = light
        }

        /// Stagger the four-point glints around the switch. Shape and
        /// trajectory are fixed at ignition. Rapid reversal clears the group.
        private func flare(in root: CALayer, duration: Double) {
            let gold = NSColor(srgbRed: 1, green: 0.78, blue: 0.39, alpha: 1).cgColor
            let amber = NSColor(BoostStyle.amber).cgColor
            for i in 0..<8 {
                let spark = CAShapeLayer()
                let angle = 0.21 + CGFloat(i) * .pi / 4
                let r: CGFloat = i.isMultiple(of: 3) ? 5.8 : 3.6
                let p = CGMutablePath()
                p.move(to: CGPoint(x: 0, y: -r))
                for k in 0..<4 {
                    let a = CGFloat(k) * .pi / 2
                    p.addQuadCurve(to: CGPoint(x: r * cos(a), y: r * sin(a)), control: .zero)
                }
                p.closeSubpath()
                spark.path = p
                spark.fillColor = [gold, amber, NSColor.white.cgColor][i % 3]
                spark.opacity = 0
                spark.contentsScale = window?.backingScaleFactor ?? 2
                root.addSublayer(spark)
                let path = CGMutablePath()
                let reach: CGFloat = i.isMultiple(of: 2) ? 77 : 55
                path.move(to: CGPoint(x: 20 * cos(angle), y: 7 * sin(angle)))
                path.addQuadCurve(to: CGPoint(x: reach * cos(angle + 0.55), y: reach * 0.65 * sin(angle + 0.55)),
                                  control: CGPoint(x: reach * cos(angle), y: reach * 0.65 * sin(angle)))
                let travel = CAKeyframeAnimation(keyPath: "position")
                travel.path = path
                travel.timingFunction = CAMediaTimingFunction(name: .easeOut)
                let twinkle = CAKeyframeAnimation(keyPath: "opacity")
                twinkle.values = [0, 1, 0.82, 0]
                twinkle.keyTimes = [0, 0.22, 0.51, 1]
                let scale = CAKeyframeAnimation(keyPath: "transform.scale")
                scale.values = [0.12, 1.15, 0.84, 0.08]
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = -0.45
                spin.toValue = 1.1
                let group = CAAnimationGroup()
                group.animations = [travel, twinkle, scale, spin]
                group.duration = duration * 0.79
                group.beginTime = CACurrentMediaTime() + Double(i % 4) * 0.035
                spark.add(group, forKey: "twinkle")
            }
        }
    }
}
