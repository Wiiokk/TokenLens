import SwiftUI

/// Only the accepted estimate and debounced calibration reason reach the
/// summary. Background sync has no badge or animation of its own.
struct WeeklyReadingSummary: Equatable {
    let title: String
    let symbol: String
    let detail: String
    let shortDetail: String
    let estimated: Bool
    let sampling: Bool

    static func isSampling(window: CodexQuota.Window, now: Date, calibration: String) -> Bool {
        guard window.remainingPercent > 0, let reset = window.resetsAt, reset > now else { return false }
        return calibration == tr("正在积累额度样本") || calibration == tr("额度样本不足")
    }

    init(window: CodexQuota.Window, now: Date, estimate: CodexQuotaEstimate?, calibration: String) {
        estimated = estimate != nil
        sampling = estimate == nil && Self.isSampling(window: window, now: now, calibration: calibration)
        if let estimate {
            title = estimate.usesHistoricalRate ? tr("初估") : tr("预估")
            symbol = "waveform.path.ecg"
            shortDetail = tr("实测 ") + Fmt.quotaPercentage(window.remainingPercent / 100)
            detail = estimate.intervals > 0 ? shortDetail + tr(" · \(estimate.intervals) 段校准") : shortDetail
        } else {
            title = tr("实测")
            let tip = QuotaReadingTip(window: window, now: now, estimate: nil, calibration: calibration)
            let aligned = calibration == tr("已与实测同步") || calibration == tr("暂无已记账的新请求")
            let pending = calibration.isEmpty || calibration == tr("正在同步请求记录") || calibration == tr("正在计算估余")
            if window.remainingPercent > 0, let reset = window.resetsAt, reset > now, aligned || pending {
                let span = reset.timeIntervalSince(now)
                if span >= 3600 {
                    let daily = span >= 86_400
                    let points = window.remainingPercent * (daily ? 86_400 : 3600) / span
                    let amount = points < 0.1 ? "<0.1%" : Fmt.percent(points / 100)
                    symbol = daily ? "calendar" : "clock"
                    detail = (daily ? tr("日均可用 ") : tr("每小时可用 ")) + amount
                } else {
                    symbol = "clock"
                    detail = tr("即将重置")
                }
            } else {
                symbol = tip.icon
                detail = tip.title
            }
            shortDetail = detail
        }
    }
}

struct QuotaResetCaption: View {
    let reset: Date

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "clock.arrow.circlepath").font(.system(size: 10))
            Text(Fmt.quotaResetText(reset) + tr(" 重置")).lineLimit(1).minimumScaleFactor(0.85)
        }
        .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
        .foregroundStyle(.secondary)
        .frame(minHeight: 18)
    }
}

/// On the dashboard the evidence and the outlook share a two-line column.
/// A narrow gauge has room for one line, with an active projection taking priority.
struct WeeklyReadingContext<Outlook: View>: View {
    let summary: WeeklyReadingSummary
    let reset: Date
    let inline: Bool
    let boosted: Bool
    let hasOutlook: Bool
    @ViewBuilder let outlook: () -> Outlook

