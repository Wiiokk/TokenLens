import SwiftUI

extension Fmt {
    static func quotaResetText(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened)
            : d.formatted(.dateTime.month(.defaultDigits).day().weekday(.abbreviated).hour().minute())
    }
}

/// A product label names the reported stream. It cannot prove a billing relationship.
struct ReportedQuota: Identifiable, Sendable, Codable, Equatable {
    let id: String
    let label: String
    let snapshot: CodexQuota
    var direct = false

    var title: String { label.hasSuffix("额度") ? label : label + " 额度" }

    func note(at now: Date) -> String {
        let origin = direct ? "账户直读" : "本机快照"
        return origin + " · " + LiveStrip.ago(now.timeIntervalSince(snapshot.observedAt))
    }
}

/// A single meter and calibration label are shared by the dashboard and menu bar.
struct CodexQuotaGauge: View {
    let window: CodexQuota.Window
    let now: Date
    var measuredAt: Date?
    var estimate: CodexQuotaEstimate?
    var separateEstimate = false
    var boostEnabled = false
    var showsHundredths = false
    var calibrationLabel = "额度样本不足"
    var syncingRequests = false
    var retainedEstimate = false
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.motionDisabled) private var motionDisabled
    var compact = false
    var showDetails = false
    @Environment(\.locale) private var locale

    private var expired: Bool { window.expired(at: now) }
    private var remaining: Double { separateEstimate ? window.remainingPercent : estimate?.remaining ?? window.remainingPercent }
    private var color: Color {
        expired ? .secondary : remaining <= 10 ? Palette.critical
            : remaining <= 30 ? Palette.warning : Vendor.openai.color
    }
    private var measuredText: String {
        let percent = window.remainingPercent
        return Fmt.percent(percent / 100, digits: percent.rounded() == percent ? 0 : 1)
    }

    private var resetText: String {
        guard let reset = window.resetsAt else { return "未返回重置时间" }
        return expired ? "已重置 · 等待新读数" : "重置 " + Fmt.quotaResetText(reset)
    }

    private var readingHelp: String {
        var lines = ["上次实测 " + measuredText + (measuredAt.map { " · " + $0.formatted(date: .abbreviated, time: .standard) } ?? "")]
        if let estimate { lines.append("校准 " + estimate.anchor.formatted(date: .abbreviated, time: .standard)) }
        if showsHundredths { lines.append("Boost 显示本地估算到百分位，收到新的官方读数后会重新校准。") }
        if retainedEstimate { lines.append("显示上次有效估余，等待最新记录校准") }
        if syncingRequests { lines.append("正在同步请求记录") }
        lines.append(resetText)
        return lines.joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            if !compact { Text(window.label).font(.mono(10, weight: .semibold)) }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if compact { Text(window.label).font(.mono(10.5, weight: .semibold)) }
                Group {
                    if expired { Text("待更新") }
                    else {
                        readout(estimate: separateEstimate ? nil : estimate)
                    }
                }
                .font(.mono(compact ? 17 : 23, weight: .semibold)).monospacedDigit()
                .help(readingHelp)
                if !expired {
                    Text(separateEstimate || estimate == nil ? "实测剩余" : "估余")
                        .font(.mono(9.5, weight: .medium))
                        .foregroundStyle(separateEstimate || estimate == nil ? Color.secondary : estimateColor)
                }
            }
            if separateEstimate && !expired && window.remainingPercent > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("估余").foregroundStyle(boostEnabled && estimate != nil ? BoostStyle.quotaYellow : Color.secondary)
                    if let estimate {
                        readout(estimate: estimate).foregroundStyle(estimateColor)
                        if retainedEstimate {
                            Image(systemName: syncingRequests ? "arrow.triangle.2.circlepath" : "clock")
                                .font(.caption2).foregroundStyle(.secondary)
                                .accessibilityLabel(syncingRequests ? "正在同步请求记录，显示上次估余" : "上次估余")
                        }
                    } else {
                        Text(calibrationLabel)
                            .foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                            .animation(reducedMotion || motionDisabled ? nil : .easeOut(duration: 0.16), value: calibrationLabel)
                    }
                }
                .font(.mono(compact ? 12 : 14, weight: .semibold))
                .help(readingHelp)
            }
            MeterBar(fraction: expired ? 0 : remaining / 100, color: color, height: compact ? 3 : 4)
                .frame(maxWidth: compact ? 192 : .infinity)
                .opacity(expired ? 0.4 : 1).accessibilityHidden(true)
            if showDetails, let measuredAt {
                let timestamp = measuredAt.formatted(.dateTime.hour().minute().second())
                if let estimate {
                    Text(separateEstimate ? "实测 " + timestamp : "上次实测 " + measuredText + " · " + timestamp)
                        .font(.mono(9)).foregroundStyle(.secondary)
                        .help("校准 " + estimate.anchor.formatted(date: .abbreviated, time: .standard))
                    if abs(estimate.anchor.timeIntervalSince(measuredAt)) >= 1 {
                        Text("校准 " + estimate.anchor.formatted(.dateTime.hour().minute().second()))
                            .font(.mono(9)).foregroundStyle(.secondary)
                    }
                } else {
                    Text("实测 " + timestamp).font(.mono(9)).foregroundStyle(.secondary)
                        .help(measuredAt.formatted(date: .abbreviated, time: .standard))
                }
            }
            if showDetails {
                Text(resetText)
                    .font(.mono(9)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var estimateColor: Color { boostEnabled ? BoostStyle.quotaYellow : color }

    @ViewBuilder private func readout(estimate: CodexQuotaEstimate?) -> some View {
        let places = QuotaNumberPlaces(measured: window.remainingPercent, estimate: estimate,
                                       locale: locale, boosted: showsHundredths)
        if boostEnabled && places.estimated {
            let format = FloatingPointFormatStyle<Double>.number.grouping(.never)
                .precision(.fractionLength(places.fractionCount)).locale(locale)
            // Reserve the widest reading so a carry never moves the adjacent label.
            Text(verbatim: "≈" + 100.0.formatted(format) + "%").hidden()
                .overlay(alignment: .trailing) {
                    BoostQuotaCounter(value: places.displayedValue, fractionDigits: places.fractionCount) { shown in
                        Text(verbatim: "≈" + shown.formatted(format) + "%").contentTransition(.identity)
                    }
                }
                .fixedSize().monospacedDigit().foregroundStyle(BoostStyle.quotaYellow)
                .transaction { $0.animation = nil }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: places.label))
        } else {
            QuotaNumberReadout(places: places)
        }
    }
}

