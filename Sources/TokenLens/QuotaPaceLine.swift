import SwiftUI

/// Only the small histogram and its direction share a cadence. New receipts
/// replace the pending sample without pushing back the next display deadline.
struct QuotaPaceCadence {
    typealias Instant = ContinuousClock.Instant
    private(set) var boosted = false
    private(set) var started = false
    private(set) var displayed: QuotaPaceComparison?
    private(set) var previous: QuotaPaceComparison?
    private var pending: QuotaPaceComparison?
    private var next: Instant?
    private var expiry: Instant?
    // A one-minute comparison can expire after just 30 s. Fresh readings
    // from the same series keep its last *frame* until the next refresh,
    // without changing the timestamp, the reported totals or the ETA.
    private var supportedThrough: Date? {
        guard let displayed else { return nil }
        guard displayed.unit == .quota, displayed.direction != nil,
              let pending, pending.unit == .quota, pending.direction != nil,
              pending.period == displayed.period, pending.observed > displayed.observed else {
            return displayed.validUntil
        }
        return pending.validUntil
    }

    func snapshot(at now: Date) -> QuotaPaceComparison? {
        guard let displayed, displayed.observed <= now, let supportedThrough, now < supportedThrough else { return nil }
        return displayed
    }

    var deadline: Instant? {
        guard pending != nil, let next else { return expiry }
        return min(expiry ?? next, next)
    }

    /// Normal mode needs two complete halves covering at least one minute.
    /// Boost may show partial bars but never invents a direction or an ETA.
    static func eligible(_ sample: QuotaPaceComparison?, now: Date, boosted: Bool) -> QuotaPaceComparison? {
        guard let sample, sample.current(at: now) else { return nil }
        guard boosted || (sample.direction != nil && sample.period >= 30 && sample.unobservedBins == 0) else { return nil }
        return sample
    }

    mutating func receive(_ sample: QuotaPaceComparison?, now: Date, at tick: Instant, boosted: Bool = false) {
        if self.boosted != boosted || sample == nil { self = Self() }
        started = true
        self.boosted = boosted
        let ready = Self.eligible(sample, now: now, boosted: boosted)
        if let next, tick < next {
            let continuous = snapshot(at: now) != nil
            pending = ready == displayed ? nil : ready
            if continuous, let supportedThrough, supportedThrough > now {
                expiry = tick.advanced(by: .seconds(supportedThrough.timeIntervalSince(now)))
            } else {
                clearChart()
            }
        } else if let ready {
            publish(ready, now: now, at: tick)
        } else {
            pending = nil
            clearChart()
        }
    }

    mutating func flush(now: Date, at tick: Instant) {
        if let next, tick >= next, let incoming = pending {
            pending = nil
            if incoming.current(at: now) {
                publish(incoming, now: now, at: tick)
                return
            }
        }
        // A short measured series can expire before the next minute. Return
        // to the hourglass without publishing a queued reading ahead of time.
        if let expiry, tick >= expiry { clearChart() }
    }

    private mutating func clearChart() {
        displayed = nil
        previous = nil
        expiry = nil
    }

