import SwiftUI

/// Compact overview; the original account controls remain available in the disclosure.
struct HomeAllowanceCard: View {
    let showSources: () -> Void
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @ViewState private var expanded = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            GlassCard(padding: 14, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Label(settings.homeProvider == .chatgpt ? "ChatGPT 账户额度" : "Claude 套餐额度",
                          systemImage: settings.homeProvider.vendor.symbol)
                        .font(.mono(12, weight: .semibold))
                    Spacer()
                    Text(sourceNote(now: context.date)).font(.mono(10)).foregroundStyle(.secondary).lineLimit(1)
                    Button { Task { await store.reload() } } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain).disabled(store.isLoading).help("刷新本机记录")
                }
                if settings.homeProvider == .chatgpt {
                    if settings.codexEnabled, let quota = store.codexQuota, !quota.windows.isEmpty {
                        HStack(alignment: .top, spacing: 20) {
                            ForEach(quota.windows) { window in
                                CodexQuotaGauge(window: window, now: context.date, compact: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    } else {
                        HStack {
                            Text(settings.codexEnabled ? "暂无官方额度快照" : "Codex 数据源已关闭")
                                .font(.mono(14, weight: .medium))
                            Spacer()
                            Button("检查数据源", action: showSources).controlSize(.small)
                        }.padding(.vertical, 6)
                    }
                } else if store.plan.active {
                    HStack(alignment: .top, spacing: 20) {
                        claudeWindow("5 小时窗口", store.plan.session, resetKnown: true, now: context.date)
                        claudeWindow("每周额度", store.plan.week, resetKnown: store.plan.weekResetKnown, now: context.date)
                    }
                } else {
                    Text("未检测到订阅套餐；下方继续显示本机记录").font(.mono(12)).foregroundStyle(.secondary)
                }
                DisclosureGroup(isExpanded: $expanded) {
                    if settings.homeProvider == .chatgpt {
                        ChatGPTUsageCard(compact: true, showSources: showSources)
                    } else if store.plan.active {
                        PlanCard(status: store.plan, compact: true)
                    }
                } label: {
                    Text("额度来源与套餐详情 · 下方图表为本机用量")
                        .font(.mono(9.5)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func sourceNote(now: Date) -> String {
        if settings.homeProvider == .chatgpt {
            guard settings.codexEnabled, let quota = store.codexQuota else { return "未知不等于 0%" }
            return (quota.stale(at: now) ? "读数较旧 · " : "官方快照 · ") + LiveStrip.ago(now.timeIntervalSince(quota.observedAt))
        }
        return store.plan.plan.label
    }

    private func claudeWindow(_ title: String, _ window: PlanWindow?, resetKnown: Bool, now: Date) -> some View {
        let share = window?.share
        let expired = window?.end.map { $0 <= now } ?? false
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.mono(10, weight: .semibold))
                Spacer()
                Text(window?.source == .official && store.plan.officialFromDesktop ? "官方快照 · 重置估算" : window?.source.label ?? "未开始").font(.mono(9)).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(expired ? "待更新" : share.map { Fmt.percent($0, digits: 0) } ?? "—")
                    .font(.mono(24, weight: .semibold)).monospacedDigit()
                Text(expired ? "窗口到期" : "已用").font(.mono(10)).foregroundStyle(.secondary)
                Spacer()
                if resetKnown, let end = window?.end {
                    Text("重置 " + PlanCard.resetText(end)).font(.mono(9)).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            MeterBar(fraction: expired ? 0 : share ?? 0, color: (share ?? 0) >= 0.9 ? Palette.warning : Palette.accent, height: 4)
            if window == nil {
                Text("暂无进行中的窗口").font(.mono(9)).foregroundStyle(.secondary)
            } else if !resetKnown {
                Text("重置时间未知").font(.mono(9)).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
