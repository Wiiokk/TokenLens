import AppKit

/// One clock drives the reach, hand contact and optional nudge.
struct PetPounce {
    let started: Double
    let origin: CGPoint
    let hand: CGPoint
    let destination: CGPoint
    let scale: Double
    let speed: Double
    let pull: CGVector
    var simulated = false
    var applied = CGVector.zero
    var touched = false
    var miss: Double?
    var expected: CGPoint { CGPoint(x: hand.x + applied.dx, y: hand.y + applied.dy) }

    static let clutch = 0.95
    static let release = 1.645
    static let span = 2.04
    static let recovery = 0.33
    static let reach = 1.70
    static func make(
        now: Double, box: CGRect, hand: CGPoint, screen: CGRect, scale: Double, speed: Double, tug: Bool,
        hitArea: CGRect? = nil
    ) -> Self? {
        guard scale > 0, !box.isEmpty, screen.width >= box.width, screen.height >= box.height,
            screen.contains(hand), !(hitArea ?? box).contains(hand)
        else { return nil }
        let x = hand.x - box.width / 2
        let y = hand.y - 3 - scale * 0.39
        let distance = hypot(x - box.minX, y - box.minY)
        guard distance >= scale * 0.20, distance <= scale * reach else { return nil }
        // At the Dock and display edges, keep the feet onscreen and let the arm reach
        // the remaining distance. Rejecting a partially clipped destination used to
        // exclude the entire side between the default pet position and the right edge.
        let destination = CGPoint(
            x: min(screen.maxX - box.width, max(screen.minX, x.rounded())),
            y: min(screen.maxY - box.height, max(screen.minY, y.rounded())))
        let final = CGRect(origin: destination, size: box.size)
        let dx = (box.midX >= hand.x ? 1.0 : -1.0) * min(14, scale * 0.085)
        let dy = final.maxY + 5 <= screen.maxY ? 5.0 : -5.0
        // A rounded incremental nudge must be legal for both the window and cursor.
        let safePull =
            tug
            ? CGVector(
                dx: min(max(dx, ceil(screen.minX - final.minX)), floor(screen.maxX - final.maxX)),
                dy: min(max(dy, ceil(screen.minY - final.minY)), floor(screen.maxY - final.maxY))
            ) : .zero
        return Self(
            started: now, origin: box.origin, hand: hand, destination: destination, scale: scale,
            speed: min(1.25, max(0.86, speed)), pull: safePull)
    }
    static func preview(
        now: Double, box: CGRect, screen: CGRect, scale: Double, speed: Double
    ) -> Self? {
        let side = box.midX < screen.midX ? 1.0 : -1.0
        let x = box.midX + side * scale * 0.90
        let y = box.minY + 3 + scale * 0.52
        let pointer = CGPoint(
            x: min(screen.maxX - 20, max(screen.minX + 20, x)),
            y: min(screen.maxY - 24, max(screen.minY + 24, y)))
        guard
            var jump = make(
                now: now, box: box, hand: pointer, screen: screen, scale: scale, speed: speed, tug: true,
                hitArea: .null)
        else { return nil }
        jump.simulated = true
        return jump
    }
    /// Slow the pose clock smoothly on a miss. The rig can then blend to idle
    /// without jumping from the middle of the leap to the release pose.
    func poseTime(at t: Double) -> Double {
        guard let miss, t >= miss else { return t }
        let u = min(1, (t - miss) / Self.recovery)
        return miss + Self.recovery * u * (1 - 0.5 * u)
    }
    func location(at t: Double) -> CGPoint {
        let flight: Double
        let back: Double
        if let miss, t >= miss {
            let u = min(1, (t - miss) / Self.recovery)
            flight = miss <= 0.42 ? miss : miss + Self.recovery * u * (1 - u) * (1 - u)
            back = PetStage.ease(u)
        } else {
            flight = t
            back = PetStage.ease((t - Self.release) / (Self.span - Self.release))
        }
        let u = PetStage.ease((flight - 0.42) / 0.53)
        return CGPoint(
            x: origin.x + ((destination.x - origin.x) * u + applied.dx) * (1 - back),
            y: origin.y + ((destination.y - origin.y) * u + applied.dy) * (1 - back))
    }
    func nudge(at t: Double) -> CGVector {
        let progress = PetStage.ease((t - 1.04) / 0.38)
        return CGVector(dx: (pull.dx * progress).rounded(), dy: (pull.dy * progress).rounded())
    }
    mutating func giveUp(_ t: Double) {
        guard miss == nil else { return }
        miss = t
    }
    /// Never post events, hide the cursor, suppress hardware or synthesize a click.
    mutating func advance(
        _ t: Double, pointer: CGPoint, pressed: Bool, permitted: Bool,
        move: (CGPoint) -> Bool
    ) -> Bool {
        guard miss == nil, t < Self.release else { return false }
        let tolerance = t < Self.clutch ? 7.0 : (permitted ? 0.9 : 4.0)
        if pressed || hypot(pointer.x - expected.x, pointer.y - expected.y) > tolerance {
            giveUp(t)
            return false
        }
        guard t >= Self.clutch else { return false }
        let first = !touched
        touched = true
        if permitted, pull != .zero {
            let shift = nudge(at: t)
            if shift != applied {
                let target = CGPoint(x: hand.x + shift.dx, y: hand.y + shift.dy)
                guard move(target) else {
                    giveUp(t)
                    return false
                }
                applied = shift
            }
        }
        return first
    }
}

