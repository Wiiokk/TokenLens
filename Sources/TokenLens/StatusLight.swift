import AppKit
import QuartzCore
import SwiftUI

/// A soft mint dot with a stationary, shallow crescent along its upper-left edge.
struct StatusDot: View {
    let active: Bool
    static let liveWindow: TimeInterval = 120
    static let labelColor = Color(light: 0x087547, dark: 0x51D999)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var motionDisabled
    @Environment(\.colorScheme) private var scheme

    static func isLive(_ last: Date?, at date: Date) -> Bool {
        guard let last else { return false }
        return (0..<liveWindow).contains(date.timeIntervalSince(last))
    }

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            Circle().fill(active ? Color(hex: dark ? 0x609982 : 0x6CA38D)
                                 : Color(hex: dark ? 0x64726B : 0x88958D))
                .frame(width: 6, height: 6)
            if active && !reduceMotion && !motionDisabled {
                BreathingHalo(dark: dark).frame(width: 8, height: 8)
            }
            Path { path in
                path.move(to: CGPoint(x: 1.12, y: 2.58))
                path.addQuadCurve(to: CGPoint(x: 2.68, y: 1.07), control: CGPoint(x: 1.35, y: 1.31))
            }
            .stroke(.white.opacity(active ? 0.30 : 0.13), style: StrokeStyle(lineWidth: 0.7, lineCap: .round))
            .frame(width: 6, height: 6)
        }
        .frame(width: 16, height: 16)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Core Animation composites the small halo without running a SwiftUI frame clock.
private struct BreathingHalo: NSViewRepresentable {
    let dark: Bool

    func makeNSView(context: Context) -> HaloView { HaloView() }
    func updateNSView(_ view: HaloView, context: Context) { view.configure(dark: dark) }
    static func dismantleNSView(_ view: HaloView, coordinator: ()) { view.stop() }
}

final class HaloView: NSView {
    private let glow = CALayer()
    private var theme: Bool?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        glow.cornerRadius = 3
        glow.shadowOffset = .zero
        glow.shadowRadius = 0.65
        glow.shadowOpacity = 0.2
        glow.opacity = 0
        layer?.addSublayer(glow)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(dark: Bool) {
        guard dark != theme else { return }
        theme = dark
        let tint = dark ? NSColor(srgbRed: 0.53, green: 0.86, blue: 0.71, alpha: 1)
                        : NSColor(srgbRed: 0.19, green: 0.52, blue: 0.39, alpha: 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.backgroundColor = tint.cgColor
        glow.shadowColor = tint.cgColor
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.contentsScale = window?.backingScaleFactor ?? 1
        glow.bounds = CGRect(x: 0, y: 0, width: 6, height: 6)
        glow.position = CGPoint(x: bounds.midX, y: bounds.midY)
        glow.shadowPath = CGPath(ellipseIn: glow.bounds, transform: nil)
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
        guard glow.animation(forKey: "breathe") == nil else { return }
        let light = CABasicAnimation(keyPath: "opacity")
        light.fromValue = 0.08
        light.toValue = 0.9
        light.duration = 1.65
        light.autoreverses = true
        light.repeatCount = .infinity
        light.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(light, forKey: "breathe")
    }

    func stop() { glow.removeAnimation(forKey: "breathe") }
}
