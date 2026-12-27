import SwiftUI
import Charts

/// A single native popover exposes the ledger, every quota pool and all active sessions.
struct MenuBarPanel: View {
    var onOpen: (() -> Void)? = nil
    var onSettings: (() -> Void)? = nil
    var onSession: ((ConsentSession) -> Void)? = nil
    var screen: () -> NSScreen? = { NSScreen.main }
    @ViewState private var height = preferredHeight
    static let preferredHeight: CGFloat = 510
    // Reserve room for longer labels without moving the panel when the model or cost changes.
    static let width: CGFloat = AppLanguage.current.defaultUnits == .western ? 414 : 370
    @ViewState private var presentedAt = Date.now
    @ViewState private var quotaDetails = false
    @ViewState private var viewingCodexAccounts = false
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @ViewState private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Environment(\.motionDisabled) private var motionDisabled
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ScrollViewReader { scroll in
            VStack(alignment: .leading, spacing: 8) {
                header {
                    scroll.scrollTo("menu-sessions", anchor: .top)
                }
                .transaction { $0.animation = nil; $0.disablesAnimations = true }
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        if !store.waitingAgents.isEmpty {
                            panelSection {
                                ConsentList(openSession: openSession, scrollsInternally: false,
                                            title: tr("等你确认") + " · " + tr("全部来源"), visibleSessions: store.waitingAgents)
                            }.id("menu-sessions")
                        }
                        ReplyInbox(compact: true, onOpen: openSession)
                        panelSection {
                            if pulseMatchesScope {
                                todayBlock
                                vendorBar
                            } else {
                                emptyState(tr("正在读取") + store.scope.label + tr("今日用量"), symbol: "chart.bar")
                            }
                        }
                        panelSection {
                            if pulseMatchesScope {
                                liveBlock
                            } else {
                                Text(tr("正在读取 ") + store.scope.label + tr(" 实时用量"))
                                    .font(.mono(10)).foregroundStyle(.secondary).frame(minHeight: 29)
                            }
                        }
                        panelSection { quotaBlock }
                            .interactionMotion(value: viewingCodexAccounts)
                            .onChange(of: settings.homeProvider) {
                                quotaDetails = false
                                viewingCodexAccounts = false
                            }
                            .onChange(of: settings.codexEnabled) { viewingCodexAccounts = false }
                            .onDisappear { viewingCodexAccounts = false }
                            .task(id: settings.homeProvider) {
                                if !store.isDemo, settings.homeProvider == .deepseek { await settings.refreshDeepSeekBalance(manual: false) }
                            }
                        panelSection { trendSummary }
                        if !scopedSessions.isEmpty || (store.waitingAgents.isEmpty && store.replies.items.isEmpty) {
                            panelSection { sessionsBlock }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 1)
                }
                .scrollContentBackground(.hidden)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(13)
        .buttonStyle(LensActionStyle())
        .environment(\.boostCounting, store.boost.enabled)
        .environment(\.motionDisabled, motionDisabled || lowPower)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        .onAppear {
            presentedAt = .now
            height = Self.height(on: screen()?.visibleFrame.height)
        }
        // The popover owns one adaptive material across its arrow and its body, including
        // the native accessibility fallback. Give its one scrolling column a finite viewport.
        .frame(width: Self.width, height: height)
    }

    private func panelSection<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .lensSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    static func height(on screenHeight: CGFloat?) -> CGFloat {
        min(preferredHeight, max(120, (screenHeight ?? 640) - 32))
    }

    private var scopedSessions: [AgentSignal] {
        store.scopedActiveAgents.filter { $0.phase != .waiting }
    }

    @ViewBuilder private var sessionsBlock: some View {
        let sessions = scopedSessions
        if sessions.isEmpty {
            let loading = (store.scope == .all || store.scope == .vendor(.openai)) && store.readingCodexSessions
            Label(loading ? tr("正在读取会话") : store.scope.label + tr(" · 暂无活动会话"), systemImage: "terminal")
                .font(.mono(10)).foregroundStyle(.secondary)
        } else {
            ConsentList(openSession: openSession, scrollsInternally: false,
                        title: tr("运行中的会话 · ") + store.scope.label, visibleSessions: sessions)
        }
    }

