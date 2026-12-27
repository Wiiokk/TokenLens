import SwiftUI

/// Shape samples are computed once for Core Animation. None of the views
/// under the mask (including the glass and live numbers) run per frame.
enum HUDUnfold {
    struct Aperture: Shape {
        let amount: CGFloat
        let edge: HUDPosition
        let rest: CGRect
        let rail: CGSize

        static func reach(_ amount: CGFloat) -> CGFloat { amount * (0.34 + 0.66 * amount) }

        /// Invert the expansion along the axis perpendicular to the rail.
        /// A frame may be committed later than the original request.
        static func phase(forReach distance: CGFloat) -> CGFloat {
            let d = min(1, max(0, distance))
            return (2 * d) / (0.34 + sqrt(0.34 * 0.34 + 2.64 * d))
        }

        func bounds(in full: CGRect) -> CGRect {
            let p = min(1, max(0, amount))
            if p == 1 { return full }
            let compact: CGRect
            if !rest.isEmpty {
                compact = rest.offsetBy(dx: full.minX, dy: full.minY).intersection(full)
            } else if edge.vertical {
                let w = min(48, full.width), h = min(136, rail.height, full.height)
                compact = CGRect(x: edge == .left ? full.minX : full.maxX - w,
                                 y: full.midY - h / 2, width: w, height: h)
            } else {
                let w = min(136, rail.width, full.width), h = min(48, full.height)
                compact = CGRect(x: full.midX - w / 2, y: edge == .bottom ? full.maxY - h : full.minY,
                                 width: w, height: h)
            }
            let spread = 1 - (1 - p) * (1 - p)
            let reach = Self.reach(p)
            let x = edge.vertical ? reach : spread
            let y = edge.vertical ? spread : reach
            return CGRect(x: compact.minX + (full.minX - compact.minX) * x,
                          y: compact.minY + (full.minY - compact.minY) * y,
                          width: compact.width + (full.width - compact.width) * x,
                          height: compact.height + (full.height - compact.height) * y)
        }

        /// A floating panel starts as a soft, rounded surface. Keep the small
        /// final recoil below the fade threshold so it can't flash on closing.
        var opacity: CGFloat {
            guard rest.isEmpty else { return 1 }
            let t = min(1, max(0, (amount - 0.055) / 0.31))
            return t * t * (3 - 2 * t)
        }

        func path(in rect: CGRect) -> Path {
            HUDOutline(attached: !rest.isEmpty).path(in: bounds(in: rect))
        }
    }

    /// Build 76 composited the text over the shaded material, then
    /// clipped both to one outline. Keep all three on the same timeline.
    struct Notch {
        static let opening = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.23, y: 0.68),
                                              endControlPoint: UnitPoint(x: 0.23, y: 1))
        static let closing = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.38, y: 0.02),
                                              endControlPoint: UnitPoint(x: 0.22, y: 1.14))

        static func amount(for exposure: CGFloat) -> CGFloat {
            // The end of the return curve crosses zero. Reflect that short
            // part of the curve so the lower edge never exposes the camera.
            if exposure < 0 { return min(0.011, -exposure * 0.65) }
            return min(1, exposure)
        }

        let amount: CGFloat
        private func ramp(_ from: CGFloat, _ to: CGFloat) -> CGFloat {
            let t = min(1, max(0, (amount - from) / (to - from)))
            return t * t * (3 - 2 * t)
        }

        var shade: CGFloat { 1 - ramp(0.04, 0.52) }
        var contentOpacity: CGFloat { ramp(0.23, 0.74) }
        var offset: CGFloat { -(1 - amount) * 24 }
    }

    struct Flight {
        let origin: CGFloat
        let opening: Bool
        let start: CFTimeInterval
        var initialVelocity: CGFloat = 0
        var attached = false
        var elasticLanding = false
        var end: CGFloat { opening ? 1 : 0 }
        private var extended: Bool { !attached && opening && elasticLanding }
        private var steps: Int {
            // Sample the original SwiftUI timing curves once per flight.
            // Their start, inflection points and small recoil need more
            // precision than the floating capsule's 30 intervals.
            if attached { return opening ? 126 : 129 }
            return extended ? 36 : 30
        }
        private var travelDuration: Double {
            let full = attached ? (opening ? 0.42 : 0.43) : (opening ? 0.39 : 0.34)
            return max(0.14, full * sqrt(abs(end - origin)))
        }
        var duration: Double { extended ? travelDuration * 1.2 : travelDuration }

        func value(_ progress: CGFloat) -> CGFloat {
            let t = min(1, max(0, progress))
            if attached {
                let curve = opening ? Notch.opening : Notch.closing
                var exposure = origin + (end - origin) * curve.value(at: t)
                // A direction change starts on the presented frame. Blend
                // its velocity into the native curve only for a reversal.
                if initialVelocity != 0 && t < 0.30 {
                    let slope = (end - origin) * (opening ? 0.68 / 0.23 : 0.02 / 0.38)
                    exposure += (initialVelocity * duration - slope) * t * pow(1 - t / 0.30, 3)
                }
                return Notch.amount(for: exposure)
            }

            let travel = extended ? t * 1.2 : t
            let phase = min(1, travel / 0.83)
            let move = 1 - pow(1 - phase * phase, 3)
            let d: CGFloat
            if extended {
                // A crest at 312 ms, then one even pulse. The 11 pt footer
                // inset contains the full return, including in compact mode.
                let landing = max(0, (t - 2.0 / 3) * 3)
                d = move - 0.0105 * pow(sin(.pi * landing), 2)
            } else {
                let rebound = t > 0.76 ? pow(sin(.pi * (t - 0.76) / 0.24), 2) : 0
                d = move - rebound * (opening ? 0.004 : 0.012)
            }
            // A reversal inherits the current velocity for a short, damped
            // turn. Both the edge and any carried pill sample this curve.
            let coast = initialVelocity * travelDuration * travel * pow(max(0, 1 - travel / 0.30), 3)
            return min(1, max(0, origin + (end - origin) * d + coast))
        }

        func velocity(at time: CFTimeInterval) -> CGFloat {
            let t = (time - start) / duration
            guard t > 0 else { return initialVelocity }
            guard t < 1 else { return 0 }
            // Both samples must be inside this flight. The clamped value
            // outside it would halve the speed on an immediate reversal.
            let step = min(0.001, t, 1 - t)
            return (value(t + step) - value(t - step)) / (2 * step * duration)
        }

        func position(at time: CFTimeInterval) -> CGFloat { value((time - start) / duration) }
        var samples: [CGFloat] { (0...steps).map { value(CGFloat($0) / CGFloat(steps)) } }
        static func animation(_ path: String, values: [Any], duration: Double) -> CAKeyframeAnimation {
            let track = CAKeyframeAnimation(keyPath: path)
            track.values = values
            track.duration = duration
            track.calculationMode = .linear
            track.timingFunction = CAMediaTimingFunction(name: .linear)
            return track
        }
    }
}

