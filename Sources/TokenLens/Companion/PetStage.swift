import AppKit
import QuartzCore
import SwiftUI

/// Rigid segments use the original pixels. Feet stay planted while the chest breathes
/// and the head follows with a small delay. The joints are under the hem and collar.
struct PetJoints {
    let torso: Double
    let neck: Double
    let rise: Double
    let ear: Double
    init(key: String, clock: Double, phase: Double, still: Bool, canTurn: Bool) {
        if still {
            (torso, neck, rise, ear) = (0, 0, 0, 0)
            return
        }
        let breath = clock * (2 * .pi / 3.35)
        let beat = phase * 2 * .pi
        let inhale = (1 - cos(breath)) / 2
        let sway = sin(clock * 1.55)
        let tilt: Double
        switch key {
        case "bonus8-0", "bonus8-1", "bonus13-0", "bonus13-1", "bonus14-1", "bonus16-0": tilt = 0.061 * sin(beat)
        case "bonus3-0", "bonus3-1", "bonus3-2", "bonus16-1", "review", "running":
            tilt = 0.012 * sin(beat) + 0.009 * sin(2 * beat)
        case "bonus4-2", "bonus4-0": tilt = 0.011 * sway
        case "running-left", "running-right": tilt = 0.024 * sin(2 * beat)
        case "bonus2-0", "bonus2-1", "bonus2-2", "bonus10-0", "bonus10-1", "bonus10-2":
            tilt = 0.026 * sin(beat - 0.25)
        case "waiting", "waving", "bonus1-1", "bonus12-1", "bonus9-2": tilt = 0.036 * sin(beat)
        case "pounce": tilt = 0.026 * sin(beat)
        case "idle", "look": tilt = 0.006 * sway
        default: tilt = 0.015 * sin(beat)
        }
        torso = 0.008 * sway + tilt
        neck = canTurn ? 0.028 * sin(clock * 1.55 - 0.6) + 0.018 * sin(breath - 0.4) : 0
        rise = 0.006 * inhale
        let twitch = clock.truncatingRemainder(dividingBy: 14.7)
        ear = canTurn && twitch < 0.62 ? sin(twitch * 20) * 0.12 * pow(sin(twitch / 0.62 * .pi), 2) : 0
    }
}

