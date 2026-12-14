import SwiftUI

/// The app's motion: real springs and short staggers, played once when content changes and then fully idle.
enum Motion {
    static let number = Animation.easeOut(duration: 0.28)
    static let chart = Animation.timingCurve(0.22, 0.75, 0.2, 1, duration: 0.60)
    static let settle = Animation.spring(response: 0.55, dampingFraction: 0.84)
    static let hover = Animation.spring(response: 0.25, dampingFraction: 0.9)

    // The count is monotonic. Only the glyphs spring past their resting baseline.
    static func digitLift(progress: Double, fromRight column: Int) -> Double {
        let delay = Double(min(6, max(0, column))) * 0.035
        let phase = (progress - delay) / (1 - delay)
        guard phase > 0, phase < 1 else { return 0 }
        return sin(phase * .pi * 2) * sin(phase * .pi) * exp(-2.8 * phase) * 2.9
    }

    /// The initial velocity is the largest. Each extra order of magnitude gets
    /// another 160 ms to settle. Absolute time keeps the curve independent of Hz.
    struct CountCurve {
        let start: Double
        let target: Double
        let duration: TimeInterval

        init(from start: Double, to target: Double) {
            self.start = start
            self.target = target
            let distance = abs(target - start)
            duration = distance > 0 && distance.isFinite
                ? min(1.65, 0.28 + 0.16 * log10(1 + distance)) : 0
        }

        func value(time: TimeInterval) -> Double {
            guard time < duration else { return target }
            guard time > 0 else { return start }
            let remaining = 1 - time / duration
            return target + (start - target) * pow(remaining, 3.5)
        }
    }

    /// How long a chart's entrance runs, for `Entrance`.
    static let entranceLength = 1.25

    /// A damped spring's position at time `t`: 0 at the start, a slight overshoot, settled at 1.
    static func spring(_ t: Double, response: Double = 0.62, damping: Double = 0.74) -> Double {
        guard t > 0 else { return 0 }
        guard t < 3 else { return 1 }
        let w0 = 2 * Double.pi / response
        let wd = w0 * (1 - damping * damping).squareRoot()
        return 1 - exp(-damping * w0 * t) * (cos(wd * t) + damping * w0 / wd * sin(wd * t))
    }

    /// One mark of a series rising after its left neighbours, so a chart sweeps in instead of popping.
    static func stagger(_ elapsed: Double, index: Int, count: Int) -> Double {
        let sweep = min(0.4, 0.018 * Double(count))
        return spring(elapsed - sweep * Double(index) / Double(max(1, count - 1)))
    }
}

private struct MotionDisabledKey: EnvironmentKey {
    static let defaultValue = false
}

private struct BoostCountingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var boostCounting: Bool {
        get { self[BoostCountingKey.self] }
        set { self[BoostCountingKey.self] = newValue }
    }

    /// Set when rendering to an image, where nothing will ever animate in.
    var motionDisabled: Bool {
        get { self[MotionDisabledKey.self] }
        set { self[MotionDisabledKey.self] = newValue }
    }
}

/// Never blend two pages or animate their native lists, toolbars or inspector layout.
struct NavigationSurface<Selection: Hashable, Content: View>: View {
    let selection: Selection
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack(alignment: .topLeading) {
            content().transition(.identity)
        }
        .transaction(value: selection) { $0.animation = nil }
    }
}

/// Enter the new view once, after layout. The previous destination is removed immediately.
/// Native tables, inspectors and the Sankey stay put while their controls rise around them.
enum ArrivalRegion: CaseIterable {
    case page, heading, fixed, footer

    var offset: CGFloat {
        switch self {
        case .page: 16
        case .heading: 10
        case .fixed: 0
        case .footer: 14
        }
    }

    var opacity: Double { self == .fixed ? 0.50 : 0.60 }
    var duration: Double {
        switch self {
        case .heading: 0.26
        case .page, .fixed: 0.32
        case .footer: 0.36
        }
    }

    func animation(active: Bool, reduced: Bool, disabled: Bool) -> Animation? {
        guard active, !reduced, !disabled else { return nil }
        return .timingCurve(0.2, 0.74, 0.23, 1, duration: duration)
    }
}

