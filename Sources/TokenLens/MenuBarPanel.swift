import SwiftUI
import Charts

enum MenuPanelSection: String, CaseIterable {
    case quota = "额度"
    case sources = "来源"
    case trends = "趋势"
    case sessions = "会话"
}

/// SwiftUI's segmented picker fits its titles on macOS. Let AppKit distribute the entire
/// popover width equally while preserving its arrow-key navigation and accessibility roles.
private struct MenuSectionPicker: NSViewRepresentable {
    @Binding var selection: MenuPanelSection

    final class Coordinator: NSObject {
        var selection: Binding<MenuPanelSection>
        init(_ selection: Binding<MenuPanelSection>) { self.selection = selection }

        @objc func selectSegment(_ sender: NSSegmentedControl) {
            let options = MenuPanelSection.allCases
            guard options.indices.contains(sender.selectedSegment) else { return }
            selection.wrappedValue = options[sender.selectedSegment]
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($selection) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let view = NSSegmentedControl(labels: MenuPanelSection.allCases.map(\.rawValue), trackingMode: .selectOne,
                                      target: context.coordinator, action: #selector(Coordinator.selectSegment(_:)))
        view.segmentDistribution = .fillEqually
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setAccessibilityLabel("面板视图")
        return view
    }

    func updateNSView(_ view: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        if let index = MenuPanelSection.allCases.firstIndex(of: selection), view.selectedSegment != index {
            view.selectedSegment = index
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: nsView.intrinsicContentSize.height)
    }
}

/// Keep the day's total and the live rate in the same place while browsing the panel.
struct MenuBarPanel: View {
    var onOpen: (() -> Void)? = nil
    var onSettings: (() -> Void)? = nil
    var onSession: ((ConsentSession) -> Void)? = nil
    @ViewState var section: MenuPanelSection = .quota
    @ViewState private var presentedAt = Date.now
    @ViewState private var selectedQuotaPool = ""
    @ViewState private var showQuotaDetails = false
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @ViewState private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Environment(\.motionDisabled) private var motionDisabled
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
                .onAppear { presentedAt = .now }
                .transaction { $0.animation = nil; $0.disablesAnimations = true }
            todayBlock
            liveBlock
            Divider()
            MenuSectionPicker(selection: $section)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
            sectionBody
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: 148, alignment: .topLeading)
                .clipped()
                .interactionMotion(value: section)
        }
        .padding(14)
        .environment(\.boostCounting, store.boost.enabled)
        .environment(\.motionDisabled, motionDisabled || lowPower)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        .tint(store.boost.enabled ? BoostStyle.accent : nil)
        .frame(width: 354)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var sectionBody: some View {
        // Scrolling stays inside the current section even for long lists or expanded readings.
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch section {
                case .quota: quotaBlock
                case .sources: vendorBar
                case .trends:
                    weekBlock
                    Divider()
                    if store.pricingIsCurrent { monthBlock }
                    else { Text("正在更新本月费用").font(.caption).foregroundStyle(.secondary) }
                case .sessions:
                    if store.activeAgents.isEmpty {
                        emptyState("暂无运行中的会话", symbol: "terminal")
                    } else {
                        ConsentList(sessions: store.activeAgents, openSession: openSession, scrollsInternally: false)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 1)
        }
        .scrollBounceBehavior(.basedOnSize)
        .id(section)
        .transition(.opacity)
    }

    @ViewBuilder
    private var quotaBlock: some View {
        switch settings.homeProvider {
        case .chatgpt: codexPlanBlock
        case .claude:
            if store.plan.active { planBlock }
            else { emptyState("暂无 Claude 套餐额度", symbol: "gauge.with.dots.needle.50percent") }
        case .antigravity:
            if let snapshot = store.antigravityQuota, !snapshot.buckets.isEmpty {
                sectionTitle("Antigravity 额度", trailing: nil)
                AntigravityQuotaRows(snapshot: snapshot)
            } else { emptyState("暂无 Antigravity 额度快照", symbol: "gauge.with.dots.needle.50percent") }
        case .deepseek:
            if let balance = settings.deepSeekBalance, !balance.balance_infos.isEmpty {
                sectionTitle("DeepSeek 余额", trailing: settings.deepSeekBalanceAt?.formatted(date: .omitted, time: .shortened))
                ForEach(balance.balance_infos, id: \.currency) { row in
                    HStack {
                        Text(row.currency).foregroundStyle(.secondary)
                        Spacer()
                        RollingNumber(row.total_balance, value: Double(row.total_balance)).fontWeight(.semibold)
                    }.font(.mono(13))
                }
            } else { emptyState("暂无 DeepSeek 余额读数", symbol: "creditcard") }
        }
    }