extension CodexQuotaEstimate {
    /// Until later evidence can resolve a fraction, a sub-point movement cannot
    /// distinguish the estimate from the last integer reading.
    func displayable(against measured: Double, at now: Date) -> Self? {
        guard now < validUntil, showsFractionalRemaining || measured - remaining >= 1 else { return nil }
        return self
    }
}

/// Quota is between 0 and 100. Index by decimal place so a carry, a new prefix,
/// or switching to a fractional estimate never changes another digit's identity.
struct QuotaNumberPlaces: Equatable {
    let label: String
    let estimated: Bool
    let separator: String
    private let whole: [Character]
    private let fraction: [Character]
    let displayedValue: Double

    init(measured: Double, estimate: CodexQuotaEstimate?, locale: Locale, boosted: Bool = false) {
        let remaining = estimate?.remaining ?? measured
        let showsTenths = estimate?.showsFractionalRemaining ?? (measured.rounded() != measured)
        let precision = showsTenths ? (boosted && estimate != nil ? 2 : 1) : 0
        let number = remaining.formatted(.number.grouping(.never).precision(.fractionLength(precision)).locale(locale))
        let digits = number.filter(\.isNumber)
        estimated = estimate != nil
        separator = locale.decimalSeparator ?? "."
        whole = Array(digits.dropLast(precision).reversed())
        fraction = Array(digits.suffix(precision))
        let magnitude = digits.reduce(0) { $0 * 10 + ($1.wholeNumberValue ?? 0) }
        displayedValue = Double(magnitude) / [1.0, 10.0, 100.0][precision]
        label = (estimated ? "≈" : "") + number + "%"
    }

    func digit(at place: Int) -> Character? {
        if place < 0 {
            let position = -(place + 1)
            return fraction.indices.contains(position) ? fraction[position] : nil
        }
        return whole.indices.contains(place) ? whole[place] : nil
    }

    var fractionCount: Int { fraction.count }
    var integerPlaces: Range<Int> { whole.indices }
}

private struct QuotaNumberReadout: View {
    let places: QuotaNumberPlaces
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            // Anchor the units and decimal separator, including at 100% or below 10%.
            Text(verbatim: places.estimated ? "≈100" : "100").hidden().overlay(alignment: .trailing) {
                HStack(spacing: 0) {
                    if places.estimated { Text(verbatim: "≈") }
                    ForEach(places.integerPlaces.reversed(), id: \.self) { place in
                        if let glyph = places.digit(at: place) { rolling(glyph) }
                    }
                }
            }
            if places.fractionCount > 0 {
                Text(verbatim: places.separator)
                ForEach(0..<places.fractionCount, id: \.self) { offset in
                    if let glyph = places.digit(at: -(offset + 1)) { rolling(glyph) }
                }
            }
            Text(verbatim: "%")
        }
        .fixedSize()
        .transaction { $0.animation = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: places.label))
    }

    private func rolling(_ glyph: Character) -> some View {
        Text(verbatim: String(glyph))
            // A carry rolls 9 → 0 upwards when the whole reading is increasing.
            .contentTransition(reduced || disabled ? .identity : .numericText(value: places.displayedValue))
            .animation(reduced || disabled ? nil : Motion.number, value: glyph)
    }
}
