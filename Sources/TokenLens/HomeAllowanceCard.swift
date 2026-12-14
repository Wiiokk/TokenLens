import SwiftUI

/// A quiet status strip; full account controls appear only on explicit expansion.
struct HomeAllowanceCard: View {
    let showSources: () -> Void
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @ViewState private var expanded = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            GlassCard(padding: 10, spacing: 10) {
                HStack(alignment: .center, spacing: 16) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 22) { windows(now: context.date) }
                        VStack(alignment: .leading, spacing: 10) { windows(now: context.date) }
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(sourceNote(now: context.date)).font(.mono(9)).foregroundStyle(.secondary)
                            .lineLimit(1).help(sourceNote(now: context.date))
                        HStack(spacing: 12) {
                            Button { expanded.toggle() } label: {
                                Label(expanded ? "收起" : "额度详情", systemImage: expanded ? "chevron.up" : "chevron.down")
                            }.font(.mono(10)).buttonStyle(.plain)
                            Button { Task { await store.reload() } } label: { Image(systemName: "arrow.clockwise") }
                                .buttonStyle(.plain).disabled(store.isLoading).help("刷新本机记录")
                                .accessibilityLabel("刷新额度记录")
                        }
                    }.fixedSize(horizontal: true, vertical: false)
                }
                if expanded {
                    Divider()
                    if settings.homeProvider == .chatgpt {
                        ChatGPTUsageCard(compact: true, showSources: showSources)
                    } else if store.plan.active {
                        PlanCard(status: store.plan, compact: true)
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func windows(now: Date) -> some View {
        if settings.homeProvider == .chatgpt {
            if settings.codexEnabled, let quota = store.codexQuota, !quota.windows.isEmpty {
                ForEach(quota.windows) { window in
                    let expired = window.expired(at: now)
                    windowStrip(window.label, share: expired ? nil : window.fraction,
                        detail: expired ? "窗口到期 · 等待新读数" : window.resetsAt.map { "重置 " + PlanCard.resetText($0) } ?? "未返回重置时间",
                        expired: expired)
                }
            } else {
                HStack(spacing: 12) {
                    Text(settings.codexEnabled ? "暂无官方额度快照" : "Codex 数据源已关闭").font(.mono(11)).foregroundStyle(.secondary)
                    Button("检查数据源", action: showSources).controlSize(.small)
                }
            }
        } else if store.plan.active {
            claudeWindow("5 小时窗口", store.plan.session, resetKnown: true, now: now)
            claudeWindow("每周额度", store.plan.week, resetKnown: store.plan.weekResetKnown, now: now)
        } else {
            Text("未检测到订阅套餐 · 下方为本机用量").font(.mono(11)).foregroundStyle(.secondary)
        }
    }

    private func windowStrip(_ title: String, share: Double?, detail: String, expired: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(title).font(.mono(10)).foregroundStyle(.secondary)
                Text(expired ? "待更新" : share.map { Fmt.percent($0, digits: 0) } ?? "—")
                    .font(.mono(16, weight: .semibold)).monospacedDigit()
                if share != nil { Text("已用").font(.mono(9)).foregroundStyle(.secondary) }
                MeterBar(fraction: share ?? 0, color: expired ? .secondary : (share ?? 0) >= 0.9 ? Palette.critical : (share ?? 0) >= 0.7 ? Palette.warning : Palette.accent, height: 3)
                    .frame(width: 64).opacity(share == nil ? 0.3 : 1).accessibilityHidden(true)
            }
            Text(detail).font(.mono(9)).foregroundStyle(.secondary).lineLimit(1)
        }.fixedSize(horizontal: true, vertical: false)
    }

    private func sourceNote(now: Date) -> String {
        if settings.homeProvider == .chatgpt {
            guard settings.codexEnabled, let quota = store.codexQuota else { return "未知不等于 0%" }
            return (quota.stale(at: now) ? "读数较旧 · " : "官方快照 · ") + LiveStrip.ago(now.timeIntervalSince(quota.observedAt))
        }
        return store.plan.plan.label
    }

    private func claudeWindow(_ title: String, _ window: PlanWindow?, resetKnown: Bool, now: Date) -> some View {
        let expired = window?.end.map { $0 <= now } ?? false
        let source = window?.source == .official && store.plan.officialFromDesktop ? "官方 · 重置估算" : window?.source.label ?? "未开始"
        let reset = expired ? "窗口到期 · 等待更新" : resetKnown ? window?.end.map { "重置 " + PlanCard.resetText($0) } ?? "暂无窗口" : "重置时间未知"
        return windowStrip(title, share: expired ? nil : window?.share, detail: source + " · " + reset, expired: expired)
    }
}
