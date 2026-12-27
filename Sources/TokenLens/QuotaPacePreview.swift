import SwiftUI

/// A fixed snapshot allows precise inspection even as new receipts arrive.
struct QuotaPacePreview: View {
    struct Snapshot: Identifiable {
        let id = UUID()
        let horizons: QuotaPaceHorizons
        let scenario: QuotaPaceLine.Scenario?
        let now: Date
        let basis: String
    }
    let snapshot: Snapshot
    private var pair: QuotaPaceHorizons { snapshot.horizons }
    private var sources: [QuotaPaceComparison] { [pair.short, pair.long].compactMap { $0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.xaxis").foregroundStyle(Palette.accent)
                Text(tr("用量趋势")).font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 4)
                Text(tr("截至 ") + Self.clock(sources.map(\.observed).max() ?? snapshot.now))
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            section(pair.short, long: false)
            section(pair.long, long: true)
            if let scenario = snapshot.scenario {
                HStack {
                    Label(scenario.label(at: snapshot.now), systemImage: "clock")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer(minLength: 4)
                    if case .until(let date) = scenario, date > snapshot.now {
                        Text(Fmt.quotaResetText(date)).foregroundStyle(.secondary)
                    }
                }.monospacedDigit()
            }
            VStack(alignment: .leading, spacing: 4) {
                if sources.contains(where: { $0.unit == .tokens }) {
                    Text(tr("小图统计已确认的本机 Token。额度预测单独使用账户读数。"))
                }
                if sources.contains(where: { $0.unit == .quota }) {
                    Text(tr("额度柱按相邻实测读数之间的平均消耗绘制。"))
                }
                if sources.contains(where: { $0.previewBars.contains(nil) }) {
                    Text(tr("空缺表示读数不完整。"))
                }
                if !snapshot.basis.isEmpty { Text(snapshot.basis) }
            }
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11))
        .frame(width: 384, alignment: .leading)
        .padding(15)
    }

    @ViewBuilder private func section(_ sample: QuotaPaceComparison?, long: Bool) -> some View {
        if let sample {
            QuotaPaceSeries(sample: sample, title: long ? tr("长期") : tr("短期"))
        } else {
            HStack(spacing: 8) {
                Image(systemName: "hourglass")
                Text(long ? tr("正在积累长期样本") : tr("正在积累短期样本"))
            }.foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
        }
    }

    static func clock(_ date: Date, tenths: Bool = false) -> String {
        let format = Date.FormatStyle.dateTime.locale(AppLanguage.displayLocale)
            .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
        return date.formatted(tenths ? format.secondFraction(.fractional(1)) : format)
    }
}

