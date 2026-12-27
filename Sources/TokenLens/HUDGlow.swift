import AppKit
import SwiftUI

/// A recipe is edited independently from the task state. In particular,
/// changing the working light must never re-enable a disabled idle light.
struct HUDGlowProfile: Codable, Equatable, Sendable {
    var mode: HUDChrome.Glow = .spectrum
    var intensity = 66
    var coverage = 100
    var first = 0x396DF8
    var second = 0x19DCC8
    var seconds = 12
    var reversed = false
    var breathes = true
    var breathSeconds = 4
    var depth = 38

    static let working = Self()
    static let idle = Self(mode: .mono, intensity: 64, coverage: 26, first: 0x103BDF,
                           breathSeconds: 5, depth: 48)
    var emitsLight: Bool { mode != .off && intensity > 0 }
    var moves: Bool { emitsLight && (mode == .spectrum || mode == .duo) }
    var pulses: Bool { emitsLight && mode != .still && breathes && depth > 0 }

    var normalized: Self {
        var value = self
        value.intensity = min(100, max(0, intensity))
        value.coverage = min(100, max(8, coverage))
        value.first = min(0xFFFFFF, max(0, first))
        value.second = min(0xFFFFFF, max(0, second))
        value.seconds = min(60, max(3, seconds))
        value.breathSeconds = min(15, max(2, breathSeconds))
        value.depth = min(90, max(5, depth))
        return value
    }

    /// 100% includes the entire soft shoulder. Smaller apertures are
    /// measured relative to the physical rail, independent of its padding.
    func apertureScale(rail: CGFloat, canvas: CGFloat) -> CGFloat {
        let f = CGFloat(coverage) / 100
        return f * min(1, rail / max(1, canvas)) + 2.55 * pow(f, 6)
    }

    static func color(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    // All recipes have the same stop count and colour space, so switching
    // from a single hue to the moving spectrum can interpolate in-place.
    var palette: [CGColor] {
        switch mode {
        case .spectrum, .still:
            return [0x09C9FF, 0x386DFF, 0xA86AFF, 0xFF4885, 0xFFA63D, 0x22E4BF].map { Self.color($0).cgColor }
        case .duo:
            let a = Self.color(first), b = Self.color(second)
            return [0.0, 0.25, 0.75, 1, 0.75, 0.25].map { t in
                NSColor(srgbRed: a.redComponent + (b.redComponent - a.redComponent) * t,
                        green: a.greenComponent + (b.greenComponent - a.greenComponent) * t,
                        blue: a.blueComponent + (b.blueComponent - a.blueComponent) * t, alpha: 1).cgColor
            }
        case .mono, .off: return Array(repeating: Self.color(first).cgColor, count: 6)
        }
    }
}

struct HUDGlowRules: Codable, Equatable, Sendable {
    enum Scope: String, CaseIterable, Codable, Sendable {
        case visible, all, selected
        var label: String {
            switch self {
            case .visible: tr("浮条中显示的智能体")
            case .all: tr("所有智能体")
            case .selected: tr("仅当前选中的智能体")
            }
        }
    }
    var scope = Scope.visible
    var includeWaiting = false
    var hold = 2
    var transitionMS = 900
    // Optional backing preserves recipes saved before the return animation.
    static let defaultRelightMS = 1800
    private var returnDurationMS: Int?
    var relightMS: Int {
        get { min(3600, max(0, returnDurationMS ?? Self.defaultRelightMS)) }
        set { returnDurationMS = newValue == Self.defaultRelightMS ? nil : min(3600, max(0, newValue)) }
    }
    var normalized: Self {
        var value = self
        value.hold = min(30, max(0, hold))
        value.transitionMS = min(2000, max(0, transitionMS))
        return value
    }

