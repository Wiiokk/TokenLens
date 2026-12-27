import SwiftUI

/// Same compact comparison under the dashboard gauge and in the menu bar.
/// Each provider supplies its own validated scenario and expiry policy.
struct QuotaPaceLine: View {
    enum Scenario: Equatable {
        case until(Date)
        case throughReset(Double)

        func label(at now: Date, short: Bool = false) -> String {
            switch self {
            case .until(let end):
                let seconds = end.timeIntervalSince(now)
                guard seconds > 0 else { return short ? tr("即将用尽") : tr("预计接近用尽") }
                guard seconds >= 60 else { return short ? tr("不足 1 分钟") : tr("预计不足 1 分钟") }
                if short { return "≈ " + Fmt.shortDuration(seconds) }
                let duration = Fmt.duration(seconds)
                return tr("约 ") + duration + (duration.hasSuffix(tr("分")) ? tr("钟后用尽") : tr("后用尽"))
            case .throughReset(let remaining):
                let percent = remaining > 0 && remaining < 0.1 ? "<" + Fmt.percent(0.001) :
                    remaining < 100 && remaining > 99.9 ? ">" + Fmt.percent(0.999) :
                    remaining.formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(0...1))) + "%"
                return (short ? "↻ " : tr("重置前预计余 ")) + percent
            }
        }
    }

    private let latest: QuotaPaceComparison?
    private let horizons: QuotaPaceHorizons?
    private let detailHorizons: QuotaPaceHorizons
    private let placement: QuotaPacePlacement
    let scenario: Scenario?
    let now: Date
    let basis: String
    @Environment(\.boostCounting) private var boosted
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewState private var rotation = QuotaPaceRotation()
    @ViewState private var presented: QuotaPacePreview.Snapshot?

    init(comparison: QuotaPaceComparison?, scenario: Scenario?, now: Date, basis: String,
         horizons: QuotaPaceHorizons? = nil, detailHorizons: QuotaPaceHorizons? = nil,
         placement: QuotaPacePlacement = .rotating) {
        latest = comparison
        self.horizons = horizons
        self.detailHorizons = detailHorizons ?? horizons ?? QuotaPaceHorizons()
        self.placement = horizons == nil ? .rotating : placement
        self.scenario = scenario
        self.now = now
        self.basis = basis
    }

    private var input: QuotaPaceRotation.Input {
        .init(fallback: latest, horizons: horizons, boosted: boosted, placement: placement, motion: animated)
    }
    private var isCurrent: Bool {
        rotation.started && rotation.boosted == boosted && rotation.placement == placement
    }
    private var visible: QuotaPaceHorizons {
        if isCurrent { return rotation.displayed }
        return input.eligible(at: now)
    }
    private var showingLong: Bool {
        if isCurrent { return rotation.showingLong }
        return visible.short == nil && visible.long != nil
    }
    private var comparison: QuotaPaceComparison? {
        if isCurrent { return rotation.snapshot(at: now) }
        return showingLong ? visible.long : visible.short
    }
    private var longLabel: Bool {
        horizons == nil ? (comparison?.period ?? 0) > 150 : showingLong
    }
    private var horizon: String { longLabel ? tr("长期") : tr("短期") }
    private var samplingLabel: String {
        switch placement {
        case .rotating: tr("正在积累样本")
        case .shortOnly: tr("正在积累短期样本")
        case .longOnly: tr("正在积累长期样本")
        }
    }

    /// The two halves of an adaptive window may include fractional minutes.
    static func intervalLabel(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded())
        if whole < 60 { return tr("\(whole) 秒") }
        if whole % 60 != 0 { return tr("\(whole / 60) 分 \(whole % 60) 秒") }
        return Fmt.duration(Double(whole))
    }

    private var animated: Bool { !disabled && !reduced && !ProcessInfo.processInfo.isLowPowerModeEnabled }
    private var local: Bool { (comparison ?? latest)?.unit == .tokens }
    private var metric: String { local ? tr("本机 Token 用量") : tr("额度消耗") }
    private var periodLabel: String {
        guard let comparison else { return "" }
        return Self.intervalLabel(comparison.period)
    }

    private var color: Color { Self.tint(for: comparison?.direction) }

    static func tint(for direction: QuotaPaceComparison.Direction?) -> Color {
        switch direction {
        case .faster: Color(light: 0xB92D25, dark: 0xFF9385)
        case .slower: StatusDot.labelColor
        case .steady: Color(light: 0x2364AA, dark: 0x8BC5FF)
        case nil: Color(light: 0x4676A4, dark: 0x94BDE5)
        }
    }

    private var direction: (icon: String, text: String) {
        switch comparison?.direction {
        case .faster: ("arrow.up.right", tr("加快"))
        case .slower: ("arrow.down.right", tr("放缓"))
        case .steady: ("arrow.right", tr("平稳"))
        case nil: ("hourglass", "")
        }
    }

    private var timing: String? {
        guard case .until(let end) = scenario, end > now else { return nil }
        return Fmt.quotaResetText(end)
    }

    private var summary: String {
        var lines = [metric]
        if let comparison {
            lines.append(horizon + tr(" · 近 ") + Self.intervalLabel(2 * comparison.period))
            if let rate = comparison.rateChangeLabel { lines.append(direction.text + " " + rate) }
        }
        if let scenario { lines.append(scenario.label(at: now)) }
        if let timing { lines.append(tr("预计用尽时间 ") + timing) }
        if comparison?.direction == nil { lines.append(samplingLabel + tr("，暂不判断消耗快慢")) }
        if let comparison {
            if comparison.unobservedBins > 0 {
                lines.append(tr("已记录 ") + amount(comparison.previous + comparison.recent))
            } else {
                lines.append(tr("\(direction.text) 前 \(periodLabel) \(amount(comparison.previous))，近 \(periodLabel) \(amount(comparison.recent))"))
            }
        }
        lines.append(basis)
        return lines.joined(separator: "\n")
    }

    var body: some View {
        Button {
            // Pin the click-time data while the pointer inspects the bars.
            // A background scan or a rotating compact label must not move them.
            presented = .init(horizons: detailHorizons.preview(showing: comparison, at: now),
                              scenario: scenario, now: now, basis: basis)
        } label: {
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    if let comparison {
                        QuotaHorizonFlap(long: longLabel, animated: animated)
                        QuotaPaceBars(current: comparison, previous: rotation.scanOrigin,
                                      animated: animated, scanNumber: rotation.scanNumber)
                            .transition(.opacity)
                    }
                    if comparison?.direction == nil { QuotaPaceHourglass().transition(.opacity) }
                }
                .quotaSamplingTransition(active: comparison == nil)
                .fixedSize()
                if comparison?.direction != nil {
                    ViewThatFits(in: .horizontal) {
                        if let change = comparison?.rateChangeLabel {
                            if let timing, let scenario {
                                HStack(spacing: 5) {
                                    trendBadge(change: change)
                                    Text(scenario.label(at: now))
                                    Text("· " + timing).foregroundStyle(.secondary)
                                }.fixedSize()
                            }
                            HStack(spacing: 5) {
                                trendBadge(change: change)
                                if let scenario { Text(scenario.label(at: now)) }
                            }.fixedSize()
                        }
                        HStack(spacing: 4) {
                            trendBadge(change: nil)
                            if let scenario { countdown(scenario) }
                        }
                    }
                    .lineLimit(1).monospacedDigit()
                } else if let scenario {
                    countdown(scenario)
                } else if comparison == nil {
                    Text(samplingLabel).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 10.5, weight: .medium))
            .frame(minHeight: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(summary)
        .accessibilityLabel(metric + tr("趋势"))
        .accessibilityValue(summary)
        .accessibilityHint(tr("查看消耗对比和预计用尽时间"))
        .popover(item: $presented) { QuotaPacePreview(snapshot: $0) }
        .onChange(of: input, initial: true) {
            rotation.receive(input, now: now, at: .now)
        }
        .task(id: rotation.deadline) {
            guard let deadline = rotation.deadline else { return }
            do { try await Task.sleep(until: deadline, tolerance: .milliseconds(60), clock: .continuous) }
            catch { return }
            guard !Task.isCancelled else { return }
            rotation.flush(now: .now, at: .now)
        }
    }

    private func countdown(_ scenario: Scenario) -> some View {
        ViewThatFits(in: .horizontal) {
            if let timing {
                HStack(spacing: 5) {
                    Text(scenario.label(at: now))
                    Text("· " + timing).foregroundStyle(.secondary)
                }.fixedSize()
            }
            Text(scenario.label(at: now)).fixedSize()
            Text(scenario.label(at: now, short: true))
                .font(.system(size: 10, weight: .medium)).fixedSize()
            Image(systemName: "clock").foregroundStyle(.secondary)
        }
        .lineLimit(1).monospacedDigit()
    }

    private func trendBadge(change: String?) -> some View {
        HStack(spacing: 3) {
            Image(systemName: direction.icon)
                .font(.system(size: 9, weight: .heavy))
                .frame(width: 13, height: 13)
                .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                .background(color, in: Circle())
            // Measure the same SwiftUI typography that the card uses. A
            // separate AppKit width could truncate “Steady” at 1x scale.
            ZStack {
                Text(tr("加快"))
                Text(tr("平稳"))
                Text(tr("放缓"))
            }
            .hidden().accessibilityHidden(true)
            .overlay { Text(direction.text).fixedSize() }
            .font(.system(size: 10.5, weight: .semibold))
            .fixedSize()
            if let change {
                Text(change).font(.system(size: 10, weight: .bold)).monospacedDigit()
                    .frame(width: 36, alignment: .trailing)
            }
        }
        .foregroundStyle(color)
        .padding(.leading, 2).padding(.trailing, 5).frame(height: 17)
        .background(color.opacity(0.13), in: Capsule())
        .fixedSize()
        .animation(animated ? .easeInOut(duration: QuotaPaceBars.colorDuration) : nil, value: comparison?.direction)
    }

    private func amount(_ value: Double) -> String {
        if local { return value.formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(0))) + " Token" }
        if value > 0 && value < 0.005 { return tr("<0.01 个百分点") }
        return value.formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(0...2))) + tr(" 个百分点")
    }

}

