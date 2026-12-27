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
    private var checkingAccount: Bool {
        isChatGPT && settings.codexEnabled && (store.verifyingCodexAccount || store.codexSwitchUnconfirmed)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            GlassCard(padding: DashboardColumns.allowanceInset, spacing: 8) {
                AllowanceLayout {
                    identity(now: context.date)
                } rows: {
                    if checkingAccount {
                        CodexAccountStatus()
                    } else {
                        quotaRows(now: context.date)
                    }
                } controls: {
                    controls
                }
                if isChatGPT, !store.verifyingCodexAccount, let issue = store.accountLimitError {
                    Label(issue, systemImage: "exclamationmark.circle")
                        .font(.mono(10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if expanded && !checkingAccount {
                    Divider().opacity(0.5)
                    details
                }
            }.fixedSize(horizontal: false, vertical: true)
                .interactionMotion(value: expanded)
        }
        .lensSheet(isPresented: $showHistory) { QuotaHistoryView(provider: settings.homeProvider) }
        .lensSheet(isPresented: $connecting) { ConnectClaudeSheet() }
        .popover(isPresented: $calibrating, arrowEdge: .bottom) { CalibrationPopover(status: store.plan) }
        .onChange(of: checkingAccount) { if checkingAccount { showHistory = false } }
    }

    private var allowanceTitle: String {
        guard !checkingAccount else { return tr("OpenAI 额度") }
        let reports = store.reportedQuotas
        return reports.count == 1 ? reports[0].title : tr("OpenAI 额度")
    }

    private func identity(now: Date) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(isChatGPT ? allowanceTitle : tr("Claude 套餐")).font(.mono(11, weight: .semibold))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if isChatGPT && settings.codexEnabled {
                    CodexAccountButton(now: now)
                        .help(checkingAccount ? tr("查看本机账户记录") : sourceNote(now: now))
                } else {
                    Text(sourceNote(now: now)).font(.mono(9)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 11) {
            Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                .buttonStyle(.plain).help(tr("查看额度时间线")).accessibilityLabel(tr("额度时间线"))
                .disabled(checkingAccount)
            Button { expanded.toggle() } label: {
                Label(expanded ? tr("收起") : tr("详情"), systemImage: expanded ? "chevron.up" : "chevron.down")
            }.font(.mono(10)).buttonStyle(.plain)
                .accessibilityLabel(expanded ? tr("收起额度详情") : tr("展开额度详情"))
                .disabled(checkingAccount)
            Button {
                Task {
                    if isChatGPT { await store.refreshAccountLimits() }
                    else { await store.reload() }
                }
            } label: {
                Group {
                    if isChatGPT && store.readingAccountLimits { ProgressView().controlSize(.mini) }
                    else { Image(systemName: "arrow.clockwise") }
                }.frame(width: 15, height: 15)
            }
            .buttonStyle(.plain)
            .disabled(isChatGPT ? store.readingAccountLimits || store.verifyingCodexAccount || !settings.codexEnabled || store.isDemo : store.isLoading)
            .help(isChatGPT ? tr("通过 Codex 读取当前账户额度") : tr("刷新本机记录"))
            .accessibilityLabel(isChatGPT ? tr("刷新账户额度") : tr("刷新额度记录"))
        }.fixedSize()
    }

    @ViewBuilder private func quotaRows(now: Date) -> some View {
        if isChatGPT {
            let reports = store.reportedQuotas
            if let account = store.currentAccountLimits, account.accountKey != nil, let cards = account.resetCredits,
               reports.allSatisfy({ $0.snapshot.windows.isEmpty }) {
                Button { showHistory = true } label: {
                    Label(tr("重置卡 · 可用 \(cards.availableCount) 张"), systemImage: "ticket")
                }
                .controlSize(.small)
                .help(tr("查看账户重置卡与使用记录"))
            } else if settings.codexEnabled, !reports.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(expanded ? reports : Array(reports.prefix(1))) { report in
                        if reports.count > 1 {
                            let label = report.isShared ? report.title : report.label
                            Text(expanded ? label + " · " + report.note(at: now) : label).font(.mono(10)).foregroundStyle(.secondary)
                        }
                        let windows = report.snapshot.windows
                        if windows.isEmpty {
                            Text(tr("未返回有效窗口")).font(.mono(10)).foregroundStyle(.secondary)
                        } else {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .top, spacing: 20) {
                                    ForEach(windows) { codexWindow($0, report: report, now: now).frame(minWidth: 173) }
                                }
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(windows) { codexWindow($0, report: report, now: now) }
                                }
                            }
                        }
                    }
                }
                .id(store.currentCodexCard?.id)
            } else {
                emptyState(settings.codexEnabled ? (store.currentAccountLimits == nil ? tr("暂无快照，可刷新账户额度") : tr("账户未返回额度池")) : tr("Codex 数据源已关闭"))
            }
        } else if store.plan.active && (store.plan.session != nil || store.plan.week != nil) {
            ClaudePaceGroup { session, weekly in
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 20) {
                        claudeWindow(tr("5 小时窗口"), store.plan.session, pace: session, resetKnown: true, now: now).frame(minWidth: 173)
                        claudeWindow(tr("每周额度"), store.plan.week, pace: weekly, resetKnown: store.plan.weekResetKnown, now: now).frame(minWidth: 173)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        claudeWindow(tr("5 小时窗口"), store.plan.session, pace: session, resetKnown: true, now: now)
                        claudeWindow(tr("每周额度"), store.plan.week, pace: weekly, resetKnown: store.plan.weekResetKnown, now: now)
                    }
                }
            }
        } else {
            emptyState(store.account.isConnected ? tr("暂无可用额度窗口") : tr("未连接官方额度 · 仅统计本机用量"))
        }
    }

    private func emptyState(_ text: String) -> some View {
        HStack(spacing: 12) {
            Text(text).font(.mono(11)).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button(tr("检查数据源"), action: showSources).controlSize(.small)
        }
    }

    private func windowStrip(_ title: String, share: Double?, basis: String, reset: String,
                             extra: String? = nil, expired: Bool = false, meterUsage: Double? = nil,
                             pacing: QuotaReading?, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(title).font(.mono(10.5, weight: .semibold)).lineLimit(1)
                if let share, !expired {
                    RollingNumber(Fmt.quotaPercentage(share), value: share, counting: Fmt.quotaPercentage)
                        .font(.mono(18, weight: .semibold)).monospacedDigit().lineLimit(1)
                }
                Text(expired ? tr("待更新") : basis).font(.mono(10)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
            if let share, !expired {
                MeterBar(fraction: share, color: meterColor(meterUsage ?? share), height: 3)
                    .quotaPaceTick(pacing, remaining: share, now: now, details: expanded)
                    .frame(maxWidth: 192)
            }
            if !reset.isEmpty { Text(reset).font(.mono(10)).foregroundStyle(.secondary).help(reset) }
            if expanded, let extra {
                RollingNumber(extra).font(.mono(9.5)).foregroundStyle(.secondary).lineLimit(1).help(extra)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func meterColor(_ share: Double?) -> Color {
        guard let share else { return .secondary }
        return share >= 0.9 ? Palette.critical : share >= 0.7 ? Palette.warning : StatusDot.labelColor
    }

    private func codexWindow(_ window: CodexQuota.Window, report: ReportedQuota, now: Date) -> some View {
        CodexQuotaOutlook(report: report, window: window, now: now, compact: true, expanded: expanded)
    }

    private func claudeWindow(_ title: String, _ window: PlanWindow?, pace: ClaudeQuotaPace?, resetKnown: Bool, now: Date) -> some View {
        let official = window?.source == .official
        let expired = (window?.end.map { $0 <= now } ?? false) ||
            (official && store.plan.officialAt.map { !(0..<3600).contains(now.timeIntervalSince($0)) } == true)
        let missing = store.plan.officialAt != nil ? tr("未上报") : tr("暂无活动")
        let basis = official ? tr("实测剩余") : window == nil ? missing : window?.share == nil ? tr("仅本机记录") : tr("估余")
        let missingReset = official && window?.end == nil
        let reset = missingReset ? tr("重置时间未上报") : expired ? tr("等待新读数")
            : resetKnown ? window?.end.map { tr("重置 ") + Fmt.quotaResetText($0) } ?? tr("暂无进行中的窗口") : tr("重置时间未知")
        let source = official && store.plan.officialFromDesktop && !missingReset ? tr("官方快照 · 重置估算")
            : window?.source.label ?? missing
        let detail = missingReset ? nil : window.map { tr("本机记录 ") + Fmt.money($0.cost) + " · " + Fmt.tokens($0.tokens) + tr(" tok · \($0.requests) 次") }
        let remaining = window?.share.map { min(1, max(0, 1 - $0)) }
        let note = expanded && !expired ? source + " · " + reset :
            official && store.plan.officialFromDesktop && !missingReset && !expired ? tr("预计") + reset : reset
        return VStack(alignment: .leading, spacing: 3) {
            windowStrip(title, share: expired ? nil : remaining, basis: basis,
                        reset: window == nil ? "" : note, extra: detail, expired: expired, meterUsage: window?.share,
                        pacing: store.claudePacingReading(window), now: now)
            if official && !expired { ClaudePaceReadout(pace: pace, compact: false) }
        }
    }

    private func sourceNote(now: Date) -> String {
        if isChatGPT {
            let reports = store.reportedQuotas
            guard settings.codexEnabled else { return tr("数据源已关闭") }
            guard let first = reports.first else {
                return store.currentAccountLimits.map { tr("账户直读 · ") + LiveStrip.ago(now.timeIntervalSince($0.observedAt)) } ?? tr("等待读数")
            }
            return reports.count == 1 ? first.note(at: now) : tr("\(reports.count) 个池 · ") + first.note(at: now)
        }
        if let at = store.plan.officialAt {
            if store.plan.officialFromCLI { return tr("Claude Code 快照 · ") + LiveStrip.ago(now.timeIntervalSince(at)) }
            return (store.plan.officialFromDesktop ? tr("桌面快照 · ") : tr("已核对 · ")) + LiveStrip.ago(now.timeIntervalSince(at))
        }
        return store.plan.active ? tr("本机估算") : tr("暂无套餐")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isChatGPT {
                let plan = store.reportedQuotas.first?.snapshot.planLabel ?? tr("套餐未识别")
                let reports = store.reportedQuotas
                let date = reports.map(\.snapshot.observedAt).max() ?? store.currentAccountLimits?.observedAt
                let account = store.currentCodexCard?.name
                Text(plan + (account.map { " · " + $0 } ?? "") + (date.map { tr(" · 读取于 ") + $0.formatted(date: .abbreviated, time: .standard) } ?? ""))
                    .font(.mono(10.5, weight: .medium)).foregroundStyle(.secondary)
            } else if store.plan.active {
                if let usage = store.account.usage, store.plan.opusWeek != nil || store.plan.sonnetWeek != nil {
                    ClaudePaceGroup(modelWindows: true) { opus, sonnet in
                        VStack(alignment: .leading, spacing: 6) {
                            if store.plan.opusWeek != nil, let value = usage.sevenDayOpus {
                                modelWeek("Opus", value, pace: opus)
                            }
                            if store.plan.sonnetWeek != nil, let value = usage.sevenDaySonnet {
                                modelWeek("Sonnet", value, pace: sonnet)
                            }
                        }
                    }
                }
                claudeValue
            }
            if let coverageNote {
                Text(coverageNote).font(.mono(10)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions
        }
    }

    private func modelReading(_ name: String) -> QuotaReading? {
        guard let usage = store.account.usage, !usage.fromDesktop, !usage.fromCLI,
              let account = store.account.chatScope else { return nil }
        let id = name == "Opus" ? "seven_day_opus" : "seven_day_sonnet"
        return WebQuotaHistory.readings(usage, account: account).first { $0.window == id }
    }

    private func modelWeek(_ name: String, _ value: OfficialUsage.Window, pace: ClaudeQuotaPace?) -> some View {
        let used = value.percent / 100, reset = value.resetsAt
        let now = Date.now
        let expired = reset.map { $0 <= now } == true ||
            store.plan.officialAt.map { !(0..<3600).contains(now.timeIntervalSince($0)) } == true
        let remaining = max(0, min(1, 1 - used))
        return HStack(spacing: 12) {
            Text(name + tr(" 每周剩余")).font(.mono(10.5, weight: .semibold))
                .frame(width: 96, alignment: .leading)
            if expired {
                Text(tr("待更新")).font(.mono(10)).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .trailing, spacing: 3) {
                    RollingNumber(Fmt.quotaPercentage(remaining), value: remaining, counting: Fmt.quotaPercentage)
                        .font(.mono(12, weight: .semibold)).monospacedDigit()
                    MeterBar(fraction: remaining, color: meterColor(used), height: 3)
                        .quotaPaceTick(modelReading(name), remaining: remaining, now: now, details: false)
                }.frame(width: 72)
                ClaudePaceReadout(pace: pace, compact: true)
                Spacer(minLength: 0)
                Text(reset.map { tr("重置 ") + Fmt.quotaResetText($0) } ?? tr("重置时间未上报"))
                    .font(.mono(10)).foregroundStyle(.secondary)
            }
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
        return status.label + (status.detected ? tr("（自动检测）") : "")
            + (status.monthlyPrice > 0 ? tr(" · 月费 ") + Fmt.money(status.monthlyPrice, digits: 0) : "")
    }

    private var valueLabel: String {
        let status = store.plan
        let multiple = status.monthlyPrice > 0 ? String(format: "%.1f×", status.multiple) : "—"
        return tr("API 等价对比 ") + Fmt.money(status.periodValue) + " · " + multiple + tr(" 订阅费 · ") + Fmt.span(status.period)
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 12) {
            if isChatGPT {
                Link(tr("官方用量 ↗"), destination: URL(string: "https://chatgpt.com/codex/settings/usage")!)
            } else {
                Button(tr("连接 claude.ai…")) { connecting = true }
                Button(tr("校准…")) { calibrating = true }.disabled(!store.plan.active)
                if store.account.isConnected {
                    Button(tr("刷新官方额度")) { Task { await store.account.refresh(manual: true) } }
                        .disabled(store.account.status == .checking)
                }
            }
            Button(tr("检查数据源"), action: showSources)
            Spacer(minLength: 0)
            Button(tr("设置…")) {
                AppPreferences.defaults.set(SettingsTab.general.rawValue, forKey: "settingsTab")
                openSettings()
            }
        }.font(.mono(10)).buttonStyle(.plain).foregroundStyle(Palette.accent)
    }

    private var coverageNote: String? {
        guard !isChatGPT else { return nil }
        if store.plan.officialFromCLI { return tr("Claude Code 状态栏上报的订阅窗口 · 随 CLI 回调更新") }
        switch store.account.status {
        case .needsLogin:
            return tr("claude.ai 登录已过期 · 当前为本机估算")
        case .failed:
            return tr("官方额度读取失败 · 可刷新或重新连接")
        default: break
        }
        if store.plan.officialFromDesktop {
            return tr("Claude 桌面额度快照 · 重置时间为估算")
        }
        if store.plan.officialAt != nil { return nil }
        return tr("当前为本机估算 · 未覆盖网页与 App 对话")
    }
}