    /// Follow live tasks, never indexing, quota refresh, or a historical token burst.
    func lastExpiry(_ signals: [AgentSignal], visible: [HomeProvider], selected: HomeProvider,
                    now: Date) -> Date? {
        var latest: Date?
        for signal in signals where signal.observed <= now && signal.validThrough > now {
            switch signal.phase {
            case .idle: continue
            case .waiting: if !includeWaiting { continue }
            case .working, .reviewing, .tool: break
            }
            let source = HomeProvider.hudProvider(signal.client)
            if scope == .visible && !visible.contains(source) { continue }
            if scope == .selected && selected != source { continue }
            latest = max(latest ?? .distantPast, signal.validThrough)
        }
        return latest
    }
}

/// Only the falling edge gets a grace period. Activity from another task
/// cancels it. Unrelated refreshes cannot keep extending it.
struct HUDGlowActivity {
    private(set) var working = false
    private var ended: Date?

    mutating func reconcile(expires: Date?, hold: Int, now: Date) -> Date? {
        if let expires, expires > now {
            working = true
            ended = nil
            return expires
        }
        guard working else { return nil }
        let stop = min(ended ?? now, now)
        ended = stop
        let deadline = stop.addingTimeInterval(TimeInterval(hold))
        guard deadline > now else {
            self = Self()
            return nil
        }
        return deadline
    }
}

/// The real halo and the preferences sample use the same compositor tree.
/// No timer or SwiftUI display link is needed. The stencil never moves.
@MainActor final class HUDLightRibbon {
    let layer = CALayer()
    private let pulse = CALayer()
    private let aperture = CAGradientLayer()
    private let tape = CAGradientLayer()
    private var vertical = false
    private var facing: HUDPosition?
    private var rail: CGFloat = 0
    private var length: CGFloat = 0
    private var light: HUDGlowProfile?
    private var animated = false

    var animating: Bool {
        [layer, pulse, aperture, tape].contains { $0.animationKeys()?.isEmpty == false }
    }
    var flowing: Bool { tape.animation(forKey: "flow") != nil }
    var breathing: Bool { pulse.animation(forKey: "breathing") != nil }

    init() {
        let white = NSColor.white.cgColor, clear = NSColor.clear.cgColor
        aperture.colors = [clear, NSColor.white.withAlphaComponent(0.27).cgColor, white, white,
                           NSColor.white.withAlphaComponent(0.27).cgColor, clear]
        aperture.locations = [0, 0.14, 0.32, 0.68, 0.86, 1]
        pulse.mask = aperture
        pulse.addSublayer(tape)
        layer.addSublayer(pulse)
    }

    func place(in frame: CGRect, span: CGFloat, facing: HUDPosition? = nil) {
        stop()
        self.facing = facing
        vertical = frame.height > frame.width
        rail = span
        length = vertical ? frame.height : frame.width
        layer.frame = frame
        pulse.frame = layer.bounds
        aperture.transform = CATransform3DIdentity
        aperture.frame = layer.bounds
        tape.transform = CATransform3DIdentity
        tape.frame = vertical
            ? CGRect(x: 0, y: -length, width: frame.width, height: length * 3)
            : CGRect(x: -length, y: 0, width: length * 3, height: frame.height)
        tape.startPoint = vertical ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
        tape.endPoint = vertical ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 1, y: 0.5)
        aperture.startPoint = tape.startPoint
        aperture.endPoint = tape.endPoint
    }

    func stop() {
        for surface in [layer, pulse, aperture, tape] { surface.removeAllAnimations() }
        light = nil
        tape.colors = nil
        animated = false
    }

    /// Hold the idle dot under a new travelling front. Only its alpha is
    /// needed, not another colour tape or another repeating animation.
    func restingAperture() -> CAGradientLayer {
        let source = aperture.presentation() ?? aperture
        let copy = CAGradientLayer()
        copy.bounds = source.bounds
        copy.position = source.position
        copy.transform = source.transform
        copy.colors = source.colors
        copy.locations = source.locations
        copy.startPoint = source.startPoint
        copy.endPoint = source.endPoint
        return copy
    }