private final class PetPose {
    let layer = CALayer()
    let feet = CALayer()
    let chest = CALayer()
    let head = CALayer()
    let coat = CALayer(), hair = CALayer()
    let ears = [CALayer(), CALayer()]
    var file = ""
    var key = ""
    var canTurn = false
    var size = CGSize.zero
    var pivot = 0.47
    var sprite: PetSprite?
    var phase = 0.0
    init() {
        layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        layer.addSublayer(feet)
        layer.addSublayer(chest)
        chest.addSublayer(coat)
        chest.addSublayer(head)
        head.addSublayer(hair)
        for ear in ears { head.addSublayer(ear) }
        for child in [feet, coat, hair] + ears {
            child.minificationFilter = .trilinear
            child.magnificationFilter = .linear
            child.contentsGravity = .resize
        }
    }
    // A joint is defined in unflipped sprite space. All child layers use the same local pixel grid.
    func pivot(_ child: CALayer, _ anchor: CGPoint) {
        child.bounds = CGRect(origin: .zero, size: size)
        child.anchorPoint = anchor
        child.position = CGPoint(x: anchor.x * size.width, y: anchor.y * size.height)
    }
    func outline(_ child: CALayer, _ points: [(Double, Double)]) {
        let path = CGMutablePath()
        for (i, p) in points.enumerated() {
            let q = CGPoint(x: p.0 * size.width, y: p.1 * size.height)
            if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
        }
        path.closeSubpath()
        let mask = CAShapeLayer()
        mask.frame = CGRect(origin: .zero, size: size)
        mask.path = path
        child.mask = mask
    }
    func load(_ f: PetSprite, key: String, target: CGRect) {
        if f.file == file && target.size == size && key == self.key { return }
        self.key = key
        file = f.file
        sprite = f
        size = target.size
        layer.bounds = CGRect(origin: .zero, size: size)
        guard let image = PetAtlas.shared.image(f.file).cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return }
        let planted = ![
            "jumping", "running-left", "running-right", "bonus4-2", "bonus8-0", "bonus7-1", "bonus13-1", "pounce",
        ].contains(key)
        canTurn = key == "idle" || key == "portrait"
        let seam = planted ? 0.152 : 0
        pivot(feet, CGPoint(x: 0.5, y: 0))
        pivot(chest, CGPoint(x: 0.5, y: planted ? seam : 0.42))
        feet.isHidden = !planted
        feet.contents = planted ? image : nil
        if planted { outline(feet, [(-0.1, -0.05), (1.1, -0.05), (1.1, seam + 0.014), (-0.1, seam + 0.014)]) }
        head.isHidden = !canTurn
        coat.contents = image
        coat.frame = chest.bounds
        hair.frame = chest.bounds
        hair.contents = canTurn ? image : nil
        if !canTurn {
            for ear in ears { ear.isHidden = true }
            if planted {
                outline(coat, [(-0.1, seam), (1.1, seam), (1.1, 1.1), (-0.1, 1.1)])
            } else {
                coat.mask = nil
            }
            return
        }
        // Hide the two ear roots under the hair and keep a small overlap at the collar.
        let jaw = key == "portrait" ? 0.461 : (f.file == "idle-2.png" ? 0.49 : 0.483)
        pivot(head, CGPoint(x: 0.5, y: jaw))
        outline(
            coat,
            [
                (-0.1, seam), (1.1, seam), (1.1, 0.437), (0.68, 0.437), (0.58, jaw + 0.015), (0.42, jaw + 0.015),
                (0.32, 0.437), (-0.1, 0.437),
            ])
        let flex = f.file == "idle-0.png" || f.file == "idle-5.png" || key == "portrait"
        let top: [(Double, Double)] =
            flex
            ? [
                (1.1, 0.715), (0.86, 0.745), (0.66, 0.805), (0.62, 1.03), (0.38, 1.03), (0.34, 0.805),
                (0.14, 0.745), (-0.1, 0.715),
            ] : [(1.1, 1.05), (-0.1, 1.05)]
        outline(hair, [(-0.1, 0.405), (0.28, 0.405), (0.42, jaw), (0.58, jaw), (0.72, 0.405), (1.1, 0.405)] + top)
        for (i, ear) in ears.enumerated() {
            ear.isHidden = !flex
            ear.contents = flex ? image : nil
            guard flex else { continue }
            pivot(ear, CGPoint(x: i == 0 ? 0.21 : 0.79, y: 0.79))
            let edge: [(Double, Double)] = [
                (-0.05, 0.705), (0.14, 0.734), (0.355, 0.794), (0.396, 1.03), (-0.05, 1.03),
            ]
            outline(ear, i == 0 ? edge : edge.map { (1 - $0.0, $0.1) })
        }
    }
    func move(clock: Double, quiet: Bool, subtle: Bool = false) {
        let j = PetJoints(key: key, clock: clock, phase: phase, still: quiet, canTurn: canTurn)
        let amount = subtle ? 0.48 : 1.0
        chest.setAffineTransform(CGAffineTransform(translationX: 0, y: j.rise * size.height * amount).rotated(by: j.torso * amount))
        guard canTurn else { return }
        head.setAffineTransform(CGAffineTransform(rotationAngle: j.neck * amount))
        for (i, ear) in ears.enumerated() where !ear.isHidden {
            let rotation = CGAffineTransform(rotationAngle: (i == 0 ? -1 : 0.76) * j.ear)
            if ear.affineTransform() != rotation { ear.setAffineTransform(rotation) }
        }
    }
}

