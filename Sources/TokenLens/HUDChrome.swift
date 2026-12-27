import AppKit
import SwiftUI

struct HUDChrome: Codable, Equatable, Sendable {
    enum Surface: String, CaseIterable, Codable {
        case glass, clear, frosted, solid
        var label: String {
            switch self {
            case .glass: "Liquid Glass"
            case .clear: tr("清透玻璃")
            case .frosted: tr("磨砂")
            case .solid: tr("纯色")
            }
        }
    }
    enum Glow: String, CaseIterable, Codable {
        case spectrum, mono, duo, still, off
        var label: String {
            switch self {
            case .spectrum: tr("彩色跑马灯")
            case .mono: tr("自定义单色")
            case .duo: tr("双色流光")
            case .still: tr("静态光晕")
            case .off: tr("关闭")
            }
        }
    }
    var surface = Surface.glass
    var glow = Glow.spectrum
    var intensity = 66
    var seconds = 12
    var pulseEnabled: Bool?
    var breathes: Bool {
        get { pulseEnabled ?? true }
        set { pulseEnabled = newValue }
    }
    // v1 kept a single style. Leave those keys readable and derive the two
    // profiles lazily, keeping a previous explicit opt-out in both states.
    private var activeRecipe: HUDGlowProfile?
    private var restingRecipe: HUDGlowProfile?
    private var trigger: HUDGlowRules?
    var workingLight: HUDGlowProfile {
        get { activeRecipe ?? .init(mode: glow, intensity: intensity, seconds: seconds, breathes: breathes) }
        set { activeRecipe = newValue.normalized }
    }
    var idleLight: HUDGlowProfile {
        get {
            if let restingRecipe { return restingRecipe }
            var blue = HUDGlowProfile.idle
            if glow == .off || intensity == 0 { blue.mode = .off }
            if glow == .still || !breathes { blue.breathes = false }
            return blue
        }
        set { restingRecipe = newValue.normalized }
    }
    var lightRules: HUDGlowRules {
        get { trigger ?? HUDGlowRules() }
        set { trigger = newValue.normalized }
    }
    /// Preserve unset legacy values when testing for a lighting-only edit.
    mutating func copyLighting(from other: Self) {
        activeRecipe = other.activeRecipe
        restingRecipe = other.restingRecipe
        trigger = other.trigger
    }
    mutating func normalizeLights() {
        activeRecipe = activeRecipe?.normalized
        restingRecipe = restingRecipe?.normalized
        trigger = trigger?.normalized
    }
    var history = true
    var showSessions = true
    var showAccount = true
    var showUsage = true
}

