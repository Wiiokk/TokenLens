import SwiftUI

/// The app's motion: real springs and short staggers, played once when content changes and then fully idle.
enum Motion {
    static let number = Animation.easeOut(duration: 0.28)
    static let chart = Animation.timingCurve(0.22, 0.75, 0.2, 1, duration: 0.60)
    static let settle = Animation.spring(response: 0.55, dampingFraction: 0.84)
    static let hover = Animation.spring(response: 0.25, dampingFraction: 0.9)

    /// Sample the real delta at presentation time. The remaining distance falls
    /// to roughly 25% after one quarter and 5% halfway, with zero terminal velocity.
    struct CountCurve {
        let start: Double
        let target: Double
        let duration: TimeInterval

        init(from start: Double, to target: Double) {
            self.start = start
            self.target = target
            let distance = abs(target - start)
            duration = distance > 0 && distance.isFinite
                ? min(1.15, 0.20 + 0.12 * log10(1 + distance)) : 0
        }

        func value(time: TimeInterval) -> Double {
            guard time < duration else { return target }
            guard time > 0 else { return start }
            let t = time / duration
            let remaining = (1 - t) * (1 - t) * exp(-3.2 * t)
            let sample = target + (start - target) * remaining
            return min(max(start, target), max(min(start, target), sample))
        }

        /// Stop driving the display as soon as rounding has produced the final label.
        func frame(at time: TimeInterval, finalText: String, format: (Double) -> String) -> CountSample? {
            guard time < duration else { return nil }
            let sample = value(time: time)
            let label = format(sample)
            return label == finalText ? nil : CountSample(value: sample, label: label)
        }
    }

    /// Preserve the last painted numeric value for retargeting. A fractional change
    /// that formats to the same text must not invalidate the canvas on a high-Hz display.
    struct CountSample: Equatable {
        let value: Double
        let label: String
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

/// A held selection or ledger refresh reuses the current decision. Each actual change
/// extends the quiet window, so a burst stops immediately and never schedules a replay.
struct MotionVisit: Equatable {
    static let quietPeriod = 0.65
    static let initial = Self(sequence: 0, animated: false, changedAt: 0)
    let sequence: UInt
    let animated: Bool
    let changedAt: TimeInterval

    func permitsArrival(at now: TimeInterval) -> Bool {
        animated && now < changedAt + Self.quietPeriod
    }
}

final class MotionCadence<Value: Equatable> {
    private var current: Value?
    private var visit = MotionVisit.initial

    init() {}
    init(initial: Value) { current = .some(initial) }

    func observe(_ value: Value, at now: TimeInterval) -> MotionVisit {
        if let current, current == value { return visit }
        let firstSelection = current == nil
        current = .some(value)
        if firstSelection { return visit }
        let play = visit.sequence == 0 || now >= visit.changedAt + MotionVisit.quietPeriod
        visit = MotionVisit(sequence: visit.sequence &+ 1, animated: play, changedAt: now)
        return visit
    }
}

private struct PageVisitKey: EnvironmentKey {
    static let defaultValue = MotionVisit.initial
}

extension EnvironmentValues {
    var pageVisit: MotionVisit {
        get { self[PageVisitKey.self] }
        set { self[PageVisitKey.self] = newValue }
    }
}

/// A short response to an explicit local selection, expansion or control state change.
private struct InteractionMotion<Value: Equatable>: ViewModifier {
    let value: Value
    @ViewState private var cadence: MotionCadence<Value>
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled

    init(value: Value) {
        self.value = value
        _cadence = ViewState(initialValue: MotionCadence(initial: value))
    }

    func body(content: Content) -> some View {
        content.transaction(value: value) { transaction in
            let visit = cadence.observe(value, at: CACurrentMediaTime())
            let play = visit.animated && !disabled && !reduced && !transaction.disablesAnimations
                && !ProcessInfo.processInfo.isLowPowerModeEnabled
            transaction.animation = play ? .smooth(duration: 0.19) : nil
            if !play { transaction.disablesAnimations = true }
        }
    }
}

extension View {
    func interactionMotion<Value: Equatable>(value: Value) -> some View {
        modifier(InteractionMotion(value: value))
    }
}

/// Never blend two pages or animate their native lists, toolbars or inspector layout.
struct NavigationSurface<Selection: Hashable, Content: View>: View {
    let selection: Selection
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            content().transition(.identity)
        }
        // Adopt the available detail or card bounds even when the incoming
        // destination consists only of an intrinsically sized progress indicator.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transaction(value: selection) { $0.animation = nil }
    }
}

/// Enter the new view once, after layout. The previous destination is removed immediately.
/// Native tables, inspectors and the Sankey stay put while their controls rise around them.
enum ArrivalRegion: CaseIterable {
    case page, heading, fixed, footer

    var offset: CGFloat {
        switch self {
        case .page: 10
        case .heading: 7
        case .fixed: 0
        case .footer: 6
        }
    }

    var opacity: Double { self == .fixed ? 1 : 0.84 }
    var duration: Double {
        switch self {
        case .heading: 0.26
        case .page, .fixed: 0.32
        case .footer: 0.36
        }
    }

    func animation(active: Bool, reduced: Bool, disabled: Bool) -> Animation? {
        guard self != .fixed, active, !reduced, !disabled else { return nil }
        return .smooth(duration: duration)
    }
}

