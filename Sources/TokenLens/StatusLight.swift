import AppKit
import QuartzCore
import SwiftUI

/// The original status light uses one solid color for both the dot and its translucent outline.
enum StatusLightStyle {
    static let core: CGFloat = 7
    static let stroke: CGFloat = 3
    static let outer = core + stroke
    static let ringOpacity: CGFloat = 0.3
    static let halfCycle: CFTimeInterval = 3
    static let green = NSColor(srgbRed: 12 / 255, green: 163 / 255, blue: 12 / 255, alpha: 1)
    static let peak = NSColor(srgbRed: 17 / 255, green: 196 / 255, blue: 17 / 255, alpha: 1)
}

struct StatusDot: View {
    let active: Bool
    static let liveWindow: TimeInterval = 120
    static let labelColor = Color(light: 0x087547, dark: 0x51D999)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var motionDisabled

    static func isLive(_ last: Date?, at date: Date) -> Bool {
        guard let last else { return false }
        return (0..<liveWindow).contains(date.timeIntervalSince(last))
    }

    var body: some View {
        let tint = active ? Color(nsColor: StatusLightStyle.green) : Palette.other
        Group {
            if active && !reduceMotion && !motionDisabled {
                BreathingHalo().frame(width: StatusLightStyle.outer, height: StatusLightStyle.outer)
            } else {
                Circle().fill(tint)
                    .frame(width: StatusLightStyle.core, height: StatusLightStyle.core)
                    .overlay(Circle().stroke(tint.opacity(StatusLightStyle.ringOpacity), lineWidth: StatusLightStyle.stroke))
            }
        }
        .frame(width: 16, height: 16)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct BreathingHalo: NSViewRepresentable {
    func makeNSView(context: Context) -> HaloView { HaloView() }
    func updateNSView(_ view: HaloView, context: Context) {}
    static func dismantleNSView(_ view: HaloView, coordinator: ()) { view.stop() }
}

final class HaloView: NSView {
    private let light = CAShapeLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        light.fillColor = StatusLightStyle.green.cgColor
        light.strokeColor = StatusLightStyle.green.withAlphaComponent(StatusLightStyle.ringOpacity).cgColor
        light.lineWidth = StatusLightStyle.stroke
        layer?.addSublayer(light)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        light.contentsScale = window?.backingScaleFactor ?? 1
        light.frame = bounds
        let core = CGRect(x: light.bounds.midX - StatusLightStyle.core / 2,
                          y: light.bounds.midY - StatusLightStyle.core / 2,
                          width: StatusLightStyle.core, height: StatusLightStyle.core)
        light.path = CGPath(ellipseIn: core, transform: nil)
        CATransaction.commit()
        sync()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        NotificationCenter.default.removeObserver(self)
        stop()
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sync), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            center.addObserver(self, selector: #selector(sync), name: name, object: NSApp)
        }
        sync()
    }

    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsLayout = true }
    override func viewDidHide() { super.viewDidHide(); stop() }
    override func viewDidUnhide() { super.viewDidUnhide(); sync() }

    @objc private func sync() {
        setBreathing(visible: window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor,
                     foreground: NSApp.isActive)
    }

    func setBreathing(visible: Bool, foreground: Bool) {
        guard visible && foreground else { stop(); return }
        guard light.animation(forKey: "breathe") == nil else { return }
        let pulse = CAAnimationGroup()
        pulse.animations = [colorChange("fillColor", alpha: 1), colorChange("strokeColor", alpha: StatusLightStyle.ringOpacity)]
        pulse.duration = StatusLightStyle.halfCycle
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        light.add(pulse, forKey: "breathe")
    }

    private func colorChange(_ key: String, alpha: CGFloat) -> CABasicAnimation {
        let change = CABasicAnimation(keyPath: key)
        change.fromValue = StatusLightStyle.green.withAlphaComponent(alpha).cgColor
        change.toValue = StatusLightStyle.peak.withAlphaComponent(alpha).cgColor
        change.duration = StatusLightStyle.halfCycle
        return change
    }

    func stop() { light.removeAnimation(forKey: "breathe") }
}