    private mutating func publish(_ sample: QuotaPaceComparison, now: Date, at tick: Instant) {
        // A 60 s reading often expires exactly as the next one arrives. Its
        // last frame may start the sweep, but never participates in the fit.
        let continuous = expiry.map { tick <= $0.advanced(by: .milliseconds(250)) } ?? false
        previous = continuous ? displayed : nil
        displayed = sample
        pending = nil
        next = tick.advanced(by: .seconds(boosted ? 5 : 60))
        expiry = tick.advanced(by: .seconds(sample.validUntil.timeIntervalSince(now)))
    }
}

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
    private let placement: QuotaPacePlacement
    let scenario: Scenario?
    let now: Date
    let basis: String
    @Environment(\.boostCounting) private var boosted
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewState private var rotation = QuotaPaceRotation()
    @ViewState private var presented = false

    init(comparison: QuotaPaceComparison?, scenario: Scenario?, now: Date, basis: String,
         horizons: QuotaPaceHorizons? = nil, placement: QuotaPacePlacement = .rotating) {
        latest = comparison
        self.horizons = horizons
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
        if isCurrent { return rotation.active.snapshot(at: now) }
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

    fileprivate static func tint(for direction: QuotaPaceComparison.Direction?) -> Color {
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
        Button { presented.toggle() } label: {
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    if comparison != nil {
                        QuotaHorizonFlap(long: longLabel, animated: animated)
                        // Keep both frames mounted so only the plot dissolves.
                        // The label, rate badge and ETA keep their positions.
                        ZStack {
                            if let short = visible.short {
                                QuotaPaceBars(current: short, previous: rotation.scanOrigin,
                                              animated: animated, visible: !showingLong,
                                              scanNumber: rotation.scanNumber, delayScan: rotation.scanAfterFlip)
                                    .opacity(showingLong ? 0 : 1)
                            }
                            if let long = visible.long {
                                QuotaPaceBars(current: long, previous: rotation.scanOrigin,
                                              animated: animated, visible: showingLong,
                                              scanNumber: rotation.scanNumber, delayScan: rotation.scanAfterFlip)
                                    .opacity(showingLong ? 1 : 0)
                            }
                        }
                        .animation(animated ? .easeInOut(duration: QuotaPaceBars.fadeDuration) : nil, value: showingLong)
                        .transition(.opacity)
                    }
                    ZStack {
                        if comparison?.direction == nil {
                            QuotaPaceHourglass().transition(.opacity)
                        } else {
                            badge.id(comparison?.direction).transition(.opacity)
                        }
                    }
                    .frame(width: comparison == nil ? nil : Self.badgeWidth)
                    .animation(animated ? .easeInOut(duration: QuotaPaceBars.colorDuration) : nil, value: comparison?.direction)
                }
                .quotaSamplingTransition(active: comparison == nil)
                .fixedSize()
                if let scenario {
                    ViewThatFits(in: .horizontal) {
                        if let timing {
                            HStack(spacing: 5) {
                                Text(scenario.label(at: now))
                                Text("· " + timing).foregroundStyle(.secondary)
                            }.fixedSize()
                        }
                        Text(scenario.label(at: now)).fixedSize()
                        Text(scenario.label(at: now, short: true))
                            .font(.system(size: 10, weight: .medium))
                            .fixedSize()
                        Image(systemName: "clock").foregroundStyle(.secondary)
                    }
                    .lineLimit(1).monospacedDigit()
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
        .popover(isPresented: $presented) { details }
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

    // Reserve the widest translation once so direction changes never shift the ETA.
    private static let badgeWidth: CGFloat = {
        let font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        let widths = [tr("加快"), tr("平稳"), tr("放缓")].map { ($0 as NSString).size(withAttributes: [.font: font]).width }
        return max(42, ceil(widths.max() ?? 0) + 22)
    }()

    private var badge: some View {
        HStack(spacing: 2) {
            Image(systemName: direction.icon).font(.system(size: 9, weight: .bold)).frame(width: 10)
            Text(direction.text).font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 5).frame(height: 17)
        .background(color.opacity(0.11), in: Capsule())
        .fixedSize()
    }

    private func amount(_ value: Double) -> String {
        if local { return value.formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(0))) + " Token" }
        if value > 0 && value < 0.005 { return tr("<0.01 个百分点") }
        return value.formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(0...2))) + tr(" 个百分点")
    }

    private func delta(_ comparison: QuotaPaceComparison) -> String {
        let change = comparison.recent - comparison.previous
        if abs(change) < 1e-7 { return tr("两段消耗相同") }
        return (change > 0 ? tr("多用 ") : tr("少用 ")) + amount(abs(change))
    }

    var details: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(metric).font(.headline)
                Spacer()
                if comparison?.direction != nil { badge }
            }
            if comparison?.direction == nil && (comparison?.unobservedBins ?? 0) == 0 {
                Text(tr("正在积累样本，暂不判断消耗快慢。")).foregroundStyle(.secondary)
            }
            if let comparison {
                Text(horizon + tr(" · 近 ") + Self.intervalLabel(2 * comparison.period))
                    .font(.system(size: 12, weight: .semibold))
                let maximum = max(comparison.previous, comparison.recent)
                if local {
                    Text(tr("小图统计已确认的本机 Token。额度预测单独使用账户读数。"))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else if comparison.interpolatedBars != nil {
                    Text(tr("读数较疏，柱高按相邻读数间的平均消耗绘制。"))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if comparison.unobservedBins > 0 {
                    Text(tr("已记录 ") + amount(comparison.previous + comparison.recent)).monospacedDigit()
                    Text(tr("正在积累两段完整记录。")).foregroundStyle(.secondary)
                } else {
                    periodRow(tr("前 ") + periodLabel, comparison.previous, maximum, .secondary)
                    periodRow(tr("近 ") + periodLabel, comparison.recent, maximum, color)
                }
                HStack {
                    Text(tr("截至 ") + comparison.observed.formatted(.dateTime.hour().minute().second()))
                    Spacer()
                    if comparison.unobservedBins == 0 { Text(delta(comparison)).monospacedDigit() }
                }.foregroundStyle(.secondary)
                Divider()
            }
            if let scenario {
                Text(scenario.label(at: now)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
            }
            if let timing { Text(tr("预计用尽时间 ") + timing).monospacedDigit() }
            if !basis.isEmpty {
                Text(basis).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 11))
        .frame(width: 246, alignment: .leading)
        .padding(14)
    }

    private func periodRow(_ label: String, _ points: Double, _ maximum: Double, _ tint: Color) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text(amount(points)).monospacedDigit()
            }
            MeterBar(fraction: maximum > 0 ? points / maximum : 0, color: tint, height: 4)
                .accessibilityHidden(true)
        }
    }
}

