import SwiftUI

/// The app's motion: real springs and short staggers, played once when content changes and then fully idle.
enum Motion {
    static let navigation = Animation.timingCurve(0.20, 0.76, 0.25, 1, duration: 0.20)
    static let number = Animation.easeOut(duration: 0.28)
    static let chart = Animation.timingCurve(0.22, 0.75, 0.2, 1, duration: 0.60)
    static let settle = Animation.spring(response: 0.55, dampingFraction: 0.84)
    static let hover = Animation.spring(response: 0.25, dampingFraction: 0.9)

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

extension EnvironmentValues {
    /// Set when rendering to an image, where nothing will ever animate in.
    var motionDisabled: Bool {
        get { self[MotionDisabledKey.self] }
        set { self[MotionDisabledKey.self] = newValue }
    }
}

/// Keep the transition's owner alive while replacing its page. The old table can be released immediately.
struct NavigationSurface<Selection: Hashable, Content: View>: View {
    let selection: Selection
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled

    var body: some View {
        ZStack(alignment: .topLeading) {
            content().id(selection)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 4)), removal: .identity))
        }
        .animation(reduced || disabled ? nil : Motion.navigation, value: selection)
    }
}

/// Native digit replacement stays local to this label, including on a background ledger refresh.
struct RollingNumber: View {
    let text: String
    let value: Double?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled

    init(_ text: String, value: Double? = nil) { self.text = text; self.value = value }

    private var transition: ContentTransition {
        guard !reduced, !disabled else { return .identity }
        if let value, value.isFinite { return .numericText(value: value) }
        return text.contains(where: \.isNumber) ? .numericText() : .identity
    }

    var body: some View {
        Text(verbatim: text)
            .monospacedDigit()
            .contentTransition(transition)
            .animation(reduced || disabled ? nil : Motion.number, value: text)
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
