import SwiftUI

/// The app's motion: real springs and short staggers, played once when content changes and then fully idle.
enum Motion {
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
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !running || disabled)) { context in
            content(elapsed(at: context.date))
        }
        .task(id: trigger) {
            guard !reduceMotion, !disabled else { armed = trigger; return }
            armed = trigger
            start = .now
            running = true
            try? await Task.sleep(for: .seconds(length))
            if !Task.isCancelled { running = false }
        }
    }

    private func elapsed(at date: Date) -> Double {
        if reduceMotion || disabled { return .infinity }
        // The new data is already here but the clock hasn't restarted: hold at the start, don't flash the end.
        if armed != trigger { return 0 }
        return running ? date.timeIntervalSince(start) : .infinity
    }
}

/// Lines and areas draw on from left to right, the way Stocks and Health reveal a trend.
struct DrawOn<Trigger: Hashable>: ViewModifier {
    let trigger: Trigger
    @ViewState private var progress = 0.0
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
                progress = 0
                withAnimation(.timingCurve(0.22, 0.75, 0.2, 1, duration: 0.95)) { progress = 1 }
            }
    }
}

extension View {
    func drawOn<T: Hashable>(trigger: T) -> some View { modifier(DrawOn(trigger: trigger)) }
}

/// A horizontal bar that springs out from zero when it appears and glides to new values.
struct GrowBar: View {
    let fraction: Double
    let color: Color
    var track: Color?
    var cornerRadius: CGFloat = 2
    var minimum: CGFloat = 2
    @ViewState private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var disabled

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: cornerRadius).fill(track ?? color.opacity(0.15))
                RoundedRectangle(cornerRadius: cornerRadius).fill(color)
                    .frame(width: shown || reduceMotion || disabled
                           ? max(minimum, geo.size.width * min(1, max(0, fraction))) : minimum)
                    .animation(Motion.settle, value: fraction)
            }
        }
        .onAppear { withAnimation(Motion.settle.delay(0.08)) { shown = true } }
    }
}
