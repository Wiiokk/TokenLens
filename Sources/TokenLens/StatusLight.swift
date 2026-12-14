import AppKit
import Combine
import QuartzCore
import SwiftUI

/// The original status light uses one solid color for both the dot and its translucent outline.
enum StatusLightStyle {
    static let core: CGFloat = 7
    static let stroke: CGFloat = 3
    static let outer = core + stroke
    static let ringOpacity: CGFloat = 0.3
    static let halfCycle: CFTimeInterval = 3
    static let switchDuration: CFTimeInterval = 0.24
    static let amber = NSColor(srgbRed: 240 / 255, green: 136 / 255, blue: 38 / 255, alpha: 1)
    static let amberPeak = NSColor(srgbRed: 1, green: 166 / 255, blue: 66 / 255, alpha: 1)
    static let amberLabel = BoostStyle.tint
    static let green = NSColor(srgbRed: 12 / 255, green: 163 / 255, blue: 12 / 255, alpha: 1)
    static let peak = NSColor(srgbRed: 17 / 255, green: 196 / 255, blue: 17 / 255, alpha: 1)
}

struct LiveStatusLabel: View {
    let active: Bool
    var boosted = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled

    var body: some View {
        let animated = !reduced && !disabled && !ProcessInfo.processInfo.isLowPowerModeEnabled
        let tint = boosted ? StatusLightStyle.amberLabel.opacity(active ? 1 : 0.8)
                           : (active ? StatusDot.labelColor : Color.secondary)
        Text(active ? "LIVE" : "IDLE")
            .font(.mono(9, weight: .bold))
            .foregroundStyle(tint)
            .animation(animated ? .easeInOut(duration: StatusLightStyle.switchDuration) : nil, value: boosted)
    }
}

struct StatusDot: View {
    let active: Bool
    var boosted = false
    @ViewState private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    static let liveWindow: TimeInterval = 120
    static let labelColor = Color(light: 0x087547, dark: 0x51D999)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var motionDisabled

    static func isLive(_ last: Date?, at date: Date) -> Bool {
        guard let last else { return false }
        return (0..<liveWindow).contains(date.timeIntervalSince(last))
    }

    var body: some View {
        let animated = !reduceMotion && !motionDisabled && !lowPower
        let tint = boosted ? Color(nsColor: StatusLightStyle.amber).opacity(active ? 1 : 0.7)
                           : (active ? Color(nsColor: StatusLightStyle.green) : Palette.other)
        Group {
            if active && animated {
                BreathingHalo(boosted: boosted).frame(width: StatusLightStyle.outer, height: StatusLightStyle.outer)
            } else {
                Circle().fill(tint)
                    .frame(width: StatusLightStyle.core, height: StatusLightStyle.core)
                    .overlay(Circle().stroke(tint.opacity(StatusLightStyle.ringOpacity), lineWidth: StatusLightStyle.stroke))
                    .animation(animated ? .easeInOut(duration: StatusLightStyle.switchDuration) : nil, value: boosted)
            }
        }
        .frame(width: 16, height: 16)
        // A menu-bar popover has its own hosting view, independent of the dashboard environment.
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct BreathingHalo: NSViewRepresentable {
    let boosted: Bool
    func makeNSView(context: Context) -> HaloView {
        let view = HaloView()
        view.setBoosted(boosted)
        return view
    }
    func updateNSView(_ view: HaloView, context: Context) { view.setBoosted(boosted) }
    static func dismantleNSView(_ view: HaloView, coordinator: ()) { view.stop() }
}

final class HaloView: NSView {
    private let light = CAShapeLayer()
    private var boosted = false
    private var base: NSColor { boosted ? StatusLightStyle.amber : StatusLightStyle.green }
    private var peak: NSColor { boosted ? StatusLightStyle.amberPeak : StatusLightStyle.peak }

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
        startBreathing()
    }

    /// A rapid second click continues from the actual displayed colors. Once the one-shot
    /// change ends, the original single breathing animation takes over at the new base color.
    func setBoosted(_ enabled: Bool) {
        guard boosted != enabled else { return }
        let breathing = light.animation(forKey: "breathe") != nil
        let displayed = light.presentation() ?? light
        let previousFill = displayed.fillColor
        let previousStroke = displayed.strokeColor
        boosted = enabled
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stop()
        light.fillColor = base.cgColor
        light.strokeColor = base.withAlphaComponent(StatusLightStyle.ringOpacity).cgColor
        if breathing {
            let fill = CABasicAnimation(keyPath: "fillColor")
            fill.duration = StatusLightStyle.switchDuration
            fill.fromValue = previousFill
            fill.toValue = light.fillColor
            let stroke = CABasicAnimation(keyPath: "strokeColor")
            stroke.duration = StatusLightStyle.switchDuration
            stroke.fromValue = previousStroke
            stroke.toValue = light.strokeColor
            let transition = CAAnimationGroup()
            transition.animations = [fill, stroke]
            transition.duration = StatusLightStyle.switchDuration
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            light.add(transition, forKey: "boost")
            startBreathing(after: transition.duration)
        }
        CATransaction.commit()
    }

    private func startBreathing(after delay: CFTimeInterval = 0) {
        let pulse = CAAnimationGroup()
        if delay > 0 { pulse.beginTime = light.convertTime(CACurrentMediaTime(), from: nil) + delay }
        pulse.animations = [colorChange("fillColor", alpha: 1), colorChange("strokeColor", alpha: StatusLightStyle.ringOpacity)]
        pulse.duration = StatusLightStyle.halfCycle
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        light.add(pulse, forKey: "breathe")
    }

    private func colorChange(_ key: String, alpha: CGFloat) -> CABasicAnimation {
        let change = CABasicAnimation(keyPath: key)
        change.fromValue = base.withAlphaComponent(alpha).cgColor
        change.toValue = peak.withAlphaComponent(alpha).cgColor
        change.duration = StatusLightStyle.halfCycle
        return change
    }

    func stop() {
        light.removeAnimation(forKey: "breathe")
        light.removeAnimation(forKey: "boost")
    }
}
