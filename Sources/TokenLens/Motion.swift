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
            let sample = target + (start - target) * Self.remaining(at: t)
            return min(max(start, target), max(min(start, target), sample))
        }

        /// Remaining share of the distance along the Boost count at normalized time.
        fileprivate static func remaining(at t: Double) -> Double {
            (1 - t) * (1 - t) * exp(-3.2 * t)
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

    /// A percentage can have only a few distinct visible values. Schedule those changes
    /// directly so the display sleeps between digits, including on a high-refresh screen.
    struct QuotaCount {
        struct Step: Equatable {
            let after: TimeInterval
            let value: Double
        }
        let steps: [Step]

        init(from start: Double, to target: Double, fractionDigits: Int) {
            guard start.isFinite, target.isFinite, (0...100).contains(start), (0...100).contains(target) else {
                steps = []
                return
            }
            let scale = [1, 10, 100][min(2, max(0, fractionDigits))]
            let a = Int((start * Double(scale)).rounded())
            let b = Int((target * Double(scale)).rounded())
            let distance = abs(b - a)
            guard distance > 0 else { steps = []; return }

            // A single hundredth has one real change. Larger corrections keep a bounded
            // number of samples on the same curve, while ordinary small deltas visit every digit.
            let count = min(24, distance)
            let duration = min(1.15, 0.18 + 0.24 * log2(Double(distance)))
            let direction = b > a ? 1 : -1
            steps = (1...count).map { index in
                let units = (distance * index + count - 1) / count
                let progress = Double(units) / Double(distance)
                let time = index == count ? 1 : Self.normalizedTime(at: progress)
                return Step(after: duration * time, value: Double(a + direction * units) / Double(scale))
            }
        }

        private static func normalizedTime(at progress: Double) -> Double {
            // Mix the existing fast-start Boost curve with a linear component so the
            // last few hundredths remain legible. Invert it just once per visible step.
            var lo = 0.0, hi = 1.0
            for _ in 0..<14 {
                let t = (lo + hi) / 2
                let covered = 0.60 * t + 0.40 * (1 - CountCurve.remaining(at: t))
                if covered < progress { lo = t } else { hi = t }
            }
            return hi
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

/// A held selection or ledger refresh reuses the current decision. Each actual change
/// extends the quiet window, so a burst stops immediately and never schedules a replay.
struct MotionVisit: Equatable {
    static let quietPeriod = 0.65
    static let rapidInputInterval = 0.24
    static let pageEntranceDuration = 0.18
    static let pageTravel: CGFloat = 26
    static let initial = Self(sequence: 0, animated: false, changedAt: 0)
    let sequence: UInt
    let animated: Bool
    let changedAt: TimeInterval
}

final class MotionCadence<Value: Equatable> {
    private var current: Value?
    private var previous: Value?
    private var visit = MotionVisit.initial

    init() {}
    init(initial: Value) { current = .some(initial) }

    func observe(_ value: Value, at now: TimeInterval, distinctRoutes: Bool = false) -> MotionVisit {
        if let current, current == value { return visit }
        let firstSelection = current == nil
        let reversal = previous == .some(value)
        previous = current
        current = .some(value)
        if firstSelection { return visit }
        // A new destination can animate sooner than a reversal.
        // During a burst the renderer only needs the most recent destination.
        let interval = distinctRoutes && !reversal ? MotionVisit.rapidInputInterval : MotionVisit.quietPeriod
        let play = visit.sequence == 0 || now >= visit.changedAt + interval
        visit = MotionVisit(sequence: visit.sequence &+ 1, animated: play, changedAt: now)
        return visit
    }
}

/// The first click uses the system animation. Later clicks delivered by the
/// same native control before it settles commit the value in a quiet transaction.
@MainActor
final class SelectionMotion {
    private var lastActivation = -Double.infinity

    func perform(at now: TimeInterval = ProcessInfo.processInfo.systemUptime, _ action: () -> Void) {
        let quick = now - lastActivation < MotionVisit.rapidInputInterval
        lastActivation = now
        if quick {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction, action)
        } else {
            action()
        }
    }
}

private struct DocumentEntranceKey: EnvironmentKey {
    static let defaultValue: UInt? = nil
}

private struct PageVisitKey: EnvironmentKey {
    static let defaultValue = MotionVisit.initial
}

extension EnvironmentValues {
    var documentEntrance: UInt? {
        get { self[DocumentEntranceKey.self] }
        set { self[DocumentEntranceKey.self] = newValue }
    }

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

/// A visit waits for its first content. Once interrupted, it stays at rest even if
/// data or motion preferences change before the original animation would finish.
final class NavigationPresentation {
    private enum Phase { case waiting, presenting, settled }
    private var sequence: UInt?
    private var phase = Phase.waiting

    func entrance(for visit: MotionVisit, ready: Bool, enabled: Bool) -> UInt? {
        if sequence != visit.sequence {
            sequence = visit.sequence
            phase = .waiting
        }
        if !enabled || !visit.animated || (phase == .presenting && !ready) {
            phase = .settled
        } else if ready && phase == .waiting {
            phase = .presenting
        }
        return phase == .presenting ? visit.sequence : nil
    }
}

/// Animate only the incoming page's translation. A stopped visit ignores any
/// remaining interpolated distance immediately, including on AppKit-backed views.
struct PageEntranceOffset: GeometryEffect {
    var remaining: CGFloat
    let enabled: Bool

    var animatableData: CGFloat {
        get { remaining }
        set { remaining = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: enabled ? MotionVisit.pageTravel * remaining : 0, y: 0))
    }
}

/// The window split already allocated the page's viewport. Answer its sizing
/// probes without asking every control for ideal, minimum and maximum widths.
private struct DocumentViewport: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let available = ProposedViewSize(bounds.size)
        for page in subviews {
            let size = page.sizeThatFits(available)
            // Center a loading indicator. Preserve the first column of an oversized table.
            let origin = CGPoint(x: bounds.minX + max(0, bounds.width - size.width) / 2,
                                 y: bounds.minY + max(0, bounds.height - size.height) / 2)
            page.place(at: origin, anchor: .topLeading, proposal: available)
        }
    }
}

