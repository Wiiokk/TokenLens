import SwiftUI

/// Shared by the overview and menu bar. Unknown/expired limits are never rendered as zero usage.
struct CodexQuotaGauge: View {
    let window: CodexQuota.Window
    let now: Date
    var compact = false

    private var expired: Bool { window.expired(at: now) }
    private var color: Color {
        expired ? .secondary : window.fraction >= 0.9 ? Palette.critical
            : window.fraction >= 0.7 ? Palette.warning : Vendor.openai.color
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 8) {
            Text(window.label).font(.mono(compact ? 10 : 12, weight: .semibold))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                RollingNumber(expired ? "—" : Fmt.percent(window.fraction, digits: 0), value: expired ? nil : window.fraction)
                    .font(.mono(compact ? 24 : 34, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(expired ? Color.secondary : Color.primary)
                Text(expired ? "等待新读数" : "已用")
                    .font(.mono(11)).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if !expired && !compact {
                    RollingNumber("剩余 " + Fmt.percent(window.remainingPercent / 100, digits: 0), value: window.remainingPercent)
                        .font(.mono(11, weight: .medium)).foregroundStyle(color)
                }
            }
            if compact && !expired {
                RollingNumber("剩余 " + Fmt.percent(window.remainingPercent / 100, digits: 0), value: window.remainingPercent)
                    .font(.mono(10, weight: .medium)).foregroundStyle(color)
            }
            MeterBar(fraction: expired ? 0 : window.fraction, color: color, height: compact ? 4 : 6)
                .opacity(expired ? 0.4 : 1)
                .accessibilityLabel(window.label)
                .accessibilityValue(expired ? "已过重置时间，等待更新" : "已用 \(window.usedPercent)%")
            if let reset = window.resetsAt {
                Text(expired ? "已过重置时间 · 上次已用 \(Fmt.percent(window.fraction, digits: 0))"
                     : "重置 " + PlanCard.resetText(reset) + (compact ? "" : " · 还有 " + Fmt.shortDuration(reset.timeIntervalSince(now))))
                    .font(.mono(compact ? 9.5 : 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("未返回重置时间").font(.mono(10)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ChatGPTUsageCard: View {
    var compact: Bool
    let showSources: () -> Void
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        // Just this card ticks once a minute so idle snapshots expire without an expensive full rescan.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            content(now: context.date)
        }
    }

    private func content(now: Date) -> some View {
        let quota = settings.codexEnabled ? store.codexQuota : nil
        return GlassCard(padding: 16, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                HStack(spacing: 9) {
                    Image(systemName: Vendor.openai.symbol).foregroundStyle(Vendor.openai.color).font(.system(size: 19))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("ChatGPT 用量").font(.mono(15, weight: .semibold))
                        Text((quota?.planLabel ?? "Codex / Work") + " · 账户额度")
                            .font(.mono(11)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 5) {
                    Button { Task { await store.reload() } } label: {
                        Label("刷新记录", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.glass).controlSize(.small).disabled(store.isLoading)
                    .help("重新读取本机记录；获取新的官方额度请在 Codex 中使用 /status 或查看官方用量页")
                    if let quota {
                        Text((quota.stale(at: now) ? "读数较旧 · " : "官方快照 · ") + LiveStrip.ago(now.timeIntervalSince(quota.observedAt)))
                            .font(.mono(10)).foregroundStyle(quota.stale(at: now) ? Palette.warning : Color.secondary)
                            .help("最近活跃账户 · 记录于 " + quota.observedAt.formatted(date: .abbreviated, time: .standard))
                    }
                }
            }

            let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 24))
            layout {
                if let quota, !quota.windows.isEmpty {
                    ForEach(quota.windows) { window in
                        CodexQuotaGauge(window: window, now: now)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(settings.codexEnabled ? "暂无额度读数" : "Codex 数据源已停用")
                            .font(.mono(18, weight: .semibold))
                        Text(settings.codexEnabled ? "使用 Codex 后会自动读取官方返回的额度。未返回的窗口不表示 0% 或无限额度。"
                             : "在数据源中启用 Codex，即可读取本机用量与额度快照。")
                            .font(.mono(11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if !compact { Divider() }
                VStack(alignment: .leading, spacing: 8) {
                    Text("统计范围").font(.mono(11, weight: .semibold))
                    Text("额度以服务端返回为准；下方 Token 与 API 等价费用来自本机可读记录，未覆盖普通 ChatGPT 网页对话及所有云端任务。")
                        .font(.mono(10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Link("官方用量 ↗", destination: URL(string: "https://chatgpt.com/codex/settings/usage")!)
                        Button("检查数据源", action: showSources).buttonStyle(.plain)
                    }.font(.mono(10.5)).foregroundStyle(Palette.accent)
                }
                .frame(maxWidth: compact ? .infinity : 290, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