struct HUDChromeEditor: View {
    @Binding var style: HUDChrome
    @AppStorage("hud.displayEmail", store: AppPreferences.defaults) private var email = false
    var body: some View {
        Section(tr("刘海与胶囊")) {
            Picker(tr("材质"), selection: $style.surface) {
                ForEach(HUDChrome.Surface.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle(tr("读取进度"), isOn: $style.history)
                .help(tr("仅在预计或已持续约一分钟的大批量读取时显示。"))
            Toggle(tr("当前账户"), isOn: $style.showAccount)
            Toggle(tr("用量趋势"), isOn: $style.showUsage)
            if style.showAccount {
                Toggle(tr("显示 Codex 邮箱 · 下次核对账户后生效"), isOn: $email)
            }
            Toggle(tr("会话"), isOn: $style.showSessions)
        }
    }
}

/// The black cutout's shoulders flare out at the very top. The same contour
/// drives the panel material and the outside-only light mask.
struct HUDOutline: Shape {
    var attached: Bool
    var pill: Bool = false
    func path(in r: CGRect) -> Path {
        if !attached {
            return Path(roundedRect: r, cornerRadius: pill ? min(r.height, r.width) / 2 : 23, style: .continuous)
        }
        let shoulder = min(9, r.width / 8, r.height / 3)
        let radius = min(22, r.height / 3, r.width / 4)
        let l = r.minX + shoulder, h = r.maxX - shoulder
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: l, y: r.minY + shoulder), control: CGPoint(x: l, y: r.minY))
        p.addLine(to: CGPoint(x: l, y: r.maxY - radius))
        p.addQuadCurve(to: CGPoint(x: l + radius, y: r.maxY), control: CGPoint(x: l, y: r.maxY))
        p.addLine(to: CGPoint(x: h - radius, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: h, y: r.maxY - radius), control: CGPoint(x: h, y: r.maxY))
        p.addLine(to: CGPoint(x: h, y: r.minY + shoulder))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: h, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct HUDMaterial<Outline: Shape>: View {
    let outline: Outline
    let style: HUDChrome.Surface
    @Environment(\.accessibilityReduceTransparency) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let fill = Color(nsColor: .windowBackgroundColor)
        Group {
            if reduced || contrast == .increased || style == .solid {
                outline.fill(fill).overlay(outline.stroke(.primary.opacity(0.18), lineWidth: 1))
            } else if style == .frosted {
                outline.fill(.regularMaterial)
            } else if style == .clear {
                outline.fill(fill.opacity(0.38)).glassEffect(.clear, in: outline)
            } else {
                outline.fill(fill.opacity(0.32)).glassEffect(.regular, in: outline)
            }
        }.transaction { $0.animation = nil }
    }
}

/// Keep the glowing pixels out of the hit target. In particular, the halo
/// on either side of the camera must never intercept a menu bar click.
@MainActor final class HUDHalo {
    private let camera = CAShapeLayer()
    private let entrance = CALayer()
    private let ribbon = HUDLightRibbon()
    private var target: HUDGlowProfile?
    private var mayAnimate = false
    private var extinction: Task<Void, Never>?
    enum Phase { case hidden, settling, igniting, running, still }
    private(set) var phase = Phase.hidden
    private var ignition: Task<Void, Never>?
    private var stencil: (spec: Spec, image: CGImage)?
    var hasRunningAnimations: Bool {
        ribbon.animating || [camera, entrance, entrance.mask].contains { $0?.animationKeys()?.isEmpty == false }
    }
    var isVisible: Bool { window.isVisible }
    private let window: NSPanel
    private var previous: Spec?
    struct Spec: Equatable {
        let size: CGSize
        let attached: Bool
        let pill: Bool
        let scale: CGFloat
        var position: HUDPosition = .top
    }
    init() {
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isExcludedFromWindowsMenu = true
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.level = .init(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        entrance.opacity = 0
        camera.fillColor = NSColor.black.cgColor
        camera.anchorPoint = CGPoint(x: 0.5, y: 1)
        view.layer?.addSublayer(camera)
        view.layer?.addSublayer(entrance)
        entrance.addSublayer(ribbon.layer)
        window.contentView = view
    }
    func respond(_ spring: HUDNoticeSpring) {
        guard let spec = previous, spec.attached, isVisible else { return }
        let frame = entrance.bounds
        let rect = CGRect(x: Self.shoulderExtent, y: 0, width: spec.size.width, height: spec.size.height)
        let path = HUDOutline(attached: true).path(in: rect)
            .applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: frame.height)).cgPath
        let frames = (0...54).map { i in
            let scale = spring.cameraScale(CGFloat(i) / 54, size: spec.size)
            return NSValue(caTransform3D: CATransform3DMakeScale(scale.width, scale.height, 1))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        camera.frame = frame
        camera.contentsScale = spec.scale
        // No drawing once the transient shape and transform expire.
        camera.add(HUDUnfold.Flight.animation("path", values: [path, path], duration: spring.duration), forKey: "surface")
        let animation = HUDUnfold.Flight.animation("transform", values: frames, duration: spring.duration)
        camera.add(animation, forKey: "receipt")
        entrance.add(animation, forKey: "receipt")
        CATransaction.commit()
    }

    func stopResponse() {
        camera.removeAllAnimations()
        entrance.removeAnimation(forKey: "receipt")
    }

    private func stop() {
        stopResponse()
        extinction?.cancel()
        extinction = nil
        ignition?.cancel()
        ignition = nil
        entrance.mask?.removeAllAnimations()
        entrance.mask = nil
        entrance.removeAllAnimations()
        ribbon.stop()
    }