/// The animator belongs to the persistent viewport. Replacing its child or completing
/// an asynchronous load never starts a second entrance or retains the outgoing page.
struct NavigationSurface<Selection: Hashable, Content: View>: View {
    let selection: Selection
    var visit: MotionVisit? = nil
    var ready = true
    var fillsViewport = false
    var nativeEntrance = false
    @ViewBuilder var content: () -> Content
    @ViewState private var local = MotionCadence<Selection>()
    @ViewState private var presentation = NavigationPresentation()
    @ViewState private var started: UInt = 0
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled

    var body: some View {
        let route = visit ?? local.observe(selection, at: CACurrentMediaTime(), distinctRoutes: true)
        let enabled = !disabled && !reduced && !ProcessInfo.processInfo.isLowPowerModeEnabled
        let entrance = presentation.entrance(for: route, ready: ready, enabled: enabled)
        let localEntrance = nativeEntrance ? nil : entrance
        let play = localEntrance != nil
        let awaitingLayout = started != route.sequence
        Group {
            if fillsViewport {
                DocumentViewport { content().transition(.identity) }
            } else {
                ZStack { content().transition(.identity) }
            }
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.documentEntrance, nativeEntrance ? entrance : nil)
            .modifier(PageEntranceOffset(remaining: awaitingLayout ? 1 : 0, enabled: play))
            .clipped()
            .task(id: localEntrance) {
                guard !Task.isCancelled else { return }
                guard let entrance = localEntrance else {
                    if started != 0 { started = 0 }
                    return
                }
                guard started != entrance else { return }
                // Mount native content at its final size before the first animated frame.
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: MotionVisit.pageEntranceDuration)) { started = entrance }
            }
            .transaction(value: selection) { $0.animation = nil }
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
            .onDisappear {
                if run != nil {
                    run = nil
                    displayed = Motion.CountSample(value: target, label: text)
                }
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

/// Reuses the caller's digit layout. A new measurement cancels the previous schedule
/// and starts at the last value actually painted, in either direction.
struct BoostQuotaCounter<Content: View>: View {
    let value: Double
    let fractionDigits: Int
    @ViewBuilder let content: (Double) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled
    @ViewState private var displayed: Double
    @ViewState private var precision: Int

    init(value: Double, fractionDigits: Int, @ViewBuilder content: @escaping (Double) -> Content) {
        self.value = value
        self.fractionDigits = fractionDigits
        self.content = content
        _displayed = ViewState(initialValue: value)
        _precision = ViewState(initialValue: fractionDigits)
    }

    private struct Target: Equatable {
        let value: Double
        let digits: Int
        let staticText: Bool
    }

    var body: some View {
        let target = Target(value: value, digits: fractionDigits,
                            staticText: reduced || disabled || ProcessInfo.processInfo.isLowPowerModeEnabled)
        return content(target.staticText || precision != target.digits ? target.value : displayed)
            .task(id: target) {
                guard !target.staticText, precision == target.digits else {
                    precision = target.digits
                    displayed = target.value
                    return
                }
                let steps = Motion.QuotaCount(from: displayed, to: target.value, fractionDigits: target.digits).steps
                let clock = ContinuousClock()
                let began = clock.now
                var index = 0
                while index < steps.count {
                    do { try await clock.sleep(until: began + .seconds(steps[index].after), tolerance: .milliseconds(2)) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    // Coalesce overdue changes after window occlusion or a busy main thread.
                    let now = clock.now
                    while index + 1 < steps.count, began + .seconds(steps[index + 1].after) <= now { index += 1 }
                    displayed = steps[index].value
                    index += 1
                }
            }
            .onDisappear { displayed = value }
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
        .onChange(of: play) { _, allowed in
            // Occlusion during a reveal settles it. Reopening the same page
            // must not flash a partial or empty chart before the timer expires.
            if !allowed { running = false }
        }
        .task(id: visit) {
            guard !Task.isCancelled, started != visit.sequence else { return }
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
