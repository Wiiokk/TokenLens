import SwiftUI

extension Fmt {
    static func quotaPercentage(_ fraction: Double) -> String {
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2)).locale(AppLanguage.displayLocale)
        if fraction > 0 && fraction < 0.0001 { return "<" + 0.01.formatted(style) + "%" }
        if fraction < 1 && fraction > 0.9999 { return ">" + 99.99.formatted(style) + "%" }
        return (fraction * 100).formatted(style) + "%"
    }

    static func quotaResetText(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened)
            : d.formatted(.dateTime.month(.defaultDigits).day().weekday(.abbreviated).hour().minute().locale(AppLanguage.current.locale))
    }
}

/// A product label names the reported stream. It cannot prove a billing relationship.
struct ReportedQuota: Identifiable, Sendable, Codable, Equatable {
    let id: String
    let label: String
    let snapshot: CodexQuota
    var direct = false

    // A local preference affects presentation and calibration only. Keep the original
    // account, stream ID and measured history intact when the user changes it.
    var sharedOverride: Bool? = nil
    var supportsCodexWork: Bool { CodexQuota.supportsCodexWork(id) }
    var isShared: Bool {
        if id == "shared" { return true }
        guard id == "codex" else { return false }
        return sharedOverride == true || ["shared", "chatgpt & codex", "chatgpt + codex", "chatgpt and codex",
                                           "chatgpt / codex shared"].contains(label.lowercased())
    }

    var title: String {
        if isShared { return tr("共享额度") }
        return label.hasSuffix(tr("额度")) ? label : tr("\(label) 额度")
    }

    func note(at now: Date) -> String {
        let origin = direct ? tr("账户直读") : tr("本机快照")
        return origin + " · " + LiveStrip.ago(now.timeIntervalSince(snapshot.observedAt))
    }
}