/// The AppKit window is allocated once and stays fixed during a reveal.
/// The host owns the mask, so even the first backing-store upload cannot
/// show a full black window when the SwiftUI subtree is first constructed.
@MainActor final class HUDMotionHost: NSView {
    override var isFlipped: Bool { true }
    let body: NSView
    private let contour = CAShapeLayer()
    private var backdrop: NSView?
    private var cameraJoin: CALayer?
    private var cameraCover: CALayer?

    init(body: NSView) {
        self.body = body
        super.init(frame: .zero)
        wantsLayer = true
        body.wantsLayer = true
        body.autoresizingMask = [.width, .height]
        body.frame = bounds
        addSubview(body)
        contour.fillColor = NSColor.black.cgColor
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// A separate glass backing lets Core Animation translate/fade the
    /// labels independently, without running a SwiftUI layout on every frame.
    func useNotchBackdrop(_ enabled: Bool, create: () -> NSView) {
        guard enabled != (backdrop != nil) else { return }
        if enabled {
            let surface = create()
            surface.wantsLayer = true
            surface.autoresizingMask = [.width, .height]
            surface.frame = bounds
            addSubview(surface, positioned: .below, relativeTo: body)
            backdrop = surface
            body.layer?.zPosition = 2
        } else {
            backdrop?.removeFromSuperview()
            backdrop = nil
            body.layer?.zPosition = 0
        }
    }

    func reset() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clearJoin()
        contour.removeAllAnimations()
        contour.opacity = 1
        layer?.mask = nil
        body.layer?.removeAnimation(forKey: "carry")
        body.autoresizingMask = [.width, .height]
        if body.frame != bounds { body.frame = bounds }
        CATransaction.commit()
    }