/// Latch a hover once. A short cooldown can delay a catch, but cannot discard a
/// still pointer. Moving a few points after release starts a fresh encounter.
struct PetPursuit {
    private var anchor: CGPoint?
    private var settledAt = 0.0
    private var consumed: CGPoint?
    fileprivate var arrow: PetWindow?

    mutating func reset(at point: CGPoint? = nil) {
        anchor = nil
        consumed = point
    }
    mutating func leave(at point: CGPoint? = nil) {
        anchor = nil
        if let point, let previous = consumed, hypot(point.x - previous.x, point.y - previous.y) >= 9 {
            consumed = nil
        }
    }
    mutating func ready(_ point: CGPoint, now: Double, after: Double) -> Bool {
        if let previous = consumed {
            guard hypot(point.x - previous.x, point.y - previous.y) >= 9 else { return false }
            consumed = nil
        }
        if let anchor, hypot(point.x - anchor.x, point.y - anchor.y) <= 2.5 {
            return now >= after && now - settledAt >= 0.52
        }
        anchor = point
        settledAt = now
        return false
    }
}

/// The rehearsal cursor is a non-interactive jade arrow, deliberately distinct
/// from the real system cursor. Its tip is at the local point (11, 34).
private final class PetPracticeArrow: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let jade = NSColor(red: 0.03, green: 0.54, blue: 0.43, alpha: 1)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -1.5)
        shadow.shadowBlurRadius = 3
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.34)
        shadow.set()
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: 11, y: 34))
        for v in [(14, 11), (19, 17), (23, 8), (28, 11), (23, 19), (31, 20)] {
            arrow.line(to: NSPoint(x: v.0, y: v.1))
        }
        arrow.close()
        arrow.lineJoinStyle = .round
        arrow.lineWidth = 3.8
        NSColor.white.setStroke()
        arrow.stroke()
        NSGraphicsContext.restoreGraphicsState()
        jade.setFill()
        arrow.fill()
    }
}

extension PetController {
    func stopPounce() {
        if let jump = pounce {
            panel.setFrameOrigin(jump.origin)
            pounce = nil
            panel.ignoresMouseEvents = m.prefs.locked
            m.lastRandom = m.now
            pursuit.reset(at: jump.expected)
        } else {
            pursuit.leave()
        }
        pursuit.arrow?.orderOut(nil)
        curiosityAfter = m.now + 0.25
    }

    /// One click previews the entire action without reading or moving the hardware pointer.
    func debugPounce() {
        stopPounce()
        guard panel.isVisible,
            let jump = PetPounce.preview(
                now: m.now, box: panel.frame, screen: safeRect, scale: scaled, speed: 1)
        else { return }
        walking = nil
        pounce = jump
        panel.ignoresMouseEvents = true
        if pursuit.arrow == nil {
            let arrow = PetWindow(PetPracticeArrow(frame: NSRect(x: 0, y: 0, width: 42, height: 44)))
            arrow.ignoresMouseEvents = true
            arrow.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
            pursuit.arrow = arrow
        }
        drawArrow(at: jump.expected, age: 0)
        pursuit.arrow?.orderFrontRegardless()
    }
    private func drawArrow(at tip: CGPoint, age: Double) {
        guard let arrow = pursuit.arrow else { return }
        let glide = 1 - PetStage.ease(age / 0.32)
        let free = PetStage.ease((age - PetPounce.release) / 0.38)
        arrow.setFrameOrigin(
            CGPoint(x: tip.x - 11 + 9 * glide + free * 20, y: tip.y - 34 + 15 * glide + free * 30))
        arrow.alphaValue = (1 - 0.55 * glide) * (1 - free)
    }

