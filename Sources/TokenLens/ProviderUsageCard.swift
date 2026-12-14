import SwiftUI

extension Fmt {
    static func quotaResetText(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened)
            : d.formatted(.dateTime.month(.defaultDigits).day().weekday(.abbreviated).hour().minute())
    }
}

/// A product label names the reported stream. It cannot prove a billing relationship.
struct ReportedQuota: Identifiable, Sendable {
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

extension UsageStore {
    var reportedQuotas: [ReportedQuota] {
        if let reading = currentAccountLimits { return reading.buckets }
        return [codexQuota.map { ReportedQuota(id: "codex", label: "Codex", snapshot: $0) },
                chatGPTQuota.map { ReportedQuota(id: "chatgpt", label: "ChatGPT 聊天", snapshot: $0) }].compactMap { $0 }
    }
}

/// Menu bar quota readout. Unknown/expired limits are never rendered as zero usage.
struct CodexQuotaGauge: View {
    let window: CodexQuota.Window
    let now: Date

    private var expired: Bool { window.expired(at: now) }
    private var color: Color {
        expired ? .secondary : window.fraction >= 0.9 ? Palette.critical
            : window.fraction >= 0.7 ? Palette.warning : Vendor.openai.color
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(window.label).font(.mono(10, weight: .semibold))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                RollingNumber(expired ? "—" : Fmt.percent(window.fraction, digits: 0), value: expired ? nil : window.fraction)
                    .font(.mono(24, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(expired ? Color.secondary : Color.primary)
                Text(expired ? "等待新读数" : "已用")
                    .font(.mono(11)).foregroundStyle(.secondary)
                Spacer(minLength: 4)
            }
            if !expired {
                RollingNumber("剩余 " + Fmt.percent(window.remainingPercent / 100, digits: 0), value: window.remainingPercent)
                    .font(.mono(10, weight: .medium)).foregroundStyle(color)
            }
            MeterBar(fraction: expired ? 0 : window.fraction, color: color, height: 4)
                .opacity(expired ? 0.4 : 1)
                .accessibilityLabel(window.label)
                .accessibilityValue(expired ? "已过重置时间，等待更新" : "已用 \(window.usedPercent)%")
            if let reset = window.resetsAt {
                Text(expired ? "已过重置时间 · 上次已用 \(Fmt.percent(window.fraction, digits: 0))"
                     : "重置 " + Fmt.quotaResetText(reset))
                    .font(.mono(9.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("未返回重置时间").font(.mono(10)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