private struct QuotaPaceSeries: View {
    let sample: QuotaPaceComparison
    let title: String
    @ViewState private var cursor: Int?
    private var ink: Color { QuotaPaceLine.tint(for: sample.direction) }
    private var previous: Color { Color(light: 0x596E89, dark: 0xABBED8) }
    private var local: Bool { sample.unit == .tokens }
    private var badge: (String, String) {
        switch sample.direction {
        case .faster: ("arrow.up.right", tr("加快"))
        case .slower: ("arrow.down.right", tr("放缓"))
        case .steady: ("arrow.right", tr("平稳"))
        case nil: ("hourglass", tr("正在积累样本"))
        }
    }
    private func amount(_ value: Double) -> String {
        if local {
            return value.formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(0))) + " Token"
        }
        if value > 0 && value < 0.005 { return tr("<0.01 个百分点") }
        return value.formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(0...2))) + tr(" 个百分点")
    }

    private func duration(_ seconds: TimeInterval) -> String {
        if seconds == seconds.rounded() { return QuotaPaceLine.intervalLabel(seconds) }
        let value = seconds.formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(0...1)))
        return tr("\(value) 秒")
    }

    var body: some View {
        let bars = sample.previewBars
        let step = sample.slotDuration
        let start = sample.observed.addingTimeInterval(-Double(bars.count) * step)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12, weight: .bold))
                Text(tr("近 ") + duration(Double(bars.count) * step) + " · " + tr("每柱 ") + duration(step))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Image(systemName: badge.0).font(.system(size: 10, weight: .heavy))
                    Text(badge.1)
                    if let change = sample.rateChangeLabel { Text(change) }
                }.font(.system(size: 11, weight: .semibold)).foregroundStyle(ink)
                    .padding(.horizontal, 7).frame(height: 20)
                    .background(ink.opacity(0.12), in: Capsule())
            }
            plot(bars).frame(height: 54)
            HStack(spacing: 4) {
                if let cursor, bars.indices.contains(cursor) {
                    let from = start.addingTimeInterval(Double(cursor) * step)
                    let tenths = step.rounded() != step
                    Text(QuotaPacePreview.clock(from, tenths: tenths) + " – " +
                         QuotaPacePreview.clock(from.addingTimeInterval(step), tenths: tenths))
                    Spacer()
                    Text(bars[cursor].map(amount) ?? tr("暂无读数")).foregroundStyle(.primary).fontWeight(.semibold)
                } else {
                    Text(QuotaPacePreview.clock(start))
                    Spacer()
                    Text(local ? tr("本机 Token 用量") : tr("额度消耗"))
                    Spacer()
                    Text(QuotaPacePreview.clock(sample.observed))
                }
            }.foregroundStyle(.secondary).font(.system(size: 10.5)).frame(height: 14)
            Divider()
            if sample.unobservedBins == 0 {
                let period = duration(sample.period)
                HStack(spacing: 8) {
                    key(tr("前 ") + period, sample.previous, ink: previous)
                    Spacer(minLength: 0)
                    key(tr("近 ") + period, sample.recent, ink: ink)
                }
            } else {
                Text(tr("已记录 ") + amount(sample.previous + sample.recent))
            }
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.76)
        .padding(11)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.07), lineWidth: 0.6))
    }

    private func key(_ text: String, _ value: Double, ink: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1.8).fill(ink).frame(width: 5, height: 10)
            Text(text).foregroundStyle(.secondary)
            Text(amount(value)).fontWeight(.semibold)
        }
    }

    private func plot(_ bars: [Double?]) -> some View {
        let peak = max(0.000_001, bars.compactMap { $0 }.max() ?? 0)
        let first = sample.history.count
        let selected = cursor
        return GeometryReader { layout in
            Canvas { context, size in
                let stride = size.width / CGFloat(max(1, bars.count))
                let width = min(14, stride * 0.72)
                for group in 0...1 {
                    let region = CGRect(x: CGFloat(first + group * 6) * stride, y: 0,
                                        width: 6 * stride, height: size.height)
                    context.fill(Path(roundedRect: region.insetBy(dx: 0.5, dy: 0), cornerRadius: 4),
                                 with: .color((group == 1 ? ink : previous).opacity(0.09)))
                }
                for i in bars.indices {
                    let x = (CGFloat(i) + 0.5) * stride
                    if i == selected {
                        let strip = CGRect(x: x - stride / 2, y: 0, width: stride, height: size.height)
                        context.fill(Path(roundedRect: strip, cornerRadius: 3), with: .color(.primary.opacity(0.11)))
                    }
                    guard let value = bars[i] else { continue }
                    let height = value == 0 ? 1.5 : max(3, (size.height - 5) * value / peak)
                    let rect = CGRect(x: x - width / 2, y: size.height - height - 2, width: width, height: height)
                    let tint = i < first ? previous.opacity(0.49) : i < first + 6 ? previous : ink
                    context.fill(Path(roundedRect: rect, cornerRadius: min(2.2, height / 2)),
                                 with: .color(i == selected ? .primary : tint))
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase, !bars.isEmpty, layout.size.width > 0 {
                    let target = Int(point.x * CGFloat(bars.count) / layout.size.width)
                    let index = min(bars.count - 1, max(0, target))
                    if index != cursor { cursor = index }
                } else { cursor = nil }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title + " · " + (local ? tr("本机 Token 用量") : tr("额度消耗")))
            .accessibilityValue(selected.flatMap { bars.indices.contains($0) ? bars[$0].map(amount) : nil }
                ?? tr("每柱 ") + duration(sample.slotDuration))
            .accessibilityAdjustableAction { direction in
                guard !bars.isEmpty else { return }
                let offset = direction == .increment ? 1 : -1
                cursor = min(bars.count - 1, max(0, (cursor ?? (offset > 0 ? -1 : bars.count)) + offset))
            }
        }
    }
}
