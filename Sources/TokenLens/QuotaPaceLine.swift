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
                guard seconds > 0 else { return "预计接近用尽" }
                guard seconds >= 60 else { return short ? "不足 1 分钟" : "预计不足 1 分钟" }
                if short { return "约剩 " + Fmt.shortDuration(seconds) }
                let duration = Fmt.duration(seconds)
                return "约 " + duration + (duration.hasSuffix("分") ? "钟后用尽" : "后用尽")
            case .throughReset(let remaining):
                let percent = remaining > 0 && remaining < 0.1 ? "<0.1%" :
                    remaining < 100 && remaining > 99.9 ? ">99.9%" :
                    remaining.formatted(.number.precision(.fractionLength(0...1))) + "%"
                return (short ? "重置余 " : "重置前预计余 ") + percent
            }
        }
    }

    let comparison: QuotaPaceComparison?
    let scenario: Scenario
    let now: Date
    let basis: String
    @Environment(\.displayScale) private var displayScale
    @ViewState private var presented = false

    private var color: Color {
        switch comparison?.direction {
        case .faster: Color(light: 0xB92D25, dark: 0xFF9385)
        case .slower: StatusDot.labelColor
        case .steady: Color(light: 0x2364AA, dark: 0x8BC5FF)
        case nil: Color(light: 0x4676A4, dark: 0x94BDE5)
        }
    }

    private var direction: (icon: String, text: String) {
        switch comparison?.direction {
        case .faster: ("arrow.up.right", "加快")
        case .slower: ("arrow.down.right", "放缓")
        case .steady: ("arrow.right", "相近")
        case nil: ("hourglass", "")
        }
    }

    private var timing: String? {
        guard case .until(let end) = scenario, end > now else { return nil }
        return Fmt.quotaResetText(end)
    }

    private var summary: String {
        var lines = [scenario.label(at: now)]
        if let timing { lines.append("预计用尽时间 " + timing) }
        if comparison?.direction == nil { lines.append("正在积累样本，暂不判断消耗快慢") }
        if let comparison {
            let period = Fmt.duration(comparison.period)
            let label = comparison.direction == nil ? "实测消耗" : "消耗" + direction.text
            lines.append("\(label) · 前 \(period) \(amount(comparison.previous))，近 \(period) \(amount(comparison.recent))")
        }
        lines.append(basis)
        return lines.joined(separator: "\n")
    }

    var body: some View {
        Button { presented.toggle() } label: {
            HStack(spacing: 5) {
                if let comparison { comparisonMark(comparison) }
                ZStack {
                    if comparison?.direction == nil {
                        QuotaPaceHourglass().transition(.opacity)
                    } else {
                        badge.transition(.opacity)
                    }
                }
                .quotaSamplingTransition(active: comparison?.direction == nil)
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
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                .monospacedDigit()
            }
            .font(.system(size: 10.5, weight: .medium))
            .frame(minHeight: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(summary)
        .accessibilityLabel("额度消耗速度")
        .accessibilityValue(summary)
        .accessibilityHint("查看消耗对比和预计用尽时间")
        .popover(isPresented: $presented) { details }
    }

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

    /// Read left-to-right on a single scale. A baseline tick marks an empty
    /// interval without giving it the same weight as a small positive value.
    private func comparisonMark(_ comparison: QuotaPaceComparison) -> some View {
        let scale = displayScale
        return Canvas { context, size in
            let bars = comparison.bars
            let maximum = comparison.chartMaximum
            guard !bars.isEmpty, maximum > 0 else { return }
            let pitch = size.width / CGFloat(bars.count)
            let width = (pitch - 1).rounded(.down)
            for (index, value) in bars.enumerated() {
                let tint = index < bars.count / 2 ? Color.secondary : color
                let x = (CGFloat(index) * pitch * scale).rounded() / scale
                let height = value > 0 ? max(1, (size.height * value / maximum * scale).rounded() / scale) : 1 / scale
                let track = CGRect(x: x, y: 0, width: width, height: size.height)
                context.fill(Path(roundedRect: track, cornerRadius: width / 2), with: .color(tint.opacity(0.10)))
                let rect = CGRect(x: x, y: size.height - height, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: min(height, width) / 2),
                             with: .color(value > 0 ? tint : tint.opacity(0.38)))
            }
        }
        .frame(width: 36, height: 14)
        .accessibilityHidden(true)
    }

    private func amount(_ value: Double) -> String {
        if value > 0 && value < 0.005 { return "<0.01 个百分点" }
        return value.formatted(.number.precision(.fractionLength(0...2))) + " 个百分点"
    }

    private func delta(_ comparison: QuotaPaceComparison) -> String {
        let change = comparison.recent - comparison.previous
        if abs(change) < 1e-7 { return "两段消耗相同" }
        return (change > 0 ? "多用 " : "少用 ") + amount(abs(change))
    }

    var details: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("额度消耗速度").font(.headline)
                Spacer()
                if comparison?.direction != nil { badge }
            }
            if comparison?.direction == nil {
                Text("正在积累样本，暂不判断消耗快慢。").foregroundStyle(.secondary)
            }
            if let comparison {
                let maximum = max(comparison.previous, comparison.recent)
                let period = Fmt.duration(comparison.period)
                periodRow("前 " + period, comparison.previous, maximum, .secondary)
                periodRow("近 " + period, comparison.recent, maximum, color)
                HStack {
                    Text("截至 " + comparison.observed.formatted(.dateTime.hour().minute()))
                    Spacer()
                    Text(delta(comparison)).monospacedDigit()
                }.foregroundStyle(.secondary)
                Divider()
            }
            Text(scenario.label(at: now)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
            if let timing { Text("预计用尽时间 " + timing).monospacedDigit() }
            Text(basis).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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

/// Two symbol layers cross-fade as the sand falls. Turning the filled base
/// back up starts the next cycle without resetting the image between frames.
struct QuotaPaceHourglass: View {
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewState private var bottomFull = false
    @ViewState private var inverted = false

    var body: some View {
        let animate = !disabled && !reduced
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
