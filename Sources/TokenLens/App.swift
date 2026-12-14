import SwiftUI
import Charts

@main
struct Entry {
    static func main() {
        StartupTrace.mark("boot")
        let args = CommandLine.arguments
        if args.count == 2, args[1] == "--claude-cache-statusline" || args[1] == "--claude-cache-tap" {
            ClaudeCacheReplay.capture(passthrough: args[1] == "--claude-cache-tap")
            return
        }
        if args.count == 3, args[1] == "--codex-consent-hook" {
            CodexPermissionHook.capture(key: args[2])
            return
        }
        if args.count == 2, args[1] == "--claude-consent-hook" {
            let now = Date.now
            if let data = try? ConsentLedger.readPayload(from: .standardInput) {
                try? ConsentLedger.handle(data, client: .claudeCode, now: now)
            }
            return
        }
        if args.contains("--capture-antigravity") || args.contains("--antigravity-statusline") {
            let root = UserDefaults.standard.string(forKey: "antigravityPath")
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini").path
            do {
                if args.contains("--antigravity-statusline") {
                    let now = Date.now
                    let data = try ConsentLedger.readPayload(from: .standardInput)
                    // An optional activity write cannot interrupt the CLI's existing quota display.
                    try? ConsentLedger.handle(data, client: .antigravity, now: now)
                    guard let snapshot = try AntigravityQuota.parse(data, at: now) else {
                        print("Antigravity")
                        return
                    }
                    try AntigravityQuota.save(snapshot, root: root)
                    print((["Antigravity"] + snapshot.buckets.map { $0.id + " " + $0.readout }).joined(separator: " · "))
                } else {
                    try AntigravityCapture.run(root: root)
                }
            }
            catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(1)
            }
            return
        }
        if let i = args.firstIndex(of: "--benchmark-index"), i + 3 < args.count {
            do { try IndexDiagnostics.run(root: args[i + 1], directory: args[i + 2], mode: args[i + 3]) }
            catch { print("Index benchmark failed: " + error.localizedDescription); exit(1) }
            return
        }
        if let i = args.firstIndex(of: "--render-icon"), i + 1 < args.count {
            MainActor.assumeIsolated { IconRenderer.render(to: URL(fileURLWithPath: args[i + 1])) }
            return
        }
        if let i = args.firstIndex(of: "--render-panel"), i + 1 < args.count {
            MainActor.assumeIsolated { renderPanel(to: URL(fileURLWithPath: args[i + 1])) }
            return
        }
        if let i = args.firstIndex(of: "--render-quota-fixtures"), i + 1 < args.count {
            MainActor.assumeIsolated { MenuBarDiagnostics.renderQuotaFixtures(to: URL(fileURLWithPath: args[i + 1])) }
            return
        }
        if let i = args.firstIndex(of: "--render-exploration-fixtures"), i + 1 < args.count {
            MainActor.assumeIsolated { ExplorationDiagnostics.render(to: URL(fileURLWithPath: args[i + 1])) }
            return
        }
        if args.contains("--audit-execution") {
            MainActor.assumeIsolated { ExecutionDiagnostics.audit() }
            return
        }
        if let i = args.firstIndex(of: "--render-execution-fixtures"), i + 1 < args.count {
            MainActor.assumeIsolated { ExecutionDiagnostics.render(to: URL(fileURLWithPath: args[i + 1])) }
            return
        }
        if args.contains("--sync-chat") {
            Task { @MainActor in
                let account = ClaudeAccount()
                await account.refresh(manual: true)
                await account.syncChats(manual: true)
                print("status: \(account.status) sync: \(account.chatSync) conversations: \(account.chatCount)")
                exit(0)
            }
            RunLoop.main.run()
            return
        }
        if args.contains("--dump") {
            MainActor.assumeIsolated { dump() }
            return
        }
        TokenLensApp.main()
    }

    /// Renders the menu bar popover to a PNG with live data, for checking its layout without clicking the menu bar.
    @MainActor static func renderPanel(to url: URL) {
        let settings = AppSettings()
        let store = UsageStore(settings: settings)
        let deadline = Date().addingTimeInterval(30)
        while !store.hasLoaded && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        for scheme in [ColorScheme.dark, .light] {
            let view = MenuBarPanel().environment(store).environment(settings).environment(\.motionDisabled, true)
                .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme)
            guard let png = try? view.renderedPNG() else { continue }
            let out = url.deletingPathExtension().appendingPathExtension(scheme == .dark ? "dark.png" : "light.png")
            try? png.write(to: out)
            print("wrote \(out.path)")
        }
    }

    /// Prints this month's totals per model, for checking the parsers without the UI.
    @MainActor static func dump() {
        let settings = AppSettings()
        let config = settings.loadConfig
        let t0 = Date()
        let result = UsageLoader.load(config: config, cache: [:])
        print("watching: \(config.watchedPaths)")
        print("full load \(Int(Date().timeIntervalSince(t0) * 1000))ms")
        let t1 = Date()
        _ = UsageLoader.load(config: config, cache: result.cache)
        print("warm reload \(Int(Date().timeIntervalSince(t1) * 1000))ms")
        for s in result.sources {
            print("\(s.client.rawValue): files=\(s.files) events=\(s.events) today=\(s.today) latest=\(s.latest.map { "\($0)" } ?? "-") \(s.note ?? "")")
            for l in s.locations { print("  [\(l.exists ? "ok" : "--")] \(l.label) \(l.path) files=\(l.files) events=\(l.events)") }
        }
        if let quota = result.codexQuota {
            print("codex quota: plan=\(quota.planLabel) observed=\(quota.observedAt) windows=\(quota.windows.count)")
            for w in quota.windows { print("  \(w.label): \(w.usedPercent)% reset=\(w.resetsAt.map { String(describing: $0) } ?? "unknown")") }
        }
        let book = settings.priceBook
        let start = Date()
        let snap = UsageStore.build(events: result.events, costs: result.events.map { book.charge($0) },
                                    savings: result.events.map { book.savings($0) }, metas: result.metas,
                                    range: .month, vendor: nil, now: .now, modelOrder: [:], book: book)
        for r in TimeRange.allCases {
            let x = UsageStore.build(events: result.events, costs: result.events.map { book.charge($0) },
                                     savings: result.events.map { book.savings($0) }, metas: result.metas,
                                     range: r, vendor: nil, now: .now, modelOrder: [:], book: book)
            print("range \(r.rawValue): \(x.interval.start)–\(x.interval.end) total=\(Fmt.tokens(x.totals.total)) buckets=\(x.buckets.count)")
        }
        print("month total=\(snap.totals.total) cost=\(Fmt.money(snap.totals.cost)) saved=\(Fmt.money(snap.totals.saved)) unpriced=\(snap.totals.unpriced) avgCtx=\(snap.totals.avgPrompt) p95=\(snap.p95Prompt) feed=\(snap.feed.count) build=\(Int(Date().timeIntervalSince(start) * 1000))ms")
        let t = snap.totals
        print("hidden=\(t.hiddenTokens) hiddenCost=\(Fmt.money(t.hiddenCost)) compactions=\(t.compactions) estimated=\(t.estimatedTokens) thinking=\(t.thinking) webCalls=\(t.webCalls) avgLatency=\(String(format: "%.1f", t.avgLatency))s speed=\(Int(t.outputSpeed))tok/s errors=\(result.errors.count)")
        let r = result.reconciliation
        print("reconciliation: \(r.sessions) conversations, reported $\(String(format: "%.2f", r.reportedUSD)) tokens \(r.reportedTokens) coverage \(String(format: "%.4f", r.coverage))")
        var repriced = 0.0
        for (m, t) in r.models {
            var e = UsageEvent(date: .now, sessionId: "", project: "", model: m, vendor: .anthropic, client: .claudeCode,
                               input: t.tokens[0], output: t.tokens[1], write5m: 0, write1h: t.tokens[3],
                               cacheRead: t.tokens[2], fast: false)
            e.searches = t.searches
            let ours = (book.cost(e) ?? 0) / book.usdToCny
            repriced += ours
            print("  \(m) reported=$\(String(format: "%.2f", t.reportedUSD)) repriced=$\(String(format: "%.2f", ours))")
        }
        print("  repriced total $\(String(format: "%.2f", repriced))")
        let plan = UsageStore.planStatus(events: result.events, costs: result.events.map { book.charge($0) }, hits: result.limitHits,
                                         plan: result.plan, detected: true, priceUSD: 0,
                                         billingDay: result.subscriptionStart.map { Calendar.current.component(.day, from: $0) } ?? 1,
                                         official: UsageStore.officialUsage(nil, samples: result.planSamples),
                                         book: book, now: .now)
        let perPoint = plan.week.flatMap { w in (w.share ?? 0) > 0 ? w.cost / (w.share! * 100) : nil }
        print("plan samples: \(result.planSamples.count) latest: \(result.planSamples.last.map { "\($0.date) 5h=\($0.fiveHour ?? -1) 7d=\($0.sevenDay ?? -1)" } ?? "-") costPerPoint=\(perPoint ?? -1)")
        for u in UsageStore.untrackedQuota(samples: result.planSamples, events: result.events, costs: result.events.map { book.charge($0) }, costPerPoint: perPoint, now: .now) {
            print("untracked: \(Fmt.stamp(u.from)) -> \(Fmt.stamp(u.to)) rise=\(u.rise) explained=\(String(format: "%.1f", u.explained))")
        }
        print("plan=\(plan.plan) hits=\(result.limitHits.map { "\($0.type)@\($0.date) reset \($0.resetsAt)" }) period=\(plan.period.start)–\(plan.period.end) value=\(Fmt.money(plan.periodValue)) x\(String(format: "%.1f", plan.multiple))")
        if let w = plan.session { print("  5h \(w.start)–\(w.end!) cost=\(Fmt.money(w.cost)) share=\(w.share.map { String(format: "%.2f", $0) } ?? "-")") }
        if let w = plan.week { print("  week \(w.start)–\(w.end.map { "\($0)" } ?? "?") cost=\(Fmt.money(w.cost)) share=\(w.share.map { String(format: "%.2f", $0) } ?? "-")") }
        for e in result.events where e.kind != .request {
            print("  hidden \(e.kind.rawValue) \(e.date) \(e.sessionId.prefix(8)) \(e.model) in=\(e.input) out=\(e.output) read=\(e.cacheRead) write=\(e.cacheWrite)")
        }
        for m in snap.models {
            print("  \(m.vendor.label)\t\(m.model)\t\(m.name)\ttokens=\(m.tokens)\tin=\(m.totals.input) read=\(m.totals.cacheRead) write=\(m.totals.cacheWrite) out=\(m.output)\treq=\(m.requests)\tcost=\(Fmt.money(m.cost))")
        }
        let every = UsageStore.build(events: result.events, costs: result.events.map { book.charge($0) },
                                     savings: result.events.map { book.savings($0) }, metas: result.metas,
                                     range: .all, vendor: nil, now: .now, modelOrder: [:], book: book)
        for s in every.sessions {
            print("  session: \(s.id.prefix(8)) \(s.client.short) | \(s.title) | \(s.project) | \(s.branch ?? "-") | \(Fmt.stamp(s.start))–\(Fmt.stamp(s.end)) | \(Fmt.shortDuration(s.duration)) | \(s.requests)req | \(Fmt.tokens(s.tokens)) | \(s.models.joined(separator: ","))")
        }
    }
}