/// Each bar stretches from a shared foot. The next bar starts rising as the
/// previous one comes down, without changing the measured values or the layout.
struct QuotaPaceBars: View {
    nonisolated static let colorDuration = 0.24
    nonisolated static let fadeDuration = 0.80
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

        struct Column: Equatable {
            let height: CGFloat
            let opacity: CGFloat
            var scan: CGFloat = 0
        }

        func column(at i: Int, progress: CGFloat) -> Column {
            let from = compatible ? old : new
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
            let opacity = from.opacity(at: i) + (new.opacity(at: i) - from.opacity(at: i)) * phase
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
    let visible: Bool
    let scanNumber: Int
    let delayScan: Bool
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let target = Cue(current, scale: displayScale)
        let origin = previous.map { Cue($0, scale: displayScale) } ?? target
        let sweep = Sweep(from: delayScan ? target : origin, to: target)
        return Group {
            if animated {
                KeyframeAnimator(initialValue: CGFloat(1), trigger: scanNumber) { progress in
                    Self.plot(sweep, progress: visible ? progress : 1, scale: displayScale)
                } keyframes: { _ in
                    KeyframeTrack(\CGFloat.self) {
                        if visible {
                            if delayScan {
                                MoveKeyframe(CGFloat.zero)
                                LinearKeyframe(0, duration: QuotaHorizonFlap.duration)
                            } else {
                                MoveKeyframe(CGFloat.zero)
                            }
                            LinearKeyframe(1, duration: sweep.duration + (sweep.compatible ? 0 : Self.fadeDuration))
                        } else {
                            MoveKeyframe(CGFloat(1))
                        }
                    }
                }
            } else {
                Self.plot(sweep, progress: 1, scale: displayScale)
            }
        }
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

    static func plot(_ sweep: Sweep, progress timeline: CGFloat, scale: CGFloat) -> some View {
        // A new scale fades in first so its leading bars get a full scan too.
        let delay = sweep.compatible ? 0 : Self.fadeDuration
        let elapsed = timeline * (sweep.duration + delay)
        let blend = delay > 0 ? min(1, elapsed / delay) : 1
        let progress = timeline == 1 ? 1 : max(0, (elapsed - delay) / sweep.duration)
        return Canvas { context, size in
            func draw(_ cue: Cue, opacity: CGFloat) {
                let count = cue.heights.count
                guard count > 0, opacity > 0 else { return }
                let pitch = (size.width + 1) / CGFloat(count)
                let width = min(5, ((pitch - 1) * scale).rounded(.down) / scale)
                var recentTint = QuotaPaceLine.tint(for: cue.direction)
                if sweep.compatible && sweep.old.direction != cue.direction {
                    let t = min(1, progress * sweep.duration / Self.colorDuration)
                    recentTint = QuotaPaceLine.tint(for: sweep.old.direction).mix(with: recentTint, by: t * t * (3 - 2 * t))
                }
                for i in cue.heights.indices {
                    let column = blend == 1
                        ? sweep.column(at: i, progress: progress)
                        : Sweep.Column(height: cue.heights[i], opacity: cue.opacity(at: i))
                    guard column.height > 0, column.opacity > 0 else { continue }
                    let history = i < count / 2
                    let tint = history ? historyTint : recentTint
                    let x = ((CGFloat(i) * pitch + (pitch - 1 - width) / 2) * scale).rounded() / scale
                    let rect = CGRect(x: x, y: cue.baseline - column.height, width: width, height: column.height)
                    let path = Path(roundedRect: rect, cornerRadius: min(column.height, width) / 2)
                    let alpha = column.opacity * opacity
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
            // A different unit or interval has no meaningful per-column delta.
            if blend < 1 { draw(sweep.old, opacity: 1 - blend) }
            draw(sweep.new, opacity: blend)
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