    @ViewBuilder
    private var quotaBlock: some View {
        switch settings.homeProvider {
        case .chatgpt:
            // The status item already owns a transient NSPopover. Keep editing in
            // its key window and reuse its scroll view instead of opening a child.
            if settings.codexEnabled && viewingCodexAccounts {
                CodexAccountPopover(onClose: { viewingCodexAccounts = false })
                    .transition(.opacity)
            } else {
                codexPlanBlock.transition(.opacity)
            }
        case .claude:
            let profiles = ExtraClaudeQuotaRows.profiles(in: store)
            if store.plan.active { planBlock }
            else if profiles.isEmpty { emptyState(tr("暂无 Claude 套餐额度"), symbol: "gauge.with.dots.needle.50percent") }
            if !profiles.isEmpty {
                if store.plan.active { Divider() }
                ExtraClaudeQuotaRows(homes: profiles)
            }
        case .antigravity:
            AntigravityAllowance(showsHistory: false)
        case .deepseek:
            HStack {
                sectionTitle(tr("DeepSeek 余额"), trailing: settings.deepSeekBalanceAt?.formatted(date: .omitted, time: .shortened))
                if !store.isDemo, settings.hasDeepSeekKey {
                    Button { Task { await settings.refreshDeepSeekBalance(manual: true) } } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).disabled(settings.refreshingDeepSeekBalance).accessibilityLabel(tr("刷新 DeepSeek 余额"))
                }
            }
            if let balance = settings.deepSeekBalance, !balance.balance_infos.isEmpty {
                ForEach(balance.balance_infos, id: \.currency) { row in
                    HStack {
                        Text(row.currency).foregroundStyle(.secondary)
                        Spacer()
                        RollingNumber(row.total_balance, value: Double(row.total_balance)).fontWeight(.semibold)
                    }.font(.mono(13))
                }
            } else if settings.deepSeekError == nil {
                emptyState(settings.hasDeepSeekKey ? tr("点击刷新以读取余额") : tr("可在设置中添加 DeepSeek API Key"), symbol: "creditcard")
            }
            if let error = settings.deepSeekError { emptyState(error, symbol: "exclamationmark.circle") }
        }
    }

    private func emptyState(_ message: String, symbol: String) -> some View {
        Label(message, systemImage: symbol)
            .font(.mono(10.5)).foregroundStyle(.secondary)
    }

    private func openSession(_ destination: ConsentSession) {
        if let onSession { onSession(destination) } else { openWindow(value: destination) }
    }

    // MARK: Header

    private func header(showSessions: @escaping () -> Void) -> some View {
        let last = pulseMatchesScope ? LiveReading(last: store.pulse.last, boost: store.boost).date : nil
        let waiting = store.waitingAgents
        return HStack(spacing: 7) {
            Button(action: open) {
                HStack(spacing: 6) {
                    AppIconView().frame(width: 18, height: 18)
                    Text("Token Lens").font(.mono(12.5, weight: .semibold)).fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("打开 Token Lens 控制台"))
            .help(tr("打开控制台"))
            if let first = waiting.first {
                Button {
                    if waiting.count == 1 { openSession(first.destination) }
                    else { showSessions() }
                } label: {
                    Label(waiting.count == 1 ? tr("等你确认") : tr("\(waiting.count) 个待确认"),
                          systemImage: "hand.raised.fill")
                        .font(.mono(10, weight: .semibold))
                        .foregroundStyle(Palette.warning)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityHint(tr("打开待确认的会话"))
            } else {
                // An explicit timeline may replay its previous entry when the popover reopens.
                // Schedule the next boundary, but always evaluate the badge against the wall clock.
                TimelineView(.explicit(StatusDot.refreshDates(last: last, presentedAt: presentedAt))) { _ in
                    let live = StatusDot.isLive(last, at: .now)
                    HStack(spacing: 2) {
                        StatusDot(active: live, boosted: store.boost.enabled)
                        LiveStatusLabel(active: live, boosted: store.boost.enabled)
                    }
                }
            }
            Spacer(minLength: 2)
            providerPicker
            if let u = store.lastUpdated {
                ViewThatFits(in: .horizontal) {
                    Text(u.formatted(date: .omitted, time: .shortened)).font(.mono(10)).foregroundStyle(.secondary)
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(-1)
            }
            Menu {
                Button(tr("打开 Token Lens")) { open() }.keyboardShortcut("o")
                if !settings.hudEnabled {
                    Button(tr("开启桌面浮条")) { settings.hudEnabled = true }
                }
                Button(store.scope == .all ? tr("仅看 ") + settings.homeProvider.label : tr("查看全部来源合计")) {
                    store.selectScope(store.scope == .all ? settings.homeProvider.scope : .all)
                }
                Button(store.isLoading ? tr("正在读取记录…") : tr("刷新本机记录")) { Task { await store.reload() } }
                    .keyboardShortcut("r").disabled(store.isLoading)
                    .help(tr("重新扫描本机日志，不会主动请求新的服务端额度"))
                if settings.homeProvider == .chatgpt, settings.codexEnabled {
                    Button(store.readingAccountLimits ? tr("正在核对账户额度…") : tr("核对账户额度")) {
                        Task { await store.refreshAccountLimits() }
                    }.disabled(store.readingAccountLimits || store.isDemo)
                }
                Button(tr("设置…")) {
                    if let onSettings { onSettings() } else { NSApp.activate(); openSettings() }
                }.keyboardShortcut(",")
                Button(tr("检查更新…")) { SoftwareUpdatePanel.show() }
                Divider()
                Button(tr("退出 Token Lens")) { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 14))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(tr("菜单栏操作"))
            .help(tr("打开、刷新、设置、检查更新、退出"))
        }
    }

    private var providerPicker: some View {
        HStack(spacing: 2) {
            ForEach(HomeProvider.allCases) { provider in
                let selected = settings.homeProvider == provider && store.scope == provider.scope
                MenuProviderButton(provider: provider, selected: selected) { next in
                    settings.homeProvider = next
                    // Pressing the current provider also clears a custom dashboard scope.
                    store.selectScope(next.scope)
                }
                .frame(width: 26, height: 25)
                .background { if selected { Capsule().fill(.primary.opacity(0.13)) } }
            }
        }
        .padding(2)
        .lensSurface(in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("切换用量来源"))
    }

    // MARK: Today

    private var todayBlock: some View {
        let t = store.scopedToday
        let (number, unit) = Fmt.compactParts(Double(t.total))
        let yesterday = store.lastWeek.dropLast().last?.totals
        return HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("今日 Token · ") + store.scope.label).font(.mono(10, weight: .semibold)).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    RollingNumber(store.boost.enabled ? Fmt.tokens(t.total) : number, value: Double(t.total), counting: Fmt.compact)
                        .font(.mono(34, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    if !store.boost.enabled || unit.isEmpty {
                        Text(unit.isEmpty ? "tok" : unit).font(.mono(15, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                // A whole day vs part of today reads as a drop every morning; show yesterday's total instead.
                if let y = yesterday, y.total > 0 {
                    RollingNumber(tr("昨天 ") + Fmt.tokens(y.total) + " · " + Fmt.coveredMoney(y))
                        .font(.mono(10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 8)
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 3) {
                stat(tr("费用"), Fmt.coveredMoney(t), t.amount.entirelyUnpriced ? nil : t.cost) { Fmt.coveredMoney(t, value: $0) }
                stat(tr("请求"), Fmt.exact(t.requests), Double(t.requests)) { Fmt.exact(Int($0.rounded())) }
                stat(tr("命中"), Fmt.percent(t.hitRate, digits: 0), t.hitRate) { Fmt.percent($0, digits: 0) }
                stat(tr("节省"), Fmt.coveredMoney(t, value: t.saved), t.amount.entirelyUnpriced ? nil : t.saved) { Fmt.coveredMoney(t, value: $0) }
            }
        }
    }

    private func stat(_ label: String, _ value: String, _ numeric: Double?, counting: @escaping (Double) -> String) -> some View {
        GridRow {
            Text(label).font(.mono(10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.83)
            RollingNumber(value, value: numeric, counting: counting)
                .font(.mono(11.5, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.82).layoutPriority(1).help(value)
        }
    }

    private var todaySources: [(Vendor, Int)] {
        let tokens = store.lastWeek.last?.tokensByVendor ?? [:]
        return Vendor.allCases.compactMap { vendor -> (Vendor, Int)? in
            guard let value = tokens[vendor], value > 0 else { return nil }
            return (vendor, value)
        }.sorted { $0.1 == $1.1 ? $0.0.rawValue < $1.0.rawValue : $0.1 > $1.1 }
    }

    private func sourceMeter(_ parts: [(Vendor, Int)], total: Int) -> some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(parts, id: \.0) { vendor, tokens in
                    vendor.color.frame(width: geo.size.width * CGFloat(tokens) / CGFloat(max(1, total)))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    private var vendorBar: some View {
        let today = store.lastWeek.last
        let parts = todaySources
        let total = parts.reduce(0) { $0 + $1.1 }
        return VStack(alignment: .leading, spacing: 4) {
            if parts.isEmpty {
                emptyState(tr("今天还没有来源记录"), symbol: "chart.bar")
            } else {
                sourceMeter(parts, total: total)
                ForEach(parts, id: \.0) { vendor, tokens in
                    HStack(spacing: 5) {
                        Swatch(color: vendor.color, size: 6)
                        Text(vendor.label)
                        Text(Fmt.percent(Double(tokens) / Double(total), digits: 0)).foregroundStyle(.secondary)
                        Spacer(minLength: 6)
                        RollingNumber(Fmt.tokens(tokens), value: Double(tokens)).fontWeight(.medium)
                        if let amount = today?.costByVendor[vendor] {
                            RollingNumber(Fmt.coveredMoney(amount), value: amount.entirelyUnpriced ? nil : amount.value)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.mono(10).monospacedDigit()).lineLimit(1)
                }
            }
        }
    }

    // MARK: Plan

    private var codexPlanBlock: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let reports = store.reportedQuotas
            if settings.codexEnabled && (store.verifyingCodexAccount || store.codexSwitchUnconfirmed) {
                VStack(alignment: .leading, spacing: 6) {
                    CodexAccountButton(now: context.date) { viewingCodexAccounts = true }
                    CodexAccountStatus(showsRetry: true)
                }
            } else if settings.codexEnabled && !reports.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(reports) { report in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                if report.id == reports.first?.id {
                                    Text(report.title).font(.mono(10, weight: .semibold))
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                    CodexAccountButton(now: context.date) { viewingCodexAccounts = true }
                                        .help(report.note(at: context.date))
                                    Button { quotaDetails.toggle() } label: {
                                        Image(systemName: quotaDetails ? "chevron.up" : "chevron.down")
                                    }.buttonStyle(.plain).accessibilityLabel(quotaDetails ? tr("收起额度详情") : tr("展开额度详情"))
                                } else {
                                    sectionTitle(report.title, trailing: report.note(at: context.date))
                                }
                            }
                            if quotaDetails && report.id == reports.first?.id {
                                Text([report.snapshot.planLabel, report.note(at: context.date)]
                                    .filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.mono(10)).foregroundStyle(.secondary)
                            }
                            if report.snapshot.windows.isEmpty {
                                Text(tr("未返回有效窗口")).font(.mono(10)).foregroundStyle(.secondary)
                            } else {
                                // Retain every reported window and wrap extra pools inside the popover.
                                let columns = report.snapshot.windows.count == 1 ? GridItem.Size.flexible() : .adaptive(minimum: 154)
                                LazyVGrid(columns: [GridItem(columns, spacing: 10, alignment: .topLeading)],
                                          alignment: .leading, spacing: 8) {
                                    ForEach(report.snapshot.windows) { window in
                                        CodexQuotaOutlook(report: report, window: window, now: context.date,
                                                          compact: true, expanded: quotaDetails, explainsForecast: false, menu: true)
                                    }
                                }
                                .id(report.snapshot.accountKey)
                            }
                        }
                    }
                }
                .interactionMotion(value: quotaDetails)
            } else {
                if settings.codexEnabled {
                    CodexAccountButton(now: context.date) { viewingCodexAccounts = true }
                }
                emptyState(settings.codexEnabled ? tr("暂无 Codex 额度快照") : tr("Codex 数据源已停用"),
                           symbol: "gauge.with.dots.needle.50percent")
            }
        }
    }

    private var planBlock: some View {
        let p = store.plan
        return VStack(alignment: .leading, spacing: 6) {
            sectionTitle("CLAUDE " + p.label.uppercased(), trailing: p.multiple >= 1 ? String(format: tr("本期 %.1f× 订阅费"), locale: AppLanguage.displayLocale, p.multiple) : nil, numeric: p.multiple)
            TimelineView(.periodic(from: .now, by: 60)) { context in
                ClaudePaceGroup { session, weekly in
                    HStack(alignment: .top, spacing: 12) {
                        gauge(tr("5 小时"), p.session, pace: session, now: max(.now, context.date))
                        gauge(tr("本周"), p.week, pace: weekly, now: max(.now, context.date))
                    }
                }
            }
        }
    }

    private func gauge(_ title: String, _ w: PlanWindow?, pace: ClaudeQuotaPace?, now: Date) -> some View {
        let expired = w?.end.map { $0 <= now } == true ||
            (w?.source == .official && store.plan.officialAt.map { !(0..<3600).contains(now.timeIntervalSince($0)) } == true)
        let remaining = w?.share.map { max(0, min(1, 1 - $0)) }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(title).font(.mono(11, weight: .semibold))
                if let remaining, !expired {
                    RollingNumber(Fmt.quotaPercentage(remaining), value: remaining, counting: Fmt.quotaPercentage)
                        .font(.mono(17, weight: .semibold)).monospacedDigit()
                    Text(w?.source == .official ? tr("实测剩余") : tr("估余")).font(.mono(10)).foregroundStyle(.secondary)
                }
            }
            if expired {
                Text(tr("待更新")).font(.mono(10)).foregroundStyle(.secondary)
            } else if let remaining {
                MeterBar(fraction: remaining, color: remaining <= 0.1 ? Palette.critical :
                    (remaining <= 0.3 ? Palette.warning : StatusDot.labelColor), height: 3)
                    .quotaPaceTick(store.claudePacingReading(w), remaining: remaining, now: now, details: false)
                let resetLabel = w?.source == .official && store.plan.officialFromDesktop ? tr("预计重置 ") : tr("重置 ")
                Text(w?.end.map { resetLabel + Fmt.quotaResetText($0) } ?? tr("重置时间未上报"))
                    .font(.mono(10)).foregroundStyle(.secondary)
                if w?.source == .official { ClaudePaceReadout(pace: pace, compact: true) }
            } else {
                Text(w != nil ? tr("仅本机记录") : store.plan.officialAt == nil ? tr("暂无活动") : tr("未上报"))
                    .font(.mono(10)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Live

    // Scope changes immediately; its background aggregate arrives later.
    private var pulseMatchesScope: Bool {
        store.snapshot.client == store.scope.client && store.snapshot.vendor == store.scope.vendor
    }

    private var liveBlock: some View {
        let p = store.pulse
        let reading = LiveReading(last: p.last, boost: store.boost)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("速率 · ") + (store.scope.label)).font(.mono(10)).foregroundStyle(.secondary)
                HStack(spacing: 3) {
                    RollingNumber(Fmt.tokens(p.ratePerMinute) + "/min", value: Double(p.ratePerMinute),
                                  counting: { Fmt.tokens(Int($0.rounded())) + "/min" })
                        .font(.mono(12, weight: .semibold)).monospacedDigit()
                    RateDirectionMark(sample: RateArrowSample(direction: p.rateDirection, rate: p.ratePerMinute))
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            Sparkline(values: p.perMinute).frame(height: 24)
            VStack(alignment: .trailing, spacing: 2) {
                FittingModelName(name: reading.model ?? tr("暂无请求")).font(.mono(10.5, weight: .medium))
                TimelineView(.periodic(from: reading.date ?? .now, by: reading.interval)) { _ in
                    let age = reading.date == nil ? "" : reading.age(at: .now) + " · "
                    Text(age + tr("\(p.requestsLastHour) 次/时"))
                        .font(.mono(10)).foregroundStyle(.secondary).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: 126, alignment: .trailing)
        }
    }

    // MARK: Week & month

    @ViewBuilder private var trendSummary: some View {
        if pulseMatchesScope { weekBlock }
        else { emptyState(tr("正在读取") + store.scope.label + tr("近 7 天用量"), symbol: "chart.bar") }
        if pulseMatchesScope && store.pricingIsCurrent { monthBlock }
        else { Text(tr("正在更新本月费用")).font(.caption).foregroundStyle(.secondary) }
    }

    private var weekBlock: some View {
        let start = store.lastWeek.first?.date ?? Calendar.current.startOfDay(for: .now)
        let last = store.lastWeek.last?.date ?? start
        let end = Calendar.current.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86400)
        let weekTokens = store.lastWeek.reduce(0) { $0 + $1.tokens }
        let weekAmount = store.lastWeek.reduce(into: PricedAmount()) { $0.merge($1.totals.amount) }
        return VStack(alignment: .leading, spacing: 6) {
            sectionTitle(tr("近 7 天 · ") + store.scope.label, trailing: Fmt.tokens(weekTokens) + " · " + Fmt.coveredMoney(weekAmount), numeric: Double(weekTokens))
            Chart(store.lastWeek) { b in
                ForEach(Vendor.allCases) { v in
                    if let tokens = b.tokensByVendor[v], tokens > 0 {
                        BarMark(x: .value(tr("日"), b.date, unit: .day), y: .value("Token", tokens), width: .ratio(0.55))
                            .foregroundStyle(by: .value(tr("来源"), v.label))
                            .cornerRadius(2)
                    }
                }
            }
            .chartForegroundStyleScale(domain: Vendor.allCases.map(\.label), range: Vendor.allCases.map(\.color))
            .chartLegend(.hidden)
            .chartXScale(domain: start...end)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.narrow).locale(AppLanguage.displayLocale), centered: true).font(.mono(9))
                }
            }
            .frame(height: 48)
        }
    }

    private var monthBlock: some View {
        let global = store.scope == .all
        let m = global ? store.month : MonthBudget(amount: store.scopedMonth.amount)
        return HStack {
            Text(tr("本月 · ") + store.scope.label).font(.mono(10)).foregroundStyle(.secondary)
            RollingNumber(Fmt.coveredMoney(m.amount), value: m.amount.entirelyUnpriced ? nil : m.spent)
                .font(.mono(12, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
            Spacer()
            if let forecast = m.forecast {
                RollingNumber(tr("月底预计 ") + Fmt.money(forecast), value: forecast)
                    .font(.mono(10)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private func sectionTitle(_ title: String, trailing: String?, numeric: Double? = nil) -> some View {
        HStack {
            Text(title).font(.mono(9.5, weight: .bold)).kerning(1.1).foregroundStyle(.secondary)
            Spacer()
            if let trailing {
                Group {
                    if let numeric { RollingNumber(trailing, value: numeric) }
                    else { Text(trailing) }
                }.font(.mono(10).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
            }
        }
    }

    private func open() {
        if let onOpen { onOpen(); return }
        openWindow(id: "dashboard")
        WindowKeeper.shared.bringForward()
    }
}

extension UsageScope {
    func includesSession(_ signal: AgentSignal) -> Bool {
        switch self {
        case .all: return true
        case .antigravity: return signal.client == .antigravity
        case .vendor(let vendor):
            switch signal.client {
            case .antigravity: return signal.antigravity?.vendor == vendor
            case .claudeCode, .chat: return vendor == .anthropic
            case .codex: return vendor == .openai
            case .harness: return vendor == .deepseek
            }
        }
    }
}

/// The system button handles keyboard focus, tooltips and VoiceOver. Selection is
/// drawn behind the artwork because AppKit tints selected image-only segments.
private struct MenuProviderButton: NSViewRepresentable {
    let provider: HomeProvider
    let selected: Bool
    let choose: (HomeProvider) -> Void

    func makeNSView(context: Context) -> MenuProviderControl {
        let button = MenuProviderControl()
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.title = ""
        button.imageScaling = .scaleProportionallyDown
        button.setAccessibilityRole(.radioButton)
        button.target = button
        button.action = #selector(MenuProviderControl.press)
        return button
    }

    func updateNSView(_ button: MenuProviderControl, context: Context) {
        button.provider = provider
        button.choose = choose
        button.image = ProviderMarks.image(for: provider)
        button.imagePosition = .imageOnly
        button.toolTip = provider.label
        button.setAccessibilityLabel(provider.label)
        button.setAccessibilityValue(selected ? 1 : 0)
    }
}

final class MenuProviderControl: NSButton {
    var provider: HomeProvider = .chatgpt
    var choose: ((HomeProvider) -> Void)?

    @objc func press() { choose?(provider) }
}