enum AppPreferences {
    static var isDemo: Bool {
        CommandLine.arguments.contains("--demo") || Bundle.main.bundleIdentifier == "local.tokenlens.preview"
    }
    static var defaults: UserDefaults {
        isDemo ? (UserDefaults(suiteName: "local.tokenlens.demo.preferences") ?? .standard) : .standard
    }
}

struct TokenLensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ViewState private var settings: AppSettings
    @ViewState private var store: UsageStore
    @ViewState private var menuBar: MenuBarController

    init() {
        let demo = AppPreferences.isDemo
        let defaults = AppPreferences.defaults
        let settings = AppSettings(defaults: defaults)
        if demo {
            if CommandLine.arguments.contains("--demo-dark") { settings.theme = .dark }
            if CommandLine.arguments.contains("--demo-light") { settings.theme = .light }
        }
        let store = UsageStore(settings: settings, demo: demo)
        _settings = ViewState(initialValue: settings)
        _store = ViewState(initialValue: store)
        _menuBar = ViewState(initialValue: MenuBarController(store: store, settings: settings))
    }

    var body: some Scene {
        Window("Token Lens", id: "dashboard") {
            RootView()
                .environment(store)
                .environment(settings)
                .background(MenuBarInstaller(controller: menuBar))
                .defaultAppStorage(AppPreferences.defaults)
                .environment(\.motionDisabled, AppPreferences.isDemo && CommandLine.arguments.contains("--demo-reduced"))
        }
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            PageCommands()
            CommandGroup(after: .windowArrangement) {
                Button("显示菜单栏用量") { menuBar.toggle() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }

        WindowGroup("会话详情", for: ConsentSession.self) { $destination in
            if let destination {
                let signal = store.activeAgents.first { $0.destination == destination }
                SessionTimelineView(sessionID: destination.ledgerID,
                                    title: signal?.displayName ?? store.sessionTitle(destination.ledgerID),
                                    fullSession: true, activitySession: destination)
                    .environment(store).environment(settings)
                    .defaultAppStorage(AppPreferences.defaults)
                    .preferredColorScheme(settings.theme.scheme)
            }
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Settings {
            SettingsView()
                .defaultAppStorage(AppPreferences.defaults)
                .environment(store)
                .environment(settings)
                .preferredColorScheme(settings.theme.scheme)
        }

    }
}

/// Existing ⌘1…⌘9 shortcuts are preserved; ⌘0 opens the flow explorer.
struct PageCommands: Commands {
    @AppStorage("page", store: AppPreferences.defaults) private var page: Page = .overview

    var body: some Commands {
        CommandMenu("页面") {
            ForEach(Array(Page.allCases.enumerated()), id: \.element) { i, p in
                if p == .execution {
                    Button(p.title) { page = p }.keyboardShortcut("e", modifiers: [.command, .shift])
                } else {
                    Button(p.title) { page = p }
                        .keyboardShortcut(KeyEquivalent(Character("\((i + 1) % 10)")), modifiers: .command)
                }
            }
        }
    }
}

/// The menu bar popover: a compact console. Everything is read-only information; actions live in one menu.
struct MenuBarPanel: View {
    var onOpen: (() -> Void)? = nil
    var onSettings: (() -> Void)? = nil
    var onSession: ((ConsentSession) -> Void)? = nil
    @ViewState private var selectedQuotaPool = ""
    @ViewState private var showQuotaDetails = false
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
                .transaction { $0.animation = nil; $0.disablesAnimations = true }
            if !store.activeAgents.isEmpty {
                ConsentList(sessions: store.activeAgents) { destination in
                    if let onSession { onSession(destination) } else { openWindow(value: destination) }
                }
            }
            todayBlock
            vendorBar
            if settings.homeProvider == .chatgpt { codexPlanBlock }
            else if settings.homeProvider == .claude && store.plan.active { planBlock }
            else if settings.homeProvider == .antigravity, let snapshot = store.antigravityQuota, !snapshot.buckets.isEmpty {
                AntigravityQuotaRows(snapshot: snapshot, compact: true)
            } else if settings.homeProvider == .deepseek, let balance = settings.deepSeekBalance {
                ForEach(balance.balance_infos, id: \.currency) { row in
                    HStack {
                        Text("DeepSeek 余额")
                        Spacer()
                        RollingNumber(row.currency + " " + row.total_balance, value: Double(row.total_balance))
                    }.font(.mono(11))
                }
            }
            liveBlock.environment(\.motionDisabled, true)
                .transaction { $0.animation = nil; $0.disablesAnimations = true }
            weekBlock
            if store.pricingIsCurrent { monthBlock } else { Text("正在更新本月费用").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(14)
        .environment(\.boostCounting, store.boost.enabled)
        .tint(store.boost.enabled ? BoostStyle.accent : nil)
        .frame(width: 340)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: Header

    private var header: some View {
        let last = [store.pulse.last?.date, store.boost.readout.latest?.date].compactMap { $0 }.max()
        return HStack(spacing: 7) {
            AppIconView().frame(width: 18, height: 18)
            Text("Token Lens").font(.mono(12.5, weight: .semibold))
            // One scheduled transition expires the badge even if no new log arrives.
            TimelineView(.explicit(last.map { [$0, $0.addingTimeInterval(StatusDot.liveWindow)] } ?? [.distantPast])) { clock in
                let live = StatusDot.isLive(last, at: clock.date)
                if store.waitingAgents.isEmpty {
                    HStack(spacing: 2) {
                        StatusDot(active: live, boosted: store.boost.enabled)
                        LiveStatusLabel(active: live, boosted: store.boost.enabled)
                    }
                } else {
                    Label("等你确认", systemImage: "hand.raised.fill")
                        .font(.mono(10, weight: .semibold)).foregroundStyle(Palette.warning)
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
                Text("TODAY · 全部来源").font(.mono(9, weight: .bold)).kerning(1.4).foregroundStyle(Palette.accent)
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

    /// Today's tokens split by vendor as one bar, with a legend underneath.
    private var vendorBar: some View {
        let today = store.lastWeek.last
        let parts = Vendor.allCases.compactMap { v -> (Vendor, Int)? in
            let n = today?.tokensByVendor[v] ?? 0
            return n > 0 ? (v, n) : nil
        }
        let total = max(1, parts.reduce(0) { $0 + $1.1 })
        return VStack(alignment: .leading, spacing: 5) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.0) { v, n in
                        RoundedRectangle(cornerRadius: 2).fill(v.color)
                            .frame(width: max(3, (geo.size.width - CGFloat(parts.count - 1) * 2) * Double(n) / Double(total)))
                    }
                    if parts.isEmpty { RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.08)) }
                }
            }
            .frame(height: 6)
            VStack(alignment: .leading, spacing: 4) {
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
                    Text(settings.codexEnabled ? "暂无额度快照 · 使用 Codex 后自动更新" : "Codex 数据源已停用")
                        .font(.mono(10)).foregroundStyle(.secondary)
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
                    RollingNumber(Fmt.tokens(p.ratePerMinute) + "/min", value: Double(p.ratePerMinute)).font(.mono(12, weight: .semibold)).monospacedDigit()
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
            sectionTitle("近 7 天", trailing: Fmt.tokens(weekTokens) + " · " + Fmt.coveredMoney(weekAmount), numeric: Double(weekTokens))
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