    /// Sample the in-flight values before retargeting. A task arriving while
    /// the blue glow is returning must reverse without a white flash or gap.
    func apply(_ next: HUDGlowProfile, animated animate: Bool, duration: TimeInterval,
               sweeping: Bool = false, breathDelay: TimeInterval = 0) {
        guard light != next || animated != animate, length > 0 else { return }
        let fade = light != nil && animate ? duration : 0
        let old = light, wasAnimated = animated
        light = next
        animated = animate
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let brightness = next.emitsLight ? Float(next.intensity) / 100 : 0
        if brightness != layer.opacity || !animate {
            let start = layer.presentation()?.opacity ?? layer.opacity
            layer.opacity = brightness
            blend(layer, "opacity", start, brightness, fade)
        }
        let maskScale = next.emitsLight ? next.apertureScale(rail: rail, canvas: length) : 0.01
        // With a short aperture the two parallel edges of a capsule would
        // read as two separate lights. Only illuminate the edge facing the
        // desktop, then bring in the far side as the light grows around it.
        let spread = min(1, max(0, (CGFloat(next.coverage) - 35) / 45))
        let cross: CGFloat = facing == nil ? 1 : 0.5 + 0.5 * spread
        var shape = CATransform3DMakeScale(vertical ? cross : maskScale, vertical ? maskScale : cross, 1)
        if let facing {
            let shift = (1 - cross) / 2
            switch facing {
            case .top, .notch: shape.m42 = -layer.bounds.height * shift
            case .bottom: shape.m42 = layer.bounds.height * shift
            case .left: shape.m41 = layer.bounds.width * shift
            case .right: shape.m41 = -layer.bounds.width * shift
            }
        }
        if !CATransform3DEqualToTransform(shape, aperture.transform) || !animate {
            let origin = aperture.presentation()?.transform ?? aperture.transform
            aperture.transform = shape
            blend(aperture, "transform", NSValue(caTransform3D: origin), NSValue(caTransform3D: shape), sweeping ? 0 : fade)
        }

        if next.mode != old?.mode || next.first != old?.first || next.second != old?.second || !animate {
            let previous = tape.presentation()?.colors ?? tape.colors
            // Don't change hue on the way to off.
            if next.emitsLight || tape.colors == nil {
                let stops = next.palette
                let values = stops + stops + stops + [stops[0]]
                tape.colors = values
                if let previous { blend(tape, "colors", previous, values, fade) }
            }
        }
        let movement = next.moves && animate
        if movement != flowing || old?.seconds != next.seconds || old?.reversed != next.reversed {
            let transform = tape.presentation()?.transform ?? tape.transform
            var offset = (vertical ? transform.m42 : transform.m41).truncatingRemainder(dividingBy: length)
            tape.removeAnimation(forKey: "flow")
            // The gradient is periodic. Choose the equivalent start within
            // the centre copy so the ends of the tape can never be seen.
            let step = next.reversed ? -length : length
            if offset * step > 0 { offset -= step }
            tape.transform = CATransform3DMakeTranslation(vertical ? 0 : offset, vertical ? offset : 0, 0)
            if movement {
                let flow = CABasicAnimation(keyPath: vertical ? "transform.translation.y" : "transform.translation.x")
                flow.fromValue = offset
                flow.toValue = offset + step
                flow.duration = Double(next.seconds)
                // Equal, nonzero end slopes keep successive laps continuous.
                // The middle of the ribbon moves a little faster than the ends.
                flow.timingFunction = CAMediaTimingFunction(controlPoints: 1.0 / 3, 0.24, 2.0 / 3, 0.76)
                flow.repeatCount = .infinity
                let rate = min(24, max(8, 172 / Float(next.seconds)))
                flow.preferredFrameRateRange = .init(minimum: 8, maximum: rate, preferred: rate)
                tape.add(flow, forKey: "flow")
            }
        }
        let breathe = next.pulses && animate
        if old == nil || breathe != breathing || old?.depth != next.depth ||
           old?.breathSeconds != next.breathSeconds || wasAnimated != animate {
            let start = pulse.presentation()?.opacity ?? pulse.opacity
            pulse.opacity = 1
            pulse.removeAnimation(forKey: "breathing")
            blend(pulse, "opacity", start, Float(1), fade)
            if breathe {
                let breath = CABasicAnimation(keyPath: "opacity")
                breath.fromValue = 1
                breath.toValue = 1 - Float(next.depth) / 100
                breath.beginTime = pulse.convertTime(CACurrentMediaTime(), from: nil) + max(fade, breathDelay)
                breath.duration = Double(next.breathSeconds) / 2
                breath.autoreverses = true
                breath.repeatCount = .infinity
                breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                breath.preferredFrameRateRange = .init(minimum: 5, maximum: 12, preferred: 8)
                pulse.add(breath, forKey: "breathing")
            }
        }
    }