    private var tint: Color {
        if !summary.estimated { return Color(light: 0x225DAD, dark: 0x91C4FF) }
        return boosted ? BoostStyle.tint : StatusDot.labelColor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ZStack(alignment: .leading) {
                if !inline && hasOutlook {
                    outlook().transition(.opacity)
                } else {
                    evidence.transition(.opacity)
                }
            }
            .frame(minHeight: 18)
            .quotaSamplingTransition(active: summary.sampling && (inline || !hasOutlook))
            if inline {
                if hasOutlook {
                    outlook().frame(minHeight: 18)
                } else {
                    QuotaResetCaption(reset: reset)
                }
            }
        }
        .font(.system(size: 10.5, weight: .medium))
        .monospacedDigit()
    }

    private var evidence: some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                Image(systemName: summary.symbol).font(.system(size: 10, weight: .semibold))
                    .frame(width: 12)
                Text(summary.title).font(.system(size: 10, weight: .semibold))
            }
            .fixedSize()
            .foregroundStyle(tint)
            .padding(.horizontal, 6).frame(height: 17)
            .background(tint.opacity(0.11), in: Capsule())
            ZStack(alignment: .leading) {
                if summary.sampling {
                    QuotaSamplingHint(kind: .codex, compact: !inline, showsHourglass: !hasOutlook)
                } else {
                    ViewThatFits(in: .horizontal) {
                        Text(summary.detail).fixedSize()
                        Text(summary.shortDetail).lineLimit(1).minimumScaleFactor(0.9)
                    }
                    .transition(.opacity)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A tip is chosen from evidence, not a timer. A budget splits the balance
/// evenly until reset and makes no assumption that an idle account is active.
struct QuotaReadingTip: Equatable {
    let icon: String
    let title: String
    let detail: String

    init(window: CodexQuota.Window, now: Date, estimate: CodexQuotaEstimate?, calibration: String) {
        let balance = estimate?.remaining ?? window.remainingPercent
        if window.expired(at: now) {
            self.init("clock.arrow.circlepath", tr("等待新周期"), tr("上一轮已结束，收到新读数后更新。"))
        } else if window.remainingPercent <= 0 {
            self.init("hourglass.bottomhalf.filled", tr("本轮额度已用尽"), tr("账户恢复额度后会重新计算。"))
        } else if balance <= 0 {
            self.init("gauge.with.dots.needle.0percent", tr("预计接近用尽"), tr("本机估算已经见底，仍以账户实测为准。"))
        } else if estimate?.usesHistoricalRate == true {
            self.init("clock.arrow.circlepath", tr("历史校准"), tr("暂用上个周期相似请求的扣减率，首次扣点后改用本轮实测。"))
        } else if estimate == nil, !calibration.isEmpty {
            switch calibration {
            case tr("回测偏差较大"), tr("消耗率波动较大"):
                self.init("waveform.path.ecg", tr("近期消耗有波动"), tr("近期估算不够稳定，暂时显示实测值。"))
            case tr("等待新读数"):
                self.init("clock", tr("等待新读数"), tr("上一次校准已过期，下一次实测后重新核算。"))
            case tr("缺少相似请求样本"):
                self.init("square.stack.3d.up", tr("正在适应新的用法"), tr("相似的模型和缓存用量还不够，暂时显示实测值。"))
            case tr("新增用量尚小"), tr("等待更清晰的变化"):
                self.init("chart.line.uptrend.xyaxis", tr("用量变化较小"), tr("目前的变化还不足以可靠地推算小数。"))
            case tr("暂无已记账的新请求"), tr("已与实测同步"):
                self.init("checkmark.circle", tr("已与实测对齐"), tr("尚无可计入估算的新用量，无需手动刷新。"))
            case tr("正在同步请求记录"), tr("正在计算估余"):
                self.init("arrow.triangle.2.circlepath", tr("核对本机记录"), tr("核对完成前显示最近一次实测值。"))
            default:
                self.init("chart.xyaxis.line", tr("正在积累样本"), tr("还需要同一周期内的额度变化和对应请求，才能估算小数。"))
            }
        } else if let reset = window.resetsAt {
            let seconds = reset.timeIntervalSince(now)
            if seconds < 3_600 {
                self.init("clock", tr("即将重置"), tr("距离重置不足 1 小时。"))
            } else {
                let daily = seconds >= 86_400
                let share = balance * (daily ? 86_400 : 3_600) / seconds
                let amount = share < 0.005 ? tr("不足 0.01") : tr("约 ") + share.formatted(.number.precision(.fractionLength(0...2)))
                self.init("calendar", tr("均匀用到重置"), (daily ? tr("每天") : tr("每小时")) + tr("可用") + amount + tr(" 个百分点。"))
            }
        } else {
            self.init("clock", tr("重置时间未知"), tr("账户暂未提供这个窗口的重置时间。"))
        }
    }

    private init(_ icon: String, _ title: String, _ detail: String) {
        self.icon = icon
        self.title = title
        self.detail = detail
    }
}

struct QuotaReadingInfo: View {
    let window: CodexQuota.Window
    let now: Date
    let measuredAt: Date?
    let estimate: CodexQuotaEstimate?
    let hundredths: Bool
    let calibration: String
    var pacing: QuotaReading?
    @Environment(\.locale) private var locale

    private var tint: Color { hundredths ? BoostStyle.tint : .accentColor }

    var body: some View {
        let tip = QuotaReadingTip(window: window, now: now, estimate: estimate, calibration: calibration)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(window.label).font(.headline)
                Spacer()
                if let reset = window.resetsAt, reset > now {
                    Text(Fmt.quotaResetText(reset) + tr(" 重置")).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                column(window.expired(at: now) ? tr("上期实测") : tr("实测剩余"), Fmt.quotaPercentage(window.remainingPercent / 100), measuredAt)
                if let estimate {
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    column(tr("本机预估"), QuotaNumberPlaces(measured: window.remainingPercent, estimate: estimate,
                        locale: locale, boosted: hundredths).label, estimate.lastWork, color: tint)
                }
            }
            if let pacing, QuotaPaceBenchmark.target(for: pacing, now: now) != nil {
                let remaining = (estimate?.remaining ?? window.remainingPercent) / 100
                MeterBar(fraction: remaining, color: tint, height: 4)
                    .quotaPaceTick(pacing, remaining: remaining, now: now, details: true)
            }
            if let estimate {
                Divider()
                metric(tr("已计入请求"), tr("\(estimate.requests) 次"))
                metric(estimate.usesHistoricalRate ? tr("历史校准") : tr("校准区间"), tr("\(estimate.intervals) 段"))
                if estimate.learningChecks >= 2 {
                    let weight = estimate.learningWeight
                    let result = weight >= 0.005 ? tr("权重 ") + Fmt.percent(weight, digits: 0) : tr("沿用基准")
                    metric(tr("个性化学习 · \(estimate.learningChecks) 段对照"), result)
                }
                if estimate.validationIntervals > 0, let error = estimate.validationError {
                    let formatted = error.formatted(.number.precision(.fractionLength(2)))
                    metric(tr("回测偏差 · \(estimate.validationIntervals) 段"), tr("\(formatted) 个百分点"))
                }
            }
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: tip.icon).foregroundStyle(tint).frame(width: 15)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tip.title).fontWeight(.semibold)
                    Text(tip.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .font(.system(size: 11)).monospacedDigit()
        .frame(width: 246, alignment: .leading).padding(14)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium)
        }
    }

    private func column(_ label: String, _ value: String, _ date: Date?, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).foregroundStyle(.secondary)
            Text(value).font(.system(size: 21, weight: .semibold)).foregroundStyle(color)
            if let date {
                Text(date.formatted(.dateTime.hour().minute().second())).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