/// Short, interruptible pose handoffs. Sampling a new pose never resets the breathing clock.
final class PetStage {
    private var front = PetPose()
    private var previous = PetPose()
    private let lights = (0..<4).map { _ in CALayer() }
    private var lastMark: String?
    private var cache = [String: CGImage]()
    private var changeAt = -1.0
    private var duration = 0.0
    private var oldCenter = CGPoint.zero
    private var actionChanged = false
    private var cleanExposure = false
    private var stillBounds: CGRect?
    private let thread = CAShapeLayer()
    private let knot = CALayer()
    private(set) var frames = 0
    private(set) var lift = 0.0
    var imageFile: String { front.file }
    var key: String { front.key }
    func install(_ root: CALayer) {
        root.addSublayer(previous.layer)
        thread.zPosition = 3
        thread.isHidden = true
        knot.isHidden = true
        thread.lineCap = .round
        thread.fillColor = nil
        thread.strokeColor = CGColor(red: 0.98, green: 0.66, blue: 0.12, alpha: 1)
        knot.contents = symbol("sparkle")
        knot.zPosition = 3
        root.addSublayer(thread)
        root.addSublayer(knot)
        root.addSublayer(front.layer)
        for light in lights {
            light.contentsGravity = .resizeAspect
            root.addSublayer(light)
        }
    }
    static func ease(_ t: Double) -> Double {
        let x = min(1, max(0, t))
        return x * x * (3 - 2 * x)
    }
    /// Advance continuous motion on the display clock. Only the hand-drawn pose
    /// follows the exposure sheet. The gaze has 16 directions, not 16 time steps.
    @discardableResult func present(
        _ name: String, time: Double, clock: Double, gaze: Int? = nil, width: Double, height: Double,
        quiet: Bool = false, fx: Bool = true, target: CGPoint = .zero, plain: Bool = false, subtle: Bool = false
    ) -> CGRect {
        let atlas = PetAtlas.shared
        let clip = atlas.clip(name, plain: plain)
        let seconds = plain ? time * clip.span / atlas[name].span : time
        let sample = clip.sample(at: seconds)
        let i = name == "look" ? max(0, min(clip.frames.count - 1, gaze ?? 0)) : sample.index
        let f = clip.frames[i]
        let motion = PetMotion(name, f, seconds, clip.span, quiet: quiet || subtle)
        let box = motion.target(f, width: width, scale: height)
        let landing = CGPoint(x: box.midX + height * (f.centerOffset ?? 0), y: box.minY)
        // Under Reduce Motion the same exposure can last several seconds.
        // Recheck size and image, but don't re-commit identical layer trees.
        let bounds = CGRect(x: landing.x - box.width / 2, y: landing.y, width: box.width, height: box.height)
        if quiet && target == .zero && stillBounds == bounds && front.key == name && front.file == f.file {
            return bounds
        }
        stillBounds = quiet && target == .zero ? bounds : nil
        frames += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if front.file != f.file || front.key != name {
            let initial = front.file.isEmpty
            actionChanged = front.key != name
            oldCenter = front.layer.position
            swap(&front, &previous)
            front.layer.isHidden = false
            front.layer.zPosition = 1
            previous.layer.zPosition = 0
            changeAt = clock
            // A clean handoff between consecutive new cels prevents a double
            // mouth or four eyes. Keep longer ease at transitions between clips.
            cleanExposure = !plain && (f.centerOffset != nil || previous.sprite?.centerOffset != nil)
            let limit = actionChanged ? 0.115 : (name == "look" ? 0.041 : 0.061)
            duration = initial || quiet ? 0 : min(limit, Double(f.ms) * 0.00053)
        }
        if quiet { duration = 0 }
        let mix = duration > 0 ? Self.ease((clock - changeAt) / duration) : 1
        front.load(f, key: name, target: box)
        front.phase = (seconds / clip.span).truncatingRemainder(dividingBy: 1)
        let offset = actionChanged ? 1 - mix : 0
        let position = CGPoint(
            x: landing.x + (oldCenter.x - landing.x) * offset,
            y: landing.y + (oldCenter.y - landing.y) * offset)
        if front.layer.position != position { front.layer.position = position }
        lift = max(0, position.y - 3)
        // A drawn in-between already contains the correct intermediate hand.
        // Never dissolve an outgoing hand over it. Only ease the travel above.
        let exposure = cleanExposure ? 1.0 : mix
        let alpha = Float(min(1, exposure * 1.27))
        if front.layer.opacity != alpha { front.layer.opacity = alpha }
        front.move(clock: clock, quiet: quiet, subtle: subtle)
        if previous.layer.isHidden != (exposure >= 1) { previous.layer.isHidden = exposure >= 1 }
        if exposure < 1 {
            previous.layer.opacity = Float(min(1, (1 - mix) * 1.6))
            previous.layer.position = position
            previous.move(clock: clock, quiet: quiet, subtle: subtle)
        }
        updateLights(fx ? motion.mark : nil, clock, position, height)
        drawThread(to: target, center: width / 2, height: height, time: time)
        return CGRect(x: position.x - box.width / 2, y: position.y, width: box.width, height: box.height)
    }