/// Each bar stretches from a shared foot. The next bar starts rising as the
/// previous one comes down, without changing the measured values or the layout.
struct QuotaPaceBars: View {
    nonisolated static let colorDuration = 0.24
    nonisolated private static let canvasHeight: CGFloat = 18
    nonisolated private static let chartHeight: CGFloat = 12

    struct Cue: Equatable {
        let heights: [CGFloat]
        let quiet: Set<Int>
        let baseline: CGFloat
        let direction: QuotaPaceComparison.Direction?
        let unit: QuotaPaceComparison.Unit
        let period: TimeInterval

        init(_ sample: QuotaPaceComparison, scale: CGFloat) {
            unit = sample.unit
            period = sample.period
            direction = sample.direction
            let raw: [CGFloat] = sample.plotBars.enumerated().map { i, value in
                guard i >= sample.unobservedBins else { return 0 }
                guard value > 0 else { return 1 }
                return max(2, (QuotaPaceBars.chartHeight * sample.plotFraction(value) * scale).rounded() / scale)
            }
            // Soften only one observed zero flanked by two readings. Never
            // fill a missing sample, an edge or a run of inactivity.
            var plot = raw
            var quiet = Set<Int>()
            for i in raw.indices where raw[i] == 1 {
                quiet.insert(i)
                guard i > 0, i + 1 < raw.count, raw[i - 1] > 1, raw[i + 1] > 1 else { continue }
                let half = min(raw[i - 1], raw[i + 1]) * 0.5
                plot[i] = min(6, max(2, (half * scale).rounded() / scale))
            }
            heights = plot
            self.quiet = quiet
            // Center a typical 11 pt column on the label. Reserve room above
            // even the tallest bar and keep the same pixel row across readings.
            baseline = ((QuotaPaceBars.canvasHeight + 11) / 2 * scale).rounded() / scale
        }