    private static let interruptEvents: [CGEventType] = [
        .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel,
    ]
    private func inputActive(within span: Double) -> Bool {
        if NSEvent.pressedMouseButtons != 0
            || !NSEvent.modifierFlags.intersection([.shift, .control, .command, .option]).isEmpty
        {
            return true
        }
        return Self.interruptEvents.contains {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) <= span
        }
    }

    private func tryPounce(_ t: Double, at q: CGPoint) -> Bool {
        let box = panel.frame
        // Avoid asking the window server for the screen's usable frame when
        // the pointer is nowhere near the character.
        let margin = -PetPounce.reach * scaled
        if !box.insetBy(dx: margin, dy: margin).contains(q) {
            pursuit.leave(at: q)
            return false
        }
        let hit =
            pet.drawing.isEmpty
            ? box
            : pet.drawing.insetBy(dx: -9, dy: -7)
                .offsetBy(dx: box.minX, dy: box.minY).intersection(box)
        guard !pressed, !dragging, walking == nil,
            t >= m.activeUntil, m.pinned == nil, m.theater == nil,
            hub?.isKeyWindow != true || hub?.frame.contains(q) != true,
            let jump = PetPounce.make(
                now: t, box: box, hand: q, screen: safeRect, scale: scaled, speed: m.prefs.speed,
                tug: m.prefs.tug && m.prefs.curious, hitArea: hit)
        else {
            pursuit.leave(at: q)
            return false
        }
        guard pursuit.ready(q, now: t, after: curiosityAfter), !inputActive(within: 0.65),
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.loginwindow"
        else { return false }
        panel.ignoresMouseEvents = true
        pounce = jump
        return true
    }

    func catchPointer(_ t: Double, quiet: Bool) -> Double? {
        let rehearsal = pounce?.simulated == true
        let allowed =
            !quiet && !m.test && m.prefs.curious && !m.prefs.locked && !card.isShown
            && m.waits.isEmpty && !m.focus.isActive
        // A preview can only animate a synthetic pointer. Never begin a desktop
        // catch during the gap between the end of its jump and the end of its cue.
        guard panel.isVisible, rehearsal || (allowed && m.debug.current == nil) else {
            if pounce != nil { stopPounce() } else { pursuit.leave() }
            return nil
        }
        if pounce == nil, !tryPounce(t, at: NSEvent.mouseLocation) { return nil }
        guard var jump = pounce else { return nil }
        let age = (t - jump.started) * jump.speed
        guard age < PetPounce.span, age - (jump.miss ?? age) < PetPounce.recovery else {
            stopPounce()
            curiosityAfter = t + (jump.miss == nil ? 1.6 : 0.35)
            return nil
        }
        if jump.simulated {
            let pointer = jump.expected
            if jump.advance(age, pointer: pointer, pressed: false, permitted: true, move: { _ in true }) {
                burst(symbol: "heart.fill")
            }
            drawArrow(at: jump.expected, age: age)
        } else {
            let q = NSEvent.mouseLocation
            let started = jump.started
            let interrupted = inputActive(within: t - started)
            let caught = jump.advance(
                age, pointer: q, pressed: interrupted, permitted: m.prefs.tug && m.prefs.curious
            ) { point in
                // Quartz uses the upper left of the primary display, even for a secondary screen.
                guard let top = NSScreen.screens.first?.frame.maxY, safeRect.contains(point),
                    hypot(NSEvent.mouseLocation.x - q.x, NSEvent.mouseLocation.y - q.y) < 0.8,
                    !inputActive(within: m.now - started)
                else { return false }
                return CGWarpMouseCursorPosition(CGPoint(x: point.x, y: top - point.y)) == .success
            }
            if caught {
                burst(symbol: "heart.fill")
                m.say(["抓到你啦！", "借我抱一小会儿", "小箭头，别跑呀"].randomElement()!, seconds: 1.4)
            }
            if !jump.touched && jump.miss == age && !interrupted { m.say("差一点点……", seconds: 1.2) }
        }
        let origin = jump.location(at: age)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        pounce = jump
        return jump.poseTime(at: age)
    }
}