    private func emptyState(_ message: String, symbol: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 19)).accessibilityHidden(true)
            Text(message).font(.mono(11))
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: 120)
    }

    private func openSession(_ destination: ConsentSession) {
        if let onSession { onSession(destination) } else { openWindow(value: destination) }
    }

    // MARK: Header

    private var header: some View {
        let last = LiveReading(last: store.pulse.last, boost: store.boost).date
        let waiting = store.waitingAgents
        return HStack(spacing: 7) {
            Button(action: open) {
                HStack(spacing: 6) {
                    AppIconView().frame(width: 18, height: 18)
                    Text("Token Lens").font(.mono(12.5, weight: .semibold))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开 Token Lens 控制台")
            .help("打开控制台")
            if let first = waiting.first {
                Button {
                    if waiting.count == 1 { openSession(first.destination) }
                    else { section = .sessions }
                } label: {
                    Label(waiting.count == 1 ? "等你确认" : "\(waiting.count) 个待确认",
                          systemImage: "hand.raised.fill")
                        .font(.mono(10, weight: .semibold))
                        .foregroundStyle(Palette.warning)
                }
                .buttonStyle(.plain)
                .accessibilityHint("打开待确认的会话")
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
            Spacer()
            if let u = store.lastUpdated {
                Text(u.formatted(date: .omitted, time: .shortened)).font(.mono(10)).foregroundStyle(.secondary)
            }
            Menu {
                Button("打开 Token Lens") { open() }.keyboardShortcut("o")
                Button(store.isLoading ? "正在读取记录…" : "刷新本机记录") { Task { await store.reload() } }
                    .keyboardShortcut("r").disabled(store.isLoading)
                    .help("重新扫描本机日志，不会主动请求新的服务端额度")
                if settings.homeProvider == .chatgpt, settings.codexEnabled {
                    Button(store.readingAccountLimits ? "正在核对账户额度…" : "核对账户额度") {
                        Task { await store.refreshAccountLimits() }
                    }.disabled(store.readingAccountLimits || store.isDemo)
                }
                Button("设置…") {
                    if let onSettings { onSettings() } else { NSApp.activate(); openSettings() }
                }.keyboardShortcut(",")
                Divider()
                Button("退出 Token Lens") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 14))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("菜单栏操作")
            .help("打开、刷新、设置、退出")
        }
    }

    // MARK: Today

    private var todayBlock: some View {
        let t = store.today
        let (number, unit) = Fmt.compactParts(Double(t.total))
        let yesterday = store.lastWeek.dropLast().last?.totals
        return HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text("今日 Token · 全部来源").font(.mono(10, weight: .semibold)).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    RollingNumber(store.boost.enabled ? Fmt.tokens(t.total) : number, value: Double(t.total), counting: Fmt.compact)
                        .font(.mono(34, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    if !store.boost.enabled || unit.isEmpty {
                        Text(unit.isEmpty ? "tok" : unit).font(.mono(15, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                // A whole day vs part of today reads as a drop every morning; show yesterday's total instead.
                if let y = yesterday, y.total > 0 {
                    RollingNumber("昨天 " + Fmt.tokens(y.total) + " · " + Fmt.coveredMoney(y))
                        .font(.mono(10)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 3) {
                stat("费用", Fmt.coveredMoney(t), t.amount.entirelyUnpriced ? nil : t.cost) { Fmt.coveredMoney(t, value: $0) }
                stat("请求", "\(t.requests) 次", Double(t.requests)) { String(Int($0.rounded())) + " 次" }
                stat("命中", Fmt.percent(t.hitRate, digits: 0), t.hitRate) { Fmt.percent($0, digits: 0) }
                stat("节省", Fmt.coveredMoney(t, value: t.saved), t.amount.entirelyUnpriced ? nil : t.saved) { Fmt.coveredMoney(t, value: $0) }
            }
        }
    }

    private func stat(_ label: String, _ value: String, _ numeric: Double?, counting: @escaping (Double) -> String) -> some View {
        GridRow {
            Text(label).font(.mono(10)).foregroundStyle(.secondary)
            RollingNumber(value, value: numeric, counting: counting).font(.mono(11.5, weight: .semibold)).monospacedDigit().lineLimit(1)
        }
    }

    /// Draw the segments without minimum widths so even a very small share cannot overflow the bar.
    private var vendorBar: some View {
        let today = store.lastWeek.last
        let parts = Vendor.allCases.compactMap { v -> (Vendor, Int)? in
            let n = today?.tokensByVendor[v] ?? 0
            return n > 0 ? (v, n) : nil
        }
        let total = max(1, parts.reduce(0) { $0 + $1.1 })
        return VStack(alignment: .leading, spacing: 9) {
            sectionTitle("今日来源", trailing: parts.isEmpty ? nil : "Token · API 等价")
            if parts.isEmpty {
                emptyState("今天还没有用量记录", symbol: "chart.bar")
            } else {
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(parts, id: \.0) { v, n in
                            v.color.frame(width: geo.size.width * CGFloat(n) / CGFloat(total))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 5)
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 9) {
                ForEach(parts, id: \.0) { v, n in
                    HStack(spacing: 4) {
                        Swatch(color: v.color, size: 6)
                        Text(v.label).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        RollingNumber(Fmt.tokens(n), value: Double(n)).fontWeight(.medium)
                        if let amount = today?.costByVendor[v] {
                            RollingNumber(Fmt.coveredMoney(amount), value: amount.entirelyUnpriced ? nil : amount.value).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                }
            }
            .font(.mono(10).monospacedDigit())
        }
    }

    // MARK: Plan

    private var codexPlanBlock: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 7) {
                let reports = store.reportedQuotas
                if settings.codexEnabled, let report = reports.first(where: { $0.id == selectedQuotaPool }) ?? reports.first {
                    if reports.count > 1 {
                        HStack {
                            Picker("额度池", selection: Binding(get: { report.id }, set: { selectedQuotaPool = $0 })) {
                                ForEach(reports) { Text($0.title).tag($0.id) }
                            }.labelsHidden().controlSize(.small).fixedSize()
                            Spacer()
                            Text(report.snapshot.planLabel).font(.mono(10)).foregroundStyle(.secondary)
                        }
                    } else {
                        sectionTitle(report.title, trailing: report.snapshot.planLabel)
                    }
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(report.snapshot.windows) { window in
                            CodexQuotaOutlook(report: report, window: window, now: context.date,
                                              expanded: showQuotaDetails, explainsForecast: false)
                        }
                    }
                    HStack {
                        Text((report.snapshot.windows.isEmpty ? "未返回有效窗口 · " : "") + report.note(at: context.date))
                            .font(.mono(9.5)).foregroundStyle(.secondary)
                        Spacer(minLength: 6)
                        if !report.snapshot.windows.isEmpty {
                            Button { showQuotaDetails.toggle() } label: {
                                Label(showQuotaDetails ? "收起" : "详情", systemImage: showQuotaDetails ? "chevron.up" : "chevron.down")
                            }
                            .buttonStyle(.plain).font(.mono(10))
                            .accessibilityLabel(showQuotaDetails ? "收起额度详情" : "展开额度详情")
                        }
                    }
                } else {
                    emptyState(settings.codexEnabled ? "暂无 Codex 额度快照" : "Codex 数据源已停用",
                               symbol: "gauge.with.dots.needle.50percent")
                }
            }
            .interactionMotion(value: showQuotaDetails)
            .interactionMotion(value: selectedQuotaPool)
        }
    }

    private var planBlock: some View {
        let p = store.plan
        return VStack(alignment: .leading, spacing: 6) {
            sectionTitle("CLAUDE " + p.plan.label.uppercased(), trailing: p.multiple >= 1 ? String(format: "本期 %.1f× 订阅费", p.multiple) : nil, numeric: p.multiple)
            HStack(spacing: 12) {
                gauge("5 小时", p.session, idle: "未开始")
                gauge("本周", p.week, idle: "无用量")
            }
        }
    }

    private func gauge(_ title: String, _ w: PlanWindow?, idle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.mono(10)).foregroundStyle(.secondary)
                Spacer()
                RollingNumber(w?.share.map { Fmt.percent(min($0, 9.99), digits: 0) } ?? (w == nil ? idle : "—%"), value: w?.share)
                    .font(.mono(15, weight: .semibold)).monospacedDigit()
            }
            let share = w?.share ?? 0
            MeterBar(fraction: min(1, share), color: share >= 0.9 ? Palette.critical : (share >= 0.7 ? Palette.warning : Palette.accent))
            Text(w?.source.label ?? "暂无窗口").font(.mono(9.5)).foregroundStyle(.secondary)
            RollingNumber(w.map { Fmt.money($0.cost) + ($0.end.map { " · 剩 " + Fmt.shortDuration(max(0, $0.timeIntervalSinceNow)) } ?? "") } ?? " ")
                .font(.mono(9.5).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Live

    private var liveBlock: some View {
        let p = store.pulse
        let reading = LiveReading(last: p.last, boost: store.boost)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("速率 · " + (store.scope.label)).font(.mono(10)).foregroundStyle(.secondary)
                HStack(spacing: 3) {
                    Text(Fmt.tokens(p.ratePerMinute) + "/min").font(.mono(12, weight: .semibold)).monospacedDigit()
                    RateDirectionMark(direction: p.rateDirection)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            Sparkline(values: p.perMinute).frame(height: 24)
            VStack(alignment: .trailing, spacing: 2) {
                FittingModelName(name: reading.model ?? "暂无请求").font(.mono(10.5, weight: .medium))
                TimelineView(.periodic(from: reading.date ?? .now, by: reading.interval)) { _ in
                    let age = reading.date == nil ? "" : reading.age(at: .now) + " · "
                    Text(age + "\(p.requestsLastHour) 次/时")
                        .font(.mono(10)).foregroundStyle(.secondary).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: 126, alignment: .trailing)
        }
        .padding(9)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: Week & month

    private var weekBlock: some View {
        let start = store.lastWeek.first?.date ?? Calendar.current.startOfDay(for: .now)
        let last = store.lastWeek.last?.date ?? start
        let end = Calendar.current.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86400)
        let weekTokens = store.lastWeek.reduce(0) { $0 + $1.tokens }
        let weekAmount = store.lastWeek.reduce(into: PricedAmount()) { $0.merge($1.totals.amount) }
        return VStack(alignment: .leading, spacing: 6) {
            sectionTitle("近 7 天 · 全部来源", trailing: Fmt.tokens(weekTokens) + " · " + Fmt.coveredMoney(weekAmount), numeric: Double(weekTokens))
            Chart(store.lastWeek) { b in
                ForEach(Vendor.allCases) { v in
                    if let tokens = b.tokensByVendor[v], tokens > 0 {
                        BarMark(x: .value("日", b.date, unit: .day), y: .value("Token", tokens), width: .ratio(0.55))
                            .foregroundStyle(by: .value("来源", v.label))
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
                    AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true).font(.mono(9))
                }
            }
            .frame(height: 58)
        }
    }

    private var monthBlock: some View {
        let m = store.month
        let budget = settings.monthlyBudget
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("本月").font(.mono(10)).foregroundStyle(.secondary)
                RollingNumber(Fmt.coveredMoney(m.amount), value: m.amount.entirelyUnpriced ? nil : m.spent).font(.mono(12, weight: .semibold)).monospacedDigit()
                if budget > 0 {
                    RollingNumber("/ " + Fmt.money(budget, digits: 0), value: budget).font(.mono(10.5)).foregroundStyle(.secondary)
                }
                Spacer()
                if let forecast = m.forecast {
                    RollingNumber("月底预计 " + Fmt.money(forecast), value: forecast).font(.mono(10)).foregroundStyle(.secondary).lineLimit(1)
                } else if m.amount.unpriced > 0 {
                    RollingNumber("\(m.amount.unpriced) 条待核", value: Double(m.amount.unpriced)).font(.mono(10)).foregroundStyle(.secondary)
                }
            }
            if budget > 0 && !m.amount.entirelyUnpriced {
                let f = m.spent / budget
                MeterBar(fraction: f, color: f >= 1 ? Palette.critical : (f >= 0.8 ? Palette.warning : Palette.accent))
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
                }.font(.mono(10).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private func open() {
        if let onOpen { onOpen(); return }
        openWindow(id: "dashboard")
        WindowKeeper.shared.bringForward()
    }
}