private struct PageArrival: ViewModifier {
    let region: ArrivalRegion
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.appearsActive) private var active
    @ViewState private var entered = false

    func body(content: Content) -> some View {
        let animation = region.animation(active: active, reduced: reduced, disabled: disabled)
        let settled = entered || animation == nil
        content
            .animation(animation) { surface in
                surface.offset(y: settled ? 0 : region.offset)
                    .opacity(settled ? 1 : region.opacity)
            }
            .task {
                guard !entered else { return }
                // A yield alone can be coalesced into the initial layout, especially on Table.
                // Only the incoming view waits one refresh interval, never the navigation action.
                if animation != nil { try? await Task.sleep(for: .milliseconds(17)) }
                guard !Task.isCancelled else { return }
                entered = true
            }
    }
}

extension View {
    func pageArrival(_ region: ArrivalRegion = .page) -> some View {
        modifier(PageArrival(region: region))
    }
}

/// The final text reserves the label width so a changing number never lays out the
/// neighboring cards frame by frame. Sample the curve only during a live transition.
private struct CountUp: View {
    let text: String
    let target: Double
    let format: (Double) -> String
    let liftDigits: Bool
    @ViewState private var displayed: Double
    @ViewState private var phase = 1.0
    @ViewState private var fixedPrefix = 0
    @ViewState private var run: Run?

    private struct Run {
        let timeline: Motion.CountCurve
        let began: CFTimeInterval
    }

    init(_ text: String, target: Double, liftDigits: Bool, format: @escaping (Double) -> String) {
        self.text = text
        self.target = target
        self.liftDigits = liftDigits
        self.format = format
        _displayed = ViewState(initialValue: target)
    }