        func opacity(at index: Int) -> CGFloat {
            if heights[index] == 0 { return 0 }
            return quiet.contains(index) ? 0.38 : 1
        }
    }

    struct Sweep {
        let old: Cue
        let new: Cue
        let compatible: Bool
        let duration: TimeInterval
        private let starts: [TimeInterval]

        // Start the next rise just before the current crest. Its coloured
        // tail can overlap without making two adjacent peaks compete.
        static let stride: TimeInterval = 0.090
        static let crest: TimeInterval = 0.100
        private static let recoil: TimeInterval = 0.205
        static let settle: TimeInterval = 0.290

        init(from old: Cue, to new: Cue) {
            self.old = old
            self.new = new
            compatible = old.unit == new.unit && old.period == new.period && old.heights.count == new.heights.count

            // Missing bins and faint zero marks carry no energy or delay.
            // They can still fade to their new measured state with a neighbour.
            var active = 0
            var offsets: [TimeInterval] = []
            for i in new.heights.indices {
                offsets.append(Double(active) * Self.stride)
                if new.heights[i] > 0 && !new.quiet.contains(i) { active += 1 }
            }
            let last = Double(max(0, active - 1)) * Self.stride
            starts = offsets.map { min($0, last) }
            duration = last + Self.settle
        }

