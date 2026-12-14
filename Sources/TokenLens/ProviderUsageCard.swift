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
    var compact = false

    private var expired: Bool { window.expired(at: now) }
    private var remaining: Double { estimate?.remaining ?? window.remainingPercent }
    private var color: Color {
        expired ? .secondary : remaining <= 10 ? Palette.critical
            : remaining <= 30 ? Palette.warning : Vendor.openai.color
    }
    private var amount: String {
        guard !expired else { return "待更新" }
        return (estimate == nil ? "" : "≈") + Fmt.percent(remaining / 100, digits: estimate == nil ? (remaining.rounded() == remaining ? 0 : 1) : 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            if !compact { Text(window.label).font(.mono(10, weight: .semibold)) }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if compact { Text(window.label).font(.mono(10.5, weight: .semibold)) }
                RollingNumber(amount, value: expired ? nil : remaining)
                    .font(.mono(compact ? 17 : 23, weight: .semibold)).monospacedDigit()
                if !expired {
                    Text(estimate == nil ? "实测剩余" : "估余")
                        .font(.mono(9.5, weight: .medium)).foregroundStyle(estimate == nil ? Color.secondary : color)
                }
            }
            MeterBar(fraction: expired ? 0 : remaining / 100, color: color, height: compact ? 3 : 4)
                .frame(maxWidth: compact ? 192 : .infinity)
                .opacity(expired ? 0.4 : 1).accessibilityHidden(true)
            if let measuredAt {
                let timestamp = measuredAt.formatted(.dateTime.hour().minute().second())
                if let estimate {
                    let actual = Fmt.percent(window.remainingPercent / 100, digits: window.remainingPercent.rounded() == window.remainingPercent ? 0 : 1)
                    Text("上次实测 " + actual + " · " + timestamp)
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
            if let reset = window.resetsAt {
                Text(expired ? "已重置 · 等待新读数" : "重置 " + Fmt.quotaResetText(reset))
                    .font(.mono(9)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("未返回重置时间").font(.mono(9)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