    var body: some View {
        Text(verbatim: text).monospacedDigit().hidden()
            .overlay(alignment: .leading) {
                // Reading the presentation value only inside Canvas keeps per-frame
                // updates out of the surrounding SwiftUI text layout and chart tree.
                Canvas { context, size in
                    guard size.width > 0, size.height > 0 else { return }
                    let value = displayed == target ? text : format(displayed)
                    let label = context.resolve(Text(verbatim: value).monospacedDigit())
                    let natural = label.measure(in: CGSize(width: 10_000, height: 1_000))
                    let height = max(1, size.height - (liftDigits ? 12 : 0))
                    let scale = min(1, size.width / max(1, natural.width), height / max(1, natural.height))
                    context.scaleBy(x: scale, y: scale)
                    let center = size.height / (2 * scale)
                    guard liftDigits, phase < 1 else {
                        context.draw(label, at: CGPoint(x: 0, y: center), anchor: .leading)
                        return
                    }
                    var x = CGFloat.zero
                    let count = value.count
                    // Stable leading digits and separators stay on their baseline. The last
                    // few changing places lift first, then settle in a short stagger.
                    for (index, character) in value.enumerated() {
                        let lift = index >= fixedPrefix && character.isNumber
                            ? Motion.digitLift(progress: phase, fromRight: count - 1 - index) : 0
                        let glyph = context.resolve(Text(verbatim: String(character)).monospacedDigit())
                        let y = center - lift * min(5, natural.height * 0.17)
                        context.draw(glyph, at: CGPoint(x: x, y: y), anchor: .leading)
                        x += glyph.measure(in: CGSize(width: 1000, height: 1000)).width
                    }
                }
                .padding(.vertical, liftDigits ? -6 : 0)
                .allowsHitTesting(false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: text))
            .onChange(of: target) { _, next in
                let start = displayed
                guard start != next, format(start) != text else {
                    run = nil
                    displayed = next
                    phase = 1
                    return
                }
                if liftDigits {
                    let from = format(start)
                    fixedPrefix = from.count == text.count ? from.commonPrefix(with: text).count : 0
                }
                run = Run(timeline: Motion.CountCurve(from: start, to: next), began: CACurrentMediaTime())
            }
            .background {
                if let run {
                    CountDisplayLink { timestamp in
                        // A newer target may already have replaced this animation.
                        guard self.run?.began == run.began else { return false }
                        let elapsed = max(0, timestamp - run.began)
                        guard elapsed < run.timeline.duration else {
                            displayed = target
                            phase = 1
                            self.run = nil
                            return false
                        }
                        // Keep the initial kick short even when the last few places take
                        // longer to settle. Only the number slows down over the full run.
                        if liftDigits { phase = min(1, elapsed / min(0.42, run.timeline.duration)) }
                        displayed = run.timeline.value(time: elapsed)
                        return true
                    }.allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}

/// Native digit replacement stays local to this label, including on a background ledger refresh.
struct RollingNumber: View {
    let text: String
    let value: Double?
    let counting: ((Double) -> String)?
    let liftDigits: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.boostCounting) private var boostCounting

    init(_ text: String, value: Double? = nil, liftDigits: Bool = false, counting: ((Double) -> String)? = nil) {
        self.text = text
        self.value = value
        self.counting = counting
        self.liftDigits = liftDigits
    }

    private var transition: ContentTransition {
        guard !reduced, !disabled else { return .identity }
        if let value, value.isFinite { return .numericText(value: value) }
        return text.contains(where: \.isNumber) ? .numericText() : .identity
    }

    var body: some View {
        Group {
            if boostCounting {
                if !reduced, !disabled, let counting, let value, value.isFinite, !ProcessInfo.processInfo.isLowPowerModeEnabled {
                    CountUp(text, target: value, liftDigits: liftDigits, format: counting)
                } else {
                    Text(verbatim: text).monospacedDigit().contentTransition(.identity)
                }
            } else {
                Text(verbatim: text)
                    .monospacedDigit()
                    .contentTransition(transition)
                    .animation(reduced || disabled ? nil : Motion.number, value: text)
            }
        }
        .transition(.identity)
    }
}

/// Calls `content` every frame with the seconds since `trigger` changed, then stops the clock: a chart that has
/// settled costs nothing, and data refreshes that keep the same trigger update it without replaying.
struct Entrance<Trigger: Hashable, Content: View>: View {
    let trigger: Trigger
    var length = Motion.entranceLength
    @ViewBuilder let content: (Double) -> Content

    @ViewState private var armed: Trigger?
    @ViewState private var start = Date.now
    @ViewState private var running = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var disabled

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !running || reduceMotion || disabled)) { context in
            content(elapsed(at: context.date))
        }
        .task(id: trigger) {
            let isChange = armed != nil && armed != trigger
            armed = trigger
            guard isChange, !reduceMotion, !disabled else { running = false; return }
            start = .now
            running = true
            try? await Task.sleep(for: .seconds(length))
            if !Task.isCancelled { running = false }
        }
    }

    private func elapsed(at date: Date) -> Double {
        if reduceMotion || disabled { return .infinity }
        // The new data is already here but the clock hasn't restarted: hold at the start, don't flash the end.
        if let armed, armed != trigger { return 0 }
        return running ? date.timeIntervalSince(start) : .infinity
    }
}

/// Lines and areas draw on from left to right, the way Stocks and Health reveal a trend.
struct DrawOn<Trigger: Hashable>: ViewModifier {
    let trigger: Trigger
    @ViewState private var progress = 1.0
    @ViewState private var previous: Trigger?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var disabled

    func body(content: Content) -> some View {
        content
            .mask(alignment: .leading) {
                GeometryReader { geo in
                    Rectangle().frame(width: geo.size.width * (reduceMotion || disabled ? 1 : progress))
                }
            }
            .task(id: trigger) {
                let changed = previous != nil && previous != trigger
                previous = trigger
                guard changed, !reduceMotion, !disabled else { progress = 1; return }
                progress = 0
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(Motion.chart) { progress = 1 }
            }
    }
}

extension View {
    func drawOn<T: Hashable>(trigger: T) -> some View { modifier(DrawOn(trigger: trigger)) }
}

/// Show the measured value on first layout and animate subsequent changes locally.
struct GrowBar: View {
    let fraction: Double
    let color: Color
    var track: Color?
    var cornerRadius: CGFloat = 2
    var minimum: CGFloat = 2
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var disabled

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: cornerRadius).fill(track ?? color.opacity(0.15))
                RoundedRectangle(cornerRadius: cornerRadius).fill(color)
                    .frame(width: max(minimum, geo.size.width * min(1, max(0, fraction))))
                    .animation(reduceMotion || disabled ? nil : Motion.chart, value: fraction)
            }
        }
    }
}
