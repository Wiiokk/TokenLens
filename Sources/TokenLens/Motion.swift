import SwiftUI

/// The app's motion: real springs and short staggers, played once when content changes and then fully idle.
enum Motion {
    static let number = Animation.easeOut(duration: 0.28)
    static let chart = Animation.timingCurve(0.22, 0.75, 0.2, 1, duration: 0.60)
    static let settle = Animation.spring(response: 0.55, dampingFraction: 0.84)
    static let hover = Animation.spring(response: 0.25, dampingFraction: 0.9)

    /// An interrupted entrance settles immediately instead of kicking the next page back down.
    static func pageFrames(from position: CGFloat, enabled: Bool) -> some Keyframes<CGFloat> {
        KeyframeTrack {
            if enabled && position == 0 {
                MoveKeyframe(CGFloat(1))
                LinearKeyframe(CGFloat(0), duration: 0.20, timingCurve: .easeOut)
            } else {
                MoveKeyframe(CGFloat(0))
            }
        }
    }

    /// Retarget from the last number actually painted, even during a burst.
    static func countFrames(from current: Double, to target: Double) -> some Keyframes<Double> {
        KeyframeTrack {
            if current != target && (target - current).isFinite {
                LinearKeyframe(target, duration: 0.65, timingCurve: .easeOut)
            } else {
                MoveKeyframe(target)
            }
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

/// Apply the presentation transform only to the incoming content. The toolbar and the
/// split view retain their fixed frames. SwiftUI calls just the lightweight proxy closure per frame.
struct PageEntrance: ViewModifier {
    let page: Page
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.appearsActive) private var active

    func body(content: Content) -> some View {
        let enabled = active && !disabled && !reduced
        let distance = page.entranceOffset
        content.keyframeAnimator(initialValue: CGFloat.zero, trigger: page) { body, position in
            let fraction = enabled ? position : 0
            // Request rows have their own entrance. Other anchored screens can soften
            // into place without moving their hit targets or lighting up the title bar.
            body.offset(y: distance * fraction)
                .opacity(1 - (distance == 0 && page != .requests ? 0.16 : 0) * fraction)
        } keyframes: { position in
            Motion.pageFrames(from: position, enabled: enabled && page != .requests)
        }
    }
}

/// The final text reserves the label width so a changing number never lays out the
/// neighboring cards frame by frame. Sample the curve only during a live transition.
private struct CountUp: View {
    let text: String
    let target: Double
    let format: (Double) -> String
    @ViewState private var displayed: Double

    init(_ text: String, target: Double, format: @escaping (Double) -> String) {
        self.text = text
        self.target = target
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
                    let scale = min(1, size.width / max(1, natural.width), size.height / max(1, natural.height))
                    context.scaleBy(x: scale, y: scale)
                    context.draw(label, at: CGPoint(x: 0, y: size.height / (2 * scale)), anchor: .leading)
                }
                .allowsHitTesting(false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: text))
            .task(id: target) {
                guard displayed != target else { return }
                guard format(displayed) != text else { displayed = target; return }
                let start = displayed
                let timeline = KeyframeTimeline(initialValue: start) {
                    Motion.countFrames(from: start, to: target)
                }
                // Numeric readouts do not need a 120 Hz layout pass. Sleep until the
                // next sample, skipping missed frames and stopping on cancellation.
                let began = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled {
                    let elapsed = ProcessInfo.processInfo.systemUptime - began
                    if elapsed >= timeline.duration { displayed = target; return }
                    displayed = timeline.value(time: elapsed)
                    do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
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
