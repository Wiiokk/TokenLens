import SwiftUI

/// One shared allowance surface, using the original Claude card's type, icon and spacing.
/// Expanding adds context and controls; the percentages and meters are never duplicated.
struct HomeAllowanceCard: View {
    let showSources: () -> Void
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSettings) private var openSettings
    @ViewState private var expanded = false
    @ViewState private var showHistory = false
    @ViewState private var connecting = false
    @ViewState private var calibrating = false

    private var isChatGPT: Bool { settings.homeProvider == .chatgpt }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            GlassCard(padding: 10, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 15) {
                        identity(now: context.date).frame(maxWidth: 165, alignment: .leading)
                        Divider().frame(height: 26)
                        quotaRows(now: context.date)
                        controls
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        HStack { identity(now: context.date); Spacer(); controls }
                        quotaRows(now: context.date)
                    }
                }
                if isChatGPT, let issue = store.accountLimitError {
                    Label(issue, systemImage: "exclamationmark.circle")
                        .font(.mono(10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if expanded {
                    Divider().opacity(0.5)
                    details
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $showHistory) { QuotaHistoryView(provider: settings.homeProvider) }
        .sheet(isPresented: $connecting) { ConnectClaudeSheet() }
        .popover(isPresented: $calibrating, arrowEdge: .bottom) { CalibrationPopover(status: store.plan) }
    }

    private var allowanceTitle: String {
        let reports = store.reportedQuotas
        return reports.count == 1 ? reports[0].title : "OpenAI 额度"
    }

    private func identity(now: Date) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(isChatGPT ? allowanceTitle : "Claude 套餐").font(.mono(11, weight: .semibold))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(sourceNote(now: now)).font(.mono(9)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 11) {
            Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                .buttonStyle(.plain).help("查看额度时间线").accessibilityLabel("额度时间线")
            Button { expanded.toggle() } label: {
                Label(expanded ? "收起" : "详情", systemImage: expanded ? "chevron.up" : "chevron.down")
            }.font(.mono(10)).buttonStyle(.plain)
                .accessibilityLabel(expanded ? "收起额度详情" : "展开额度详情")
            Button {
                Task {
                    if isChatGPT { await store.refreshAccountLimits() }
                    else { await store.reload() }
                }
            } label: {
                if isChatGPT && store.readingAccountLimits { ProgressView().controlSize(.mini) }
                else { Image(systemName: "arrow.clockwise") }
            }
            .buttonStyle(.plain)
            .disabled(isChatGPT ? store.readingAccountLimits || !settings.codexEnabled || store.isDemo : store.isLoading)
            .help(isChatGPT ? "通过 Codex 读取当前账户额度" : "刷新本机记录")
            .accessibilityLabel(isChatGPT ? "刷新账户额度" : "刷新额度记录")
        }.fixedSize()
    }

    @ViewBuilder private func quotaRows(now: Date) -> some View {
        if isChatGPT {
            let reports = store.reportedQuotas
            if settings.codexEnabled, !reports.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(expanded ? reports : Array(reports.prefix(1))) { report in
                        if reports.count > 1 {
                            Text(expanded ? report.label + " · " + report.note(at: now) : report.label).font(.mono(10)).foregroundStyle(.secondary)
                        }
                        let windows = report.snapshot.windows
                        if windows.isEmpty {
                            Text("未返回有效窗口").font(.mono(10)).foregroundStyle(.secondary)
                        } else {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .top, spacing: 20) {
                                    ForEach(windows) { codexWindow($0, now: now).frame(minWidth: 173) }
                                }
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(windows) { codexWindow($0, now: now) }
                                }
                            }
                        }
                    }
                }
            } else {
                emptyState(settings.codexEnabled ? (store.currentAccountLimits == nil ? "暂无快照，可刷新账户额度" : "账户未返回额度池") : "Codex 数据源已关闭")
            }
        } else if store.plan.active {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    claudeWindow("5 小时窗口", store.plan.session, resetKnown: true, now: now).frame(minWidth: 173)
                    claudeWindow("每周额度", store.plan.week, resetKnown: store.plan.weekResetKnown, now: now).frame(minWidth: 173)
                }
                VStack(alignment: .leading, spacing: 10) {
                    claudeWindow("5 小时窗口", store.plan.session, resetKnown: true, now: now)
                    claudeWindow("每周额度", store.plan.week, resetKnown: store.plan.weekResetKnown, now: now)
                }
            }
        } else {
            emptyState("未检测到订阅套餐 · 下方仍显示本机用量")
        }
    }

    private func emptyState(_ text: String) -> some View {
        HStack(spacing: 12) {
            Text(text).font(.mono(11)).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button("检查数据源", action: showSources).controlSize(.small)
        }
    }

    private func windowStrip(_ title: String, share: Double?, basis: String, reset: String,
                             extra: String? = nil, expired: Bool = false, meterUsage: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(title).font(.mono(10.5, weight: .semibold)).lineLimit(1)
                RollingNumber(expired ? "待更新" : share.map { Fmt.percent($0, digits: 0) } ?? "—", value: expired ? nil : share)
                    .font(.mono(17, weight: .semibold)).monospacedDigit().lineLimit(1)
                Text(basis).font(.mono(9.5)).foregroundStyle(.secondary).lineLimit(1)
                GeometryReader { geo in
                    Capsule().fill(meterColor(meterUsage ?? share).opacity(0.15)).overlay(alignment: .leading) {
                        if let share {
                            Capsule().fill(meterColor(meterUsage ?? share)).frame(width: geo.size.width * min(1, max(0, share)))
                        }
                    }
                }.frame(width: 44, height: 3).accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            Text(reset).font(.mono(9.5)).foregroundStyle(.secondary).lineLimit(1).help(reset)
            if expanded, let extra {
                RollingNumber(extra).font(.mono(9.5)).foregroundStyle(.secondary).lineLimit(1).help(extra)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func meterColor(_ share: Double?) -> Color {
        guard let share else { return .secondary }
        return share >= 0.9 ? Palette.critical : share >= 0.7 ? Palette.warning : Palette.accent
    }

    private func codexWindow(_ window: CodexQuota.Window, now: Date) -> some View {
        let expired = window.expired(at: now)
        let reset = expired ? "已过重置时间 · 等待新读数"
            : window.resetsAt.map { "重置 " + Fmt.quotaResetText($0) } ?? "未返回重置时间"
        let detail = expired ? "上次已用 " + Fmt.percent(window.fraction, digits: 0)
            : "剩余 " + Fmt.percent(window.remainingPercent / 100, digits: 0)
        return windowStrip(window.label, share: expired ? nil : window.remainingPercent / 100,
                           basis: expired ? "" : "剩余", reset: reset,
                           extra: expired ? detail : "已用 " + Fmt.percent(window.fraction, digits: 0),
                           expired: expired, meterUsage: window.fraction)
    }

    private func claudeWindow(_ title: String, _ window: PlanWindow?, resetKnown: Bool, now: Date) -> some View {
        let expired = window?.end.map { $0 <= now } ?? false
        let basis = window?.source == .official ? "官方" : window == nil ? "未开始" : window?.share == nil ? "未校准" : "估算"
        let reset = expired ? "窗口到期 · 等待更新"
            : resetKnown ? window?.end.map { "重置 " + Fmt.quotaResetText($0) } ?? "暂无进行中的窗口" : "重置时间未知"
        let source = window?.source == .official && store.plan.officialFromDesktop ? "官方快照 · 重置估算"
            : window?.source.label ?? "未开始"
        let detail = window.map { "本机记录 " + Fmt.money($0.cost) + " · " + Fmt.tokens($0.tokens) + " tok · \($0.requests) 次" }
        return windowStrip(title, share: expired ? nil : window?.share,
                           basis: basis, reset: source + " · " + reset, extra: detail, expired: expired)
    }

    private func sourceNote(now: Date) -> String {
        if isChatGPT {
            let reports = store.reportedQuotas
            guard settings.codexEnabled else { return "数据源已关闭" }
            guard let first = reports.first else {
                return store.currentAccountLimits.map { "账户直读 · " + LiveStrip.ago(now.timeIntervalSince($0.observedAt)) } ?? "等待读数"
            }
            return reports.count == 1 ? first.note(at: now) : "\(reports.count) 个池 · " + first.note(at: now)
        }
        if let at = store.plan.officialAt {
            return (store.plan.officialFromDesktop ? "桌面快照 · " : "已核对 · ") + LiveStrip.ago(now.timeIntervalSince(at))
        }
        return store.plan.active ? "本机估算" : "暂无套餐"
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isChatGPT {
                let plan = store.reportedQuotas.first?.snapshot.planLabel ?? "套餐未识别"
                let reports = store.reportedQuotas
                let date = reports.map(\.snapshot.observedAt).max() ?? store.currentAccountLimits?.observedAt
                let account = store.currentAccountLimits?.accountKey ?? reports.first?.snapshot.accountKey
                Text(plan + (account.map { " · 账户 " + String($0.prefix(6)) } ?? "") + (date.map { " · 读取于 " + $0.formatted(date: .abbreviated, time: .standard) } ?? ""))
                    .font(.mono(10.5, weight: .medium)).foregroundStyle(.secondary)
            } else if store.plan.active {
                claudeValue
            }
            Text(coverageNote).font(.mono(10)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            actions
        }
    }

    private var claudeValue: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                RollingNumber(planLabel, value: store.plan.monthlyPrice)
                Spacer(minLength: 0)
                RollingNumber(valueLabel, value: store.plan.periodValue)
            }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) {
                RollingNumber(planLabel, value: store.plan.monthlyPrice)
                RollingNumber(valueLabel, value: store.plan.periodValue)
            }
        }.font(.mono(10.5)).foregroundStyle(.secondary)
    }

    private var planLabel: String {
        let status = store.plan
        return status.plan.label + (status.detected ? "（自动检测）" : "") + " · 月费 " + Fmt.money(status.monthlyPrice, digits: 0)
    }

    private var valueLabel: String {
        let status = store.plan
        let multiple = status.monthlyPrice > 0 ? String(format: "%.1f×", status.multiple) : "—"
        return "API 等价对比 " + Fmt.money(status.periodValue) + " · " + multiple + " 订阅费 · " + Fmt.span(status.period)
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 12) {
            if isChatGPT {
                Link("官方用量 ↗", destination: URL(string: "https://chatgpt.com/codex/settings/usage")!)
            } else {
                Button("连接 claude.ai…") { connecting = true }
                Button("校准…") { calibrating = true }.disabled(!store.plan.active)
                if store.plan.officialAt != nil || store.account.isConnected {
                    Button("刷新官方额度") { Task { await store.account.refresh(manual: true) } }
                        .disabled(store.account.status == .checking)
                }
            }
            Button("检查数据源", action: showSources)
            Spacer(minLength: 0)
            Button("设置…") {
                AppPreferences.defaults.set(SettingsTab.general.rawValue, forKey: "settingsTab")
                openSettings()
            }
        }.font(.mono(10)).buttonStyle(.plain).foregroundStyle(Palette.accent)
    }

    private var coverageNote: String {
        if isChatGPT {
            return "点刷新可核对所选 Codex 目录的登录账户。直读和本机快照按同一账户与额度池取最新值。下方 Token 和金额来自本机日志；聊天与 Codex 的共用范围可在 ChatGPT 设置中核对。"
        }
        switch store.account.status {
        case .needsLogin:
            return "claude.ai 登录已过期，当前使用本机估算，不含网页与 App 对话。连接后可重新核对官方额度。"
        case .failed:
            return "官方额度读取失败，当前使用本机估算，不含网页与 App 对话。可刷新或重新连接。"
        default: break
        }
        if store.plan.officialFromDesktop {
            return "官方百分比来自 Claude 桌面快照，重置时间为估算；其余窗口保留各自来源。Token 与金额仅统计本机 Claude Code 记录。"
        }
        if store.plan.officialAt != nil {
            let limits = [store.plan.opusWeek.map { "Opus 周限额 " + Fmt.percent($0, digits: 0) },
                          store.plan.sonnetWeek.map { "Sonnet 周限额 " + Fmt.percent($0, digits: 0) }].compactMap { $0 }
            return "官方窗口含网页与 App 用量；其余窗口保留估算来源。Token 与金额仅统计本机 Claude Code 记录。" + limits.joined(separator: " · ")
        }
        return "当前为本机估算，不含网页与 App 对话；连接 claude.ai 可核对官方额度，或按 /usage 手动校准。API 等价金额不是订阅账单。"
    }
}