/// A single meter and calibration label are shared by the dashboard and menu bar.
struct CodexQuotaGauge: View {
    let window: CodexQuota.Window
    let now: Date
    var measuredAt: Date?
    var estimate: CodexQuotaEstimate?
    var showsCalibration = false
    var boostEnabled = false
    var showsHundredths = false
    var calibrationLabel = tr("额度样本不足")
    @ViewState private var showingReading = false
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.motionDisabled) private var motionDisabled
    var compact = false
    var showDetails = false
    var pacing: QuotaReading?
    /// A HUD has a single, wide column. Keep the reset in the title line.
    var hudCountdown: Bool?
    @Environment(\.locale) private var locale

    private var expired: Bool { window.expired(at: now) }
    private var remaining: Double { estimate?.remaining ?? window.remainingPercent }
    private var color: Color {
        expired ? .secondary : remaining <= 10 ? Palette.critical
            : remaining <= 30 ? Palette.warning : Vendor.openai.color
    }
    private var measuredText: String {
        Fmt.quotaPercentage(window.remainingPercent / 100)
    }

    private var resetText: String {
        guard let reset = window.resetsAt else { return tr("未返回重置时间") }
        return expired ? tr("已重置 · 等待新读数") : tr("重置 ") + Fmt.quotaResetText(reset)
    }

    private var title: String {
        if window.minutes == 10_080 { return tr("每周剩余") }
        if window.minutes == 300 { return tr("5 小时剩余") }
        if window.minutes == nil { return window.label + tr("剩余") }
        return window.label.replacingOccurrences(of: tr("窗口"), with: tr("剩余"))
    }

    private var readingHelp: String {
        var lines = [tr("上次实测 ") + measuredText + (measuredAt.map { " · " + $0.formatted(date: .abbreviated, time: .standard) } ?? "")]
        if let estimate { lines.append(tr("≈ 表示本机预估，已计入 ") + String(estimate.requests) + tr(" 次请求")) }
        if showsHundredths { lines.append(tr("Boost 显示本地估算到百分位，收到新的官方读数后会重新校准。")) }
        lines.append(tr("点击查看读数依据和可用额度"))
        lines.append(resetText)
        return lines.joined(separator: "\n")
    }

    var body: some View {
        let places = QuotaNumberPlaces(measured: window.remainingPercent, estimate: estimate,
                                       locale: locale, boosted: showsHundredths)
        VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            Button { showingReading.toggle() } label: {
                HStack(spacing: 3) {
                    Text(title)
                        .font(.system(size: compact ? 11 : 12, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.82)
                    Image(systemName: "info.circle").font(.system(size: 10)).foregroundStyle(.secondary)
                    if let countdown = hudCountdown, let reset = window.resetsAt {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.arrow.circlepath")
                            if countdown { Text(reset, style: .relative) }
                            else { Text(Fmt.quotaResetText(reset)) }
                        }.font(.mono(10.5)).foregroundStyle(.secondary).padding(.leading, 6)
                    }
                    Spacer(minLength: 1)
                    Group {
                        if expired { Text(tr("待更新")).foregroundStyle(.secondary) }
                        else { readout(places: places) }
                    }
                    .font(.mono(compact ? 18 : 23, weight: .semibold)).monospacedDigit()
                    .layoutPriority(1)
                }
                .frame(maxWidth: compact && hudCountdown == nil ? 192 : .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(readingHelp)
            .accessibilityLabel(title)
            .accessibilityValue(expired ? tr("待更新") : (estimate == nil ? tr("实测 ") : tr("预估 ")) + places.label)
            .accessibilityHint(tr("查看读数依据和额度分配建议"))
            .popover(isPresented: $showingReading) {
                QuotaReadingInfo(window: window, now: now, measuredAt: measuredAt, estimate: estimate,
                                 hundredths: showsHundredths, calibration: showsCalibration ? calibrationLabel : "",
                                 pacing: pacing)
            }
            MeterBar(fraction: expired ? 0 : remaining / 100, color: color, height: compact ? 3 : 4)
                .quotaPaceTick(pacing, remaining: remaining / 100, now: now, details: showDetails)
                .frame(maxWidth: compact && hudCountdown == nil ? 192 : .infinity)
                .opacity(expired ? 0.4 : 1)
            if showDetails, let measuredAt {
                let timestamp = measuredAt.formatted(.dateTime.hour().minute().second())
                if let estimate {
                    Text(tr("上次实测 ") + measuredText + " · " + timestamp)
                        .font(.mono(9)).foregroundStyle(.secondary)
                        .help(tr("校准 ") + estimate.anchor.formatted(date: .abbreviated, time: .standard))
                    if abs(estimate.anchor.timeIntervalSince(measuredAt)) >= 1 {
                        Text(tr("校准 ") + estimate.anchor.formatted(.dateTime.hour().minute().second()))
                            .font(.mono(9)).foregroundStyle(.secondary)
                    }
                } else {
                    Text(tr("实测 ") + timestamp).font(.mono(9)).foregroundStyle(.secondary)
                        .help(measuredAt.formatted(date: .abbreviated, time: .standard))
                }
            }
            if showDetails {
                Text(resetText)
                    .font(.mono(9)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                let waiting = showsCalibration && !expired && window.remainingPercent > 0 && estimate == nil
                let sampling = waiting && WeeklyReadingSummary.isSampling(window: window, now: now, calibration: calibrationLabel)
                ZStack(alignment: .leading) {
                    if sampling {
                        QuotaSamplingHint(kind: .codex, compact: compact)
                    } else if waiting {
                        Text(calibrationLabel)
                            .font(.mono(10)).foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                            .animation(reducedMotion || motionDisabled ? nil : .easeOut(duration: 0.16), value: calibrationLabel)
                    }
                }
                .quotaSamplingTransition(active: sampling)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func readout(places: QuotaNumberPlaces) -> some View {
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
                .fixedSize().monospacedDigit().foregroundStyle(BoostStyle.tint)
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
        guard now < validUntil, beatsBaseline, showsFractionalRemaining || measured - remaining >= 1 else { return nil }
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
        let measuredHundredths = estimate == nil && abs(measured * 10 - (measured * 10).rounded()) > 0.000001
        let precision = showsTenths ? ((boosted && estimate != nil) || measuredHundredths ? 2 : 1) : 0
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