        // Retint each column at its own crest, never the entire series at once.
        func blend(at index: Int, progress: CGFloat) -> CGFloat {
            guard old.heights.count == new.heights.count else { return 1 }
            let x = min(1, max(0, (progress * duration - starts[index]) / Self.crest))
            return x * x * (3 - 2 * x)
        }

        struct Column: Equatable {
            let height: CGFloat
            let opacity: CGFloat
            var scan: CGFloat = 0
        }

        func column(at i: Int, progress: CGFloat) -> Column {
            let from = old.heights.count == new.heights.count ? old : new
            let start = from.heights[i], end = new.heights[i]
            let t = progress * duration - starts[i]
            if t <= 0 { return Column(height: start, opacity: from.opacity(at: i)) }
            if t >= Self.settle || progress >= 1 { return Column(height: end, opacity: new.opacity(at: i)) }

            func smooth(_ x: CGFloat) -> CGFloat {
                let u = min(1, max(0, x))
                return u * u * (3 - 2 * u)
            }

            // One clock for the reading, crest and colour. The trailing tint
            // overlaps the next rise without lighting up a bar in advance.
            let shrinking = start > end
            let rise = smooth(t / Self.crest)
            let phase = shrinking ? smooth(t / Self.recoil) : rise
            let height = start + (end - start) * phase
            // Dissolve a change of time scale under the moving crest itself.
            let fade = compatible ? 1 : 1 - 0.55 * 4 * phase * (1 - phase)
            let opacity = (from.opacity(at: i) + (new.opacity(at: i) - from.opacity(at: i)) * phase) * fade
            guard end > 0, !new.quiet.contains(i) else { return Column(height: height, opacity: opacity) }

            let scan = rise * (1 - smooth((t - Self.crest) / (Self.settle - Self.crest)))
            let strength: CGFloat = shrinking ? 0.45 : 1
            let headroom = new.baseline - max(start, end)
            let peak = min(4.5, 1.5 + end * 0.34, headroom) * 0.68 * strength
            let dip = min(end * 0.14, peak * 0.22)
            let stretch: CGFloat
            if t < Self.crest {
                stretch = peak * rise
            } else if t < Self.recoil {
                stretch = peak - (peak + dip) * smooth((t - Self.crest) / (Self.recoil - Self.crest))
            } else {
                stretch = -dip * (1 - smooth((t - Self.recoil) / (Self.settle - Self.recoil)))
            }
            return Column(height: height + stretch, opacity: opacity, scan: scan)
        }
    }

    let current: QuotaPaceComparison
    let previous: QuotaPaceComparison?
    let animated: Bool
    let scanNumber: Int
    @Environment(\.displayScale) private var displayScale

    // Animate a monotonically increasing frame number. SwiftUI interpolates
    // from the painted origin, avoiding a target → zero → target flash.
    private struct Scan: View, Animatable {
        let sweep: Sweep
        let target: CGFloat
        let scale: CGFloat
        var animatableData: CGFloat

        var body: some View {
            let progress = min(1, max(0, 1 + animatableData - target))
            QuotaPaceBars.plot(sweep, progress: progress, scale: scale)
        }
    }