    private func blend(_ surface: CALayer, _ key: String, _ from: Any, _ to: Any, _ duration: TimeInterval) {
        surface.removeAnimation(forKey: key)
        guard duration > 0 else { return }
        let change = CABasicAnimation(keyPath: key)
        change.fromValue = from
        change.toValue = to
        change.duration = duration
        change.timingFunction = CAMediaTimingFunction(controlPoints: 0.35, 0.04, 0.23, 1)
        surface.add(change, forKey: key)
    }
}

/// The leading edge brightens just ahead of a softer trail. The mask is a
/// single gradient translated by Core Animation, not a display-link renderer.
struct HUDIgnition {
    let vertical: Bool
    let length: CGFloat
    let thickness: CGFloat
    let span: CGFloat
    let feather: CGFloat

    init(canvas: CGSize, rail: CGFloat, profile: HUDGlowProfile) {
        vertical = canvas.height > canvas.width
        length = max(1, max(canvas.width, canvas.height))
        thickness = max(1, min(canvas.width, canvas.height))
        span = min(1, profile.apertureScale(rail: rail, canvas: length)) * length
        feather = min(54, span * 0.20, max(3, span * 0.135))
    }

    /// A soft start, two unequal surges, and a long settling tail. The
    /// derivative stays nonnegative, including at the shoulders.
    func tip(at phase: CGFloat) -> CGFloat {
        let t = min(1, max(0, phase))
        let eased = t * t * (3 - 2 * t)
        let flicker = 0.024 * sin(5 * .pi * t) * pow(sin(.pi * t), 2)
        // Keep most of the time inside the visible span. Dissolve the
        // trailing dip in place instead of scrolling it well offscreen.
        return (length - span) / 2 - 0.16 * feather + (span + 0.64 * feather) * (eased + flicker)
    }

    @MainActor func mask(duration: TimeInterval) -> CAGradientLayer {
        let front = CAGradientLayer()
        let tail = length + 2.6 * feather
        let width = tail + 1.2 * feather
        front.bounds = CGRect(x: 0, y: 0, width: vertical ? thickness : width, height: vertical ? width : thickness)
        front.anchorPoint = vertical ? CGPoint(x: 0.5, y: 1 - tail / width) : CGPoint(x: tail / width, y: 0.5)
        front.startPoint = vertical ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 0, y: 0.5)
        front.endPoint = vertical ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 1, y: 0.5)
        let stops: [CGFloat] = [-2.6, -1.8, -1.07, -0.54, -0.12, 0.16, 0.51, 0.93, 1.2]
        let levels: [CGFloat] = [1, 0.88, 0.49, 0.65, 1, 0.92, 0.45, 0.07, 0]
        front.locations = stops.map { NSNumber(value: Double((tail + $0 * feather) / width)) }
        let burning = levels.map { CGColor(gray: 1, alpha: $0) }
        let settled = levels.indices.map { CGColor(gray: 1, alpha: $0 <= 4 ? 1 : levels[$0]) }
        front.colors = settled
        let finish = CAKeyframeAnimation(keyPath: "colors")
        finish.values = [burning, burning, settled]
        finish.keyTimes = [0, 0.72, 1]
        finish.duration = duration
        finish.timingFunctions = [CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeInEaseOut)]
        front.add(finish, forKey: "settle")
        let points = (0...60).map { i in
            let x = tip(at: CGFloat(i) / 60)
            return vertical ? CGPoint(x: thickness / 2, y: length - x) : CGPoint(x: x, y: thickness / 2)
        }
        // The final gradient is solid across the entire illuminated span.
        // Removing it after the sweep cannot reveal a second bright edge.
        front.position = points[points.endIndex - 1]
        let travel = CAKeyframeAnimation(keyPath: "position")
        travel.values = points.map { NSValue(point: $0) }
        travel.duration = duration
        travel.calculationMode = .linear
        travel.timingFunction = CAMediaTimingFunction(name: .linear)
        front.add(travel, forKey: "kindle")
        return front
    }
}