private struct PageArrival: ViewModifier {
    let region: ArrivalRegion
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.appearsActive) private var active
    @Environment(\.pageVisit) private var visit
    @ViewState private var entered: UInt?

    @ViewBuilder
    func body(content: Content) -> some View {
        if region == .fixed {
            content
        } else {
            let eligible = visit.permitsArrival(at: CACurrentMediaTime())
            let animation = region.animation(active: active && eligible, reduced: reduced, disabled: disabled)
            let settled = entered == visit.sequence || animation == nil
            content
                .animation(entered == visit.sequence ? animation : nil) { surface in
                    surface.offset(y: settled ? 0 : region.offset)
                        .opacity(settled ? 1 : region.opacity)
                }
                .task(id: visit) {
                    guard entered != visit.sequence else { return }
                    guard animation != nil else { entered = visit.sequence; return }
                    // A separate transaction gives the incoming controls their starting frame.
                    // The native table, title bar and outgoing page never take part.
                    try? await Task.sleep(for: .milliseconds(17))
                    guard !Task.isCancelled else { return }
                    entered = visit.sequence
                }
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
    @ViewState private var displayed: Motion.CountSample
    @ViewState private var run: Run?

    private struct Run {
        let timeline: Motion.CountCurve
        let began: CFTimeInterval
    }

    init(_ text: String, target: Double, format: @escaping (Double) -> String) {
        self.text = text
        self.target = target
        self.format = format
        _displayed = ViewState(initialValue: Motion.CountSample(value: target, label: text))
    }

    var body: some View {
        Text(verbatim: text).monospacedDigit().hidden()
            .overlay(alignment: .leading) {
                // Reading the presentation value only inside Canvas keeps per-frame
                // updates out of the surrounding SwiftUI text layout and chart tree.
                Canvas { context, size in
                    guard size.width > 0, size.height > 0 else { return }
                    let value = displayed.value == target ? text : displayed.label
                    let label = context.resolve(Text(verbatim: value).monospacedDigit())
                    let natural = label.measure(in: CGSize(width: 10_000, height: 1_000))
                    let scale = min(1, size.width / max(1, natural.width), size.height / max(1, natural.height))
                    context.scaleBy(x: scale, y: scale)
                    context.draw(label, at: CGPoint(x: 0, y: size.height / (2 * scale)), anchor: .leading)
                }
                .allowsHitTesting(false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: text))
            .onChange(of: target) { _, next in
                let start = displayed.value
                guard start != next, format(start) != text else {
                    run = nil
                    displayed = Motion.CountSample(value: next, label: text)
                    return
                }
                run = Run(timeline: Motion.CountCurve(from: start, to: next), began: CACurrentMediaTime())
            }
            .background {
                if let run {
                    CountDisplayLink { timestamp in
                        // A newer target may already have replaced this animation.
                        guard self.run?.began == run.began else { return false }
                        let elapsed = max(0, timestamp - run.began)
                        guard let frame = run.timeline.frame(at: elapsed, finalText: text, format: format) else {
                            displayed = Motion.CountSample(value: target, label: text)
                            self.run = nil
                            return false
                        }
                        if displayed.label != frame.label { displayed = frame }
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
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.boostCounting) private var boostCounting

    init(_ text: String, value: Double? = nil, counting: ((Double) -> String)? = nil) {
        self.text = text
        self.value = value
        self.counting = counting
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
                    CountUp(text, target: value, format: counting)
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

    @ViewState private var cadence = MotionCadence<Trigger>()
    @ViewState private var started: UInt?
    @ViewState private var start = Date.now
    @ViewState private var running = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var disabled

    var body: some View {
        let visit = cadence.observe(trigger, at: CACurrentMediaTime())
        let play = visit.animated && !reduceMotion && !disabled && !ProcessInfo.processInfo.isLowPowerModeEnabled
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !running || !play)) { context in
            let elapsed: TimeInterval = if !play { .infinity }
                else if started != visit.sequence { 0 }
                else { running ? context.date.timeIntervalSince(start) : .infinity }
            content(elapsed)
        }
        .task(id: visit) {
            guard started != visit.sequence else { return }
            started = visit.sequence
            guard play else { running = false; return }
            start = .now
            running = true
            try? await Task.sleep(for: .seconds(length))
            if !Task.isCancelled { running = false }
        }
        .onDisappear { running = false }
    }
}

/// Lines and areas draw on from left to right, the way Stocks and Health reveal a trend.
struct DrawOn<Trigger: Hashable>: ViewModifier {
    let trigger: Trigger
    @ViewState private var cadence = MotionCadence<Trigger>()
    @ViewState private var drawn: UInt?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var disabled

    func body(content: Content) -> some View {
        let visit = cadence.observe(trigger, at: CACurrentMediaTime())
        let play = visit.animated && !reduceMotion && !disabled && !ProcessInfo.processInfo.isLowPowerModeEnabled
        content
            .mask(alignment: .leading) {
                if play {
                    GeometryReader { geo in
                        Rectangle()
                            .frame(width: drawn == visit.sequence ? geo.size.width : 0)
                            .animation(Motion.chart, value: drawn)
                    }
                    .id(visit.sequence)
                } else {
                    // Replacing only the mask also finishes an in-flight reveal on a rapid reversal.
                    Rectangle()
                }
            }
            .task(id: visit) {
                guard drawn != visit.sequence else { return }
                if play { try? await Task.sleep(for: .milliseconds(17)) }
                guard !Task.isCancelled else { return }
                drawn = visit.sequence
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