    /// At a screen edge the pet window may stop short of a real cursor.
    /// Draw the connection without dragging either the window or the artwork offscreen.
    private func drawThread(to target: CGPoint, center: Double, height: Double, time: Double) {
        let reach = hypot(target.x, target.y)
        guard key == "pounce", reach > 6, time > 0.81, time < 1.8 else {
            if !thread.isHidden {
                thread.isHidden = true
                knot.isHidden = true
            }
            return
        }
        let start = CGPoint(x: center, y: 3 + height * 0.39)
        let end = CGPoint(x: start.x + target.x * height / 500, y: start.y - target.y * height / 500)
        let amount = Self.ease((time - 0.81) / 0.14) * (1 - Self.ease((time - 1.645) / 0.155))
        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(to: end, control: CGPoint(
            x: (start.x + end.x) / 2 + sin(time * 13) * 2, y: (start.y + end.y) / 2 - reach * height * 0.00038))
        thread.isHidden = false
        thread.path = path
        thread.strokeEnd = amount
        thread.lineWidth = max(1.2, height * 0.005)
        knot.isHidden = false
        knot.position = end
        knot.bounds = CGRect(x: 0, y: 0, width: height * 0.08, height: height * 0.08)
        knot.opacity = Float(amount)
    }
    func symbol(_ name: String) -> CGImage? {
        if let mark = cache[name] { return mark }
        let color: NSColor
        switch name {
        case "heart.fill": color = NSColor(red: 1, green: 0.34, blue: 0.47, alpha: 1)
        case "zzz", "snowflake": color = .systemTeal
        case "music.note": color = NSColor(red: 0.04, green: 0.70, blue: 0.53, alpha: 1)
        default: color = NSColor(red: 1, green: 0.68, blue: 0.08, alpha: 1)
        }
        let style = NSImage.SymbolConfiguration(pointSize: 36, weight: .bold).applying(
            .init(paletteColors: [color]))
        guard
            let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(
                style)
        else { return nil }
        let im = icon.cgImage(forProposedRect: nil, context: nil, hints: nil)
        cache[name] = im
        return im
    }
    private func updateLights(_ mark: String?, _ time: Double, _ origin: CGPoint, _ height: Double) {
        if lastMark != mark {
            for light in lights {
                light.zPosition = 2
                light.contents = mark.flatMap(symbol)
                light.isHidden = mark == nil
            }
            lastMark = mark
        }
        if let mark = mark {
            for (i, light) in lights.enumerated() {
                let slow = mark == "zzz" || mark == "snowflake"
                let u = (Double(i) * 0.25 + time / (slow ? 2.3 : 1.28)).truncatingRemainder(dividingBy: 1)
                let p = sin(u * .pi)
                let size = (0.048 + p * (i % 3 == 0 ? 0.045 : 0.022)) * height
                let side = (i % 2 == 0 ? 1.0 : -1.0)
                let x = origin.x + side * (0.22 + u * 0.15 + 0.038 * sin(6.28 * u + Double(i))) * height
                let y = origin.y + height * (mark == "snowflake" ? 1.15 - 0.92 * u : 0.45 + 0.68 * u)
                light.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                light.position = CGPoint(x: x, y: y)
                light.opacity = Float(p * 0.96)
            }
        }

    }
}

final class PetPortraitView: NSView {
    let stage = PetStage()
    private var target: CALayer?
    func showTarget(_ time: Double?) {
        if time == nil && target?.isHidden != false { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let time else {
            target?.isHidden = true
            return
        }
        if target == nil {
            let arrow = CALayer()
            let image = NSImage(systemSymbolName: "cursorarrow", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [NSColor.systemTeal]))
            arrow.contents = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            arrow.contentsGravity = .resizeAspect
            arrow.bounds = CGRect(x: 0, y: 0, width: 23, height: 29)
            arrow.shadowOpacity = 0.2
            arrow.shadowRadius = 2
            arrow.shadowOffset = CGSize(width: 0, height: -1)
            layer?.addSublayer(arrow)
            target = arrow
        }
        target?.isHidden = false
        let distance = 1 - PetStage.ease((time - 0.24) / 0.65) + PetStage.ease((time - 1.6) / 0.4)
        target?.position = CGPoint(x: bounds.midX + 8 + distance * 70, y: 74 + 41 * distance)
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        stage.install(layer!)
    }
    required init?(coder: NSCoder) { nil }
}
struct PetPortrait: NSViewRepresentable {
    let m: PetModel
    func makeNSView(context: Context) -> PetPortraitView {
        let v = PetPortraitView(frame: .zero)
        m.portrait = v
        return v
    }
    func updateNSView(_ view: PetPortraitView, context: Context) {}
}
struct PetStudioPreview: NSViewRepresentable {
    let m: PetModel
    func makeNSView(context: Context) -> PetPortraitView {
        let v = PetPortraitView(frame: .zero)
        m.studioPortrait = v
        return v
    }
    func updateNSView(_ view: PetPortraitView, context: Context) {}
}