    var body: some View {
        let target = Cue(current, scale: displayScale)
        let origin = previous.map { Cue($0, scale: displayScale) } ?? target
        let sweep = Sweep(from: origin, to: target)
        let frame = CGFloat(scanNumber)
        Scan(sweep: sweep, target: frame, scale: displayScale, animatableData: frame)
            // The scan and bar heights share one eased clock. Keep both
            // endpoints moving so the outermost bars don't appear to pause.
            .animation(animated && previous != nil
                       ? .timingCurve(0.32, 0.23, 0.68, 0.77, duration: sweep.duration)
                       : nil, value: scanNumber)
            .frame(width: 47, height: Self.canvasHeight)
            .fixedSize()
            .accessibilityHidden(true)
    }

    private static let historyTint = Color(light: 0x77818B, dark: 0xB3BDC7)
    private static let historyScan = Color(light: 0x94B9D6, dark: 0x76BCE8)

    private static func scanTint(for direction: QuotaPaceComparison.Direction?) -> Color {
        switch direction {
        case .faster: Color(light: 0xFF7151, dark: 0xFF573D)
        case .slower: Color(light: 0x17C787, dark: 0x13F2B0)
        case .steady: Color(light: 0x399EFC, dark: 0x429DFF)
        case nil: historyScan
        }
    }

    static func plot(_ sweep: Sweep, progress: CGFloat, scale: CGFloat) -> some View {
        Canvas { context, size in
            let cue = sweep.new
            let count = cue.heights.count
            guard count > 0 else { return }
            let pitch = (size.width + 1) / CGFloat(count)
            let width = min(5, ((pitch - 1) * scale).rounded(.down) / scale)
            let recentTint = QuotaPaceLine.tint(for: cue.direction)
            let priorTint = QuotaPaceLine.tint(for: sweep.old.direction)
            for i in cue.heights.indices {
                let column = sweep.column(at: i, progress: progress)
                guard column.height > 0, column.opacity > 0 else { continue }
                let history = i < count / 2
                let mix = sweep.blend(at: i, progress: progress)
                let tint = history ? historyTint : mix == 1 ? recentTint : priorTint.mix(with: recentTint, by: mix)
                let x = ((CGFloat(i) * pitch + (pitch - 1 - width) / 2) * scale).rounded() / scale
                let rect = CGRect(x: x, y: cue.baseline - column.height, width: width, height: column.height)
                let path = Path(roundedRect: rect, cornerRadius: min(column.height, width) / 2)
                let alpha = column.opacity
                guard column.scan > 0 else {
                    context.fill(path, with: .color(tint.opacity(alpha)))
                    continue
                }
                // Shade the existing shape once. A second fill would make
                // the antialiased edges brighter as the scan passes.
                let accent = history ? historyScan : scanTint(for: cue.direction)
                let focus = tint.mix(with: accent, by: column.scan)
                let gradient = Gradient(colors: [focus.opacity(alpha), tint.opacity(alpha)])
                context.fill(path, with: .linearGradient(gradient,
                    startPoint: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.3),
                    endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
            }
        }
    }
}

/// Two symbol layers cross-fade as the sand falls. Turning the filled base
/// back up starts the next cycle without resetting the image between frames.
struct QuotaPaceHourglass: View {
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewState private var bottomFull = false
    @ViewState private var inverted = false

    var body: some View {
        let animate = !disabled && !reduced && !ProcessInfo.processInfo.isLowPowerModeEnabled
        ZStack {
            Image(systemName: "hourglass.tophalf.filled").opacity(bottomFull ? 0 : 1)
            Image(systemName: "hourglass.bottomhalf.filled").opacity(bottomFull ? 1 : 0)
            Circle().frame(width: 1.5, height: 1.5).offset(y: bottomFull ? 2 : -2)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .rotationEffect(.degrees(inverted ? 180 : 0))
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
        // No display link or refresh of the enclosing chart. The two short
        // animations only run while the indeterminate indicator is mounted.
        .task(id: animate) {
            guard animate else { return }
            do {
                try await Task.sleep(for: .milliseconds(330))
                while !Task.isCancelled {
                    withAnimation(.easeInOut(duration: 0.82)) { bottomFull = !inverted }
                    try await Task.sleep(for: .milliseconds(1150))
                    withAnimation(.smooth(duration: 0.52, extraBounce: 0.07)) { inverted.toggle() }
                    try await Task.sleep(for: .milliseconds(930))
                }
            } catch { return }
        }
    }
}