    func hide() {
        guard phase != .hidden || window.isVisible else { return }
        // WindowServer may retain the last composite of an ordered-out
        // panel. Blank both the window and the layer before recycling it.
        window.alphaValue = 0
        if window.isVisible { window.orderOut(nil) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stop()
        entrance.opacity = 0
        ribbon.layer.mask = nil
        target = nil
        CATransaction.commit()
        phase = .hidden
        previous = nil
    }

    static let extent: CGFloat = 20
    // Only the passive, click-through panel grows.  The opening target
    // stays exactly the width of the camera, including on small displays.
    static let shoulderExtent: CGFloat = 58

    static func maskImage(_ spec: Spec) -> CGImage? {
        let scale = spec.scale
        let margin = spec.attached ? shoulderExtent : extent
        let bounds = CGRect(x: 0, y: 0, width: spec.size.width + 2 * margin,
                            height: spec.size.height + (spec.attached ? extent : 2 * extent))
        guard scale > 0, let context = CGContext(data: nil, width: Int(ceil(bounds.width * scale)),
                height: Int(ceil(bounds.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // The bitmap's initial coordinate system is in pixels, even on Retina.
        // Flip around its physical height before drawing the outline in points.
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        let rect = CGRect(origin: CGPoint(x: margin, y: spec.attached ? 0 : extent), size: spec.size)
        let path = HUDOutline(attached: spec.attached, pill: spec.pill).path(in: rect).cgPath
        context.addRect(bounds)
        context.addPath(path)
        context.clip(using: .evenOdd)
        context.setStrokeColor(gray: 1, alpha: 1)
        context.setLineJoin(.round)
        for radius in stride(from: 19, through: 1, by: -1) {
            context.addPath(path)
            let r = CGFloat(radius)
            context.setLineWidth(r * 2)
            context.setAlpha(0.32 * pow(1 - r / extent, 2.4))
            context.strokePath()
        }
        if spec.attached {
            // Carry the same moving spectrum out along the menu bar. Blend
            // a wide plume and a narrow core into the outline in mask space
            // so their colours and breathing can never drift out of sync.
            context.setAlpha(1)
            let stops: [CGFloat] = [0, 0.18, 0.36, 0.54, 0.72, 0.86, 1]
            let colors = stops.map { x in CGColor(gray: 1, alpha: 1 - x * x * (3 - 2 * x)) }
            if let plume = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(),
                                     colors: colors as CFArray, locations: stops) {
                for anchor in [rect.minX + 5, rect.maxX - 5] {
                    for (width, height, alpha) in [(60.0, 18.0, 0.52), (45.0, 6.5, 0.58)] {
                        context.saveGState()
                        context.translateBy(x: anchor, y: 0)
                        context.scaleBy(x: width, y: height)
                        context.setAlpha(alpha)
                        context.drawRadialGradient(plume, startCenter: .zero, startRadius: 0,
                                                   endCenter: .zero, endRadius: 1, options: [])
                        context.restoreGState()
                    }
                }
            }
        }
        return context.makeImage()
    }

    func update(frame: CGRect, attached: Bool, pill: Bool, style: HUDChrome,
                scale: CGFloat, animated: Bool, working: Bool = true, stateChange: Bool = false,
                position: HUDPosition = .top) {
        let light = working ? style.workingLight : style.idleLight
        let transition = Double(style.lightRules.transitionMS) / 1000
        let fade: TimeInterval = stateChange ? transition : 0.18
        guard light.emitsLight else {
            if !animated || fade == 0 || phase == .settling || !window.isVisible { hide(); return }
            guard extinction == nil else { return }
            target = light
            ribbon.apply(light, animated: true, duration: fade)
            extinction = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(fade)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.hide()
            }
            return
        }
        extinction?.cancel()
        extinction = nil
        let extent = Self.extent
        var rect = frame.insetBy(dx: attached ? -Self.shoulderExtent : -extent, dy: -extent)
        if attached { rect.size.height -= extent }
        let spec = Spec(size: frame.size, attached: attached, pill: pill, scale: scale, position: position)
        if window.frame != rect { window.setFrame(rect, display: false) }
        let sameContour = previous == spec && window.isVisible
        let rekindle = phase == .hidden && animated && (!stateChange || transition > 0)
        if sameContour && animated == mayAnimate {
            guard light != target else { return }
            let catchLight = stateChange && animated && fade > 0 && light.moves &&
                target?.moves == false && target?.emitsLight == true &&
                light.coverage >= (target?.coverage ?? 0)
            target = light
            if catchLight && phase != .settling {
                ignition?.cancel()
                ignite(duration: fade, keepDot: true)
                finishIgnition(after: fade, spec: spec)
                return
            }
            if phase != .settling { ribbon.apply(light, animated: animated, duration: fade) }
            if phase != .settling && phase != .igniting { phase = steadyState }
            return
        }
        if stencil?.spec != spec {
            guard let image = Self.maskImage(spec) else { hide(); return }
            stencil = (spec, image)
        }
        if rekindle { window.alphaValue = 0 }
        previous = spec
        target = light
        mayAnimate = animated
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stop()
        entrance.anchorPoint = CGPoint(x: 0.5, y: attached ? 1 : 0.5)
        entrance.frame = CGRect(origin: .zero, size: rect.size)
        entrance.opacity = rekindle ? 0 : 1
        ribbon.place(in: entrance.bounds, span: max(frame.width, frame.height), facing: pill ? position : nil)
        let mask = CALayer()
        mask.frame = ribbon.layer.bounds
        mask.contentsScale = scale
        mask.contents = stencil?.image
        ribbon.layer.mask = mask
        if !rekindle { ribbon.apply(light, animated: animated, duration: 0) }
        CATransaction.commit()
        if !window.isVisible { window.orderFrontRegardless() }
        if !rekindle {
            window.alphaValue = 1
            phase = steadyState
            return
        }

        // Wait for the compact contour to settle before lighting a single
        // pixel. A changed activity signal during the wait replaces the target.
        phase = .settling
        let duration = stateChange ? transition : Double(style.lightRules.relightMS) / 1000
        ignition = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
            guard !Task.isCancelled, self?.previous == spec else { return }
            // The idle dot stays in the middle. Read the latest recipe in
            // case a task began while the camera was settling.
            let time = stateChange || self?.target?.moves == true ? duration : 0.76
            self?.ignite(duration: time)
            self?.finishIgnition(after: time, spec: spec)
        }
    }

    private func finishIgnition(after time: TimeInterval, spec: Spec) {
        ignition = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(time + 0.06)) } catch { return }
            guard let self, !Task.isCancelled, self.previous == spec else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.entrance.mask = nil
            CATransaction.commit()
            self.phase = self.steadyState
            self.ignition = nil
        }
    }
    private var steadyState: Phase {
        ribbon.flowing || ribbon.breathing ? .running : .still
    }

    /// The coloured ribbon keeps its continuous flow. Only its temporary
    /// alpha mask moves, so the advancing tip inherits the local hue.
    private func ignite(duration: TimeInterval, keepDot: Bool = false) {
        guard let target, let spec = previous else { return }
        phase = .igniting
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        entrance.opacity = 1
        if duration > 0 {
            if target.moves {
                let sweep = HUDIgnition(canvas: entrance.bounds.size, rail: max(spec.size.width, spec.size.height),
                                        profile: target)
                let front = sweep.mask(duration: duration)
                if keepDot {
                    // Preserve the idle aperture while the new light reaches
                    // it. Both shapes expose a single, shared colour source.
                    let mask = CALayer()
                    mask.frame = entrance.bounds
                    mask.addSublayer(ribbon.restingAperture())
                    mask.addSublayer(front)
                    entrance.mask = mask
                } else {
                    entrance.mask = front
                }
            }
        }
        if duration > 0 && !keepDot {
            let light = CAKeyframeAnimation(keyPath: "opacity")
            light.values = [0, 0.26, 0.75, 1]
            light.keyTimes = [0, 0.26, 0.58, 1]
            light.calculationMode = .cubic
            light.duration = target.moves ? min(duration * 0.36, 0.68) : duration
            entrance.add(light, forKey: "ignite")
        }
        ribbon.apply(target, animated: mayAnimate, duration: keepDot ? duration : 0,
                     sweeping: keepDot, breathDelay: duration)
        CATransaction.commit()
        window.alphaValue = 1
    }
}