    /// The small tracking window always keeps its rendered camera. A
    /// transparent mask transfers ownership to the flyout without waiting
    /// for a SwiftUI redraw or changing the hit target. On the return trip
    /// that mask expires in the same compositor transaction as the flight.
    func showCamera(_ visible: Bool, after delay: TimeInterval = 0) {
        guard let layer else { return }
        if visible && cameraCover == nil && delay == 0 { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        cameraCover?.removeAnimation(forKey: "handoff")
        if visible && delay == 0 {
            if layer.mask === cameraCover { layer.mask = nil }
            cameraCover = nil
            return
        }
        let cover = cameraCover ?? CALayer()
        cover.frame = bounds
        cover.backgroundColor = NSColor.black.cgColor
        cover.opacity = visible ? 1 : 0
        if layer.mask !== cover { layer.mask = cover }
        cameraCover = cover
        if visible {
            let wait = CABasicAnimation(keyPath: "opacity")
            wait.fromValue = 0
            wait.toValue = 0
            wait.duration = delay
            cover.add(wait, forKey: "handoff")
        }
    }

    private func clearJoin() {
        body.layer?.removeAnimation(forKey: "unfoldContent")
        body.layer?.removeAnimation(forKey: "unfoldOffset")
        cameraJoin?.removeAllAnimations()
        cameraJoin?.removeFromSuperlayer()
        cameraJoin = nil
    }

    /// Match the original black-to-glass flight with a *single* moving
    /// outline. The parent mask clips both the material and the black fill.
    /// Fit the fill only to the frames that can have ink, including both
    /// ends of interpolated intervals. Its resting opacity is always zero.
    private func joinCamera(on layer: CALayer, samples: [CGFloat], paths: [CGPath],
                            duration: TimeInterval) {
        let frames = samples.map { HUDUnfold.Notch(amount: $0) }
        if let content = body.layer {
            let y = content.position.y
            content.add(HUDUnfold.Flight.animation("opacity", values: frames.map(\.contentOpacity),
                                                    duration: duration), forKey: "unfoldContent")
            content.add(HUDUnfold.Flight.animation("position.y", values: frames.map { y + $0.offset },
                                                    duration: duration), forKey: "unfoldOffset")
        }
        let shades = frames.map(\.shade)
        var coverage = CGRect.null
        for i in shades.indices.dropFirst() where shades[i - 1] > 0 || shades[i] > 0 {
            coverage = coverage.union(paths[i - 1].boundingBoxOfPath).union(paths[i].boundingBoxOfPath)
        }
        guard !coverage.isNull else { return }
        let ink = CALayer()
        ink.name = "cameraJoin"
        ink.frame = coverage.integral
        ink.backgroundColor = NSColor.black.cgColor
        ink.zPosition = 1 // Between glass (0) and content (2), as in build 76.
        ink.opacity = 0
        layer.addSublayer(ink)
        cameraJoin = ink
        ink.add(HUDUnfold.Flight.animation("opacity", values: shades, duration: duration), forKey: "ink")
    }

    /// Only sample the compositor on interruption, never once per frame.
    func presentedPhase(edge: HUDPosition, rest: CGRect, rail: CGSize) -> CGFloat? {
        guard let path = contour.presentation()?.path else { return nil }
        let rect = path.boundingBoxOfPath
        let extent = (edge.vertical ? rect.width : rect.height) + (rest.isEmpty ? HUDPosition.paneGap : 0)
        let compact = rest.isEmpty ? 48 + HUDPosition.paneGap : rest.height
        let full = edge.vertical ? bounds.width : bounds.height
        guard extent.isFinite, full > compact else { return nil }
        return HUDUnfold.Aperture.phase(forReach: (extent - compact) / (full - compact))
    }

    func reveal(_ flight: HUDUnfold.Flight, edge: HUDPosition, rest: CGRect, rail: CGSize,
                finished: @escaping @MainActor () -> Void) {
        guard let layer, !bounds.isEmpty else { finished(); return }
        let full = bounds
        let attached = !rest.isEmpty
        // On ordinary displays the capsule has its own unchanging backing
        // store. Only mask the detail and its transparent crossing gap.
        let detail = attached ? full : edge.detailContent(in: full)
        guard !detail.isEmpty else { finished(); return }
        let samples = flight.samples
        let shapes = samples.map { HUDUnfold.Aperture(amount: $0, edge: edge, rest: rest, rail: rail) }
        let paths = shapes.map { $0.path(in: detail).cgPath }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { Task { @MainActor in finished() } }
        contour.frame = full
        contour.path = paths.last
        contour.opacity = flight.opening ? 1 : 0
        layer.mask = contour
        clearJoin()
        if attached && edge == .notch {
            joinCamera(on: layer, samples: samples, paths: paths, duration: flight.duration)
        }
        if attached {
            contour.removeAnimation(forKey: "fade")
            // The attached mask stays opaque to the very last frame.
            // Its model value hands the camera back on that same commit.
            if !flight.opening {
                contour.add(HUDUnfold.Flight.animation("opacity", values: [1, 1],
                                                        duration: flight.duration), forKey: "fade")
            }
        } else {
            contour.add(HUDUnfold.Flight.animation("opacity", values: shapes.map(\.opacity),
                                                    duration: flight.duration), forKey: "fade")
        }
        contour.add(HUDUnfold.Flight.animation("path", values: paths, duration: flight.duration), forKey: "reveal")
        CATransaction.commit()
    }

    /// Keep the same, already readable alert attached to the moving edge.
    /// Its window is transparent and mouse-through until the two settle.
    func carry(from: CGRect, to: CGRect, in union: CGRect, fractions: [CGFloat], duration: Double) {
        guard let layer = body.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body.autoresizingMask = []
        body.frame = CGRect(x: to.minX - union.minX, y: union.maxY - to.maxY, width: to.width, height: to.height)
        let destination = layer.position
        let points = fractions.map { value in
            CGPoint(x: destination.x + (from.midX - to.midX) * (1 - value),
                    y: destination.y - (from.midY - to.midY) * (1 - value))
        }
        layer.add(HUDUnfold.Flight.animation("position", values: points, duration: duration), forKey: "carry")
        CATransaction.commit()
    }

    var presentedFrame: CGRect? {
        guard let window, let rect = body.layer?.presentation()?.frame else { return nil }
        return CGRect(x: window.frame.minX + rect.minX, y: window.frame.maxY - rect.maxY,
                      width: rect.width, height: rect.height)
    }
}
