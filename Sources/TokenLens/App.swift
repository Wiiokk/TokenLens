import SwiftUI

@main
struct Entry {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.contains("--skydive-usage") {
            guard args.count == 2 else { exit(64) }
            let snapshot = SkydiveUsageReader.read()
            do {
                try FileHandle.standardOutput.write(contentsOf: snapshot.json())
            } catch {
                exit(1)
            }
            if snapshot.status != .ready { exit(2) }
            return
        }
        StartupTrace.mark("boot")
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
                if !AgentDecision.handle(data, client: .claudeCode) {
                    try? ConsentLedger.handle(data, client: .claudeCode, now: now)
                }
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

    /// With --demo, export the menu using synthetic records and isolated preferences.
    @MainActor static func renderPanel(to url: URL) {
        let demo = AppPreferences.isDemo
        let settings = AppSettings(defaults: AppPreferences.defaults)
        let store = UsageStore(settings: settings, demo: demo)
        if demo && CommandLine.arguments.contains("--demo-boost") { store.boost.toggle(in: store) }
        let deadline = Date().addingTimeInterval(30)
        while !store.hasLoaded && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        for scheme in [ColorScheme.dark, .light] {
            let panel = MenuBarPanel()
                .environment(store).environment(settings)
                .environment(\.locale, AppLanguage.displayLocale)
                .environment(\.colorScheme, scheme).environment(\.motionDisabled, true)
            guard let png = MenuBarDiagnostics.capture(panel, scheme: scheme) else { continue }
            let base = url.deletingPathExtension()
            let out = base.appendingPathExtension(scheme == .dark ? "dark.png" : "light.png")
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
        CommandLine.arguments.contains("--demo") || CommandLine.arguments.contains("--demo-hud") || Bundle.main.bundleIdentifier == "local.tokenlens.preview"
    }
    static var defaults: UserDefaults {
        isDemo ? (UserDefaults(suiteName: "local.tokenlens.demo.preferences") ?? .standard) : .standard
    }
}

struct TokenLensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ViewState private var settings: AppSettings
    @ViewState private var store: UsageStore
    @ViewState private var navigation: PageNavigation
    @ViewState private var menuBar: MenuBarController

    init() {
        let demo = AppPreferences.isDemo
        let defaults = AppPreferences.defaults
        let settings = AppSettings(defaults: defaults)
        if demo {
            if CommandLine.arguments.contains("--demo-dark") { settings.theme = .dark }
            if CommandLine.arguments.contains("--demo-light") { settings.theme = .light }
        }
        let diagnostics: AppDiagnostics? = demo ? nil : .standard
        diagnostics?.launched()
        let store = UsageStore(settings: settings, demo: demo, diagnostics: diagnostics)
        if !demo && CommandLine.arguments.contains("--start-boost") {
            let stamp = CommandLine.arguments.first { $0.hasPrefix("--boost-since=") }
            let since = stamp.flatMap { Double($0.dropFirst("--boost-since=".count)) }
            store.boost.begin(in: store, since: since.map { Date(timeIntervalSince1970: $0) })
        }
        _navigation = ViewState(initialValue: PageNavigation(defaults: defaults))
        _settings = ViewState(initialValue: settings)
        _store = ViewState(initialValue: store)
        _menuBar = ViewState(initialValue: MenuBarController(store: store, settings: settings))
    }

    var body: some Scene {
        Window("Token Lens", id: "dashboard") {
            RootView(navigation: navigation)
                .background(ExtraQuotaObserver())
                .environment(store)
                .environment(settings)
                .environment(\.companion, menuBar.pet)
                .background(MenuBarInstaller(controller: menuBar, navigation: navigation))
                .defaultAppStorage(AppPreferences.defaults)
                .environment(\.locale, AppLanguage.current.locale)
                .environment(\.motionDisabled, AppPreferences.isDemo && CommandLine.arguments.contains("--demo-reduced"))
        }
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            PageCommands(navigation: navigation)
            CommandGroup(after: .appInfo) {
                Button(tr("检查更新…")) { SoftwareUpdatePanel.show() }
            }
            CommandGroup(after: .help) {
                Link(tr("项目主页"), destination: URL(string: "https://github.com/Wiiokk/TokenLens")!)
                Link(tr("支持 Token Lens"), destination: URL(string: "https://github.com/Wiiokk/TokenLens/blob/main/SUPPORT.md")!)
                Link(tr("使用条款"), destination: URL(string: "https://github.com/Wiiokk/TokenLens/blob/main/LICENSE")!)
            }
            CommandGroup(after: .windowArrangement) {
                Button(tr("显示菜单栏用量")) { menuBar.toggle() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }

        WindowGroup(tr("会话详情"), for: ConsentSession.self) { $destination in
            if let destination {
                let signal = store.activeAgents.first { $0.destination == destination }
                SessionTimelineView(sessionID: destination.ledgerID,
                                    title: signal?.displayName ?? store.sessionTitle(destination.ledgerID),
                                    fullSession: true, activitySession: destination)
                    .buttonStyle(LensActionStyle())
                    .background(WindowBackdrop())
                    .containerBackground(.clear, for: .window)
                    .environment(store).environment(settings)
                    .defaultAppStorage(AppPreferences.defaults)
                    .environment(\.locale, AppLanguage.current.locale)
                    .preferredColorScheme(settings.theme.scheme)
            }
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Settings {
            SettingsView()
                .environment(\.companion, menuBar.pet)
                .defaultAppStorage(AppPreferences.defaults)
                .environment(\.locale, AppLanguage.current.locale)
                .environment(store)
                .environment(settings)
                .preferredColorScheme(settings.theme.scheme)
        }

    }
}

extension AppDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard CommandLine.arguments.contains("--check-for-updates") else { return }
        // Let the dashboard finish opening before the update panel takes focus.
        DispatchQueue.main.async { SoftwareUpdatePanel.show() }
    }
}

/// Existing ⌘1…⌘9 shortcuts are preserved; ⌘0 opens the flow explorer.
struct PageCommands: Commands {
    let navigation: PageNavigation

    var body: some Commands {
        CommandMenu(tr("页面")) {
            ForEach(Array(Page.allCases.filter { $0 != .companion }.enumerated()), id: \.element) { i, p in
                if p == .hud {
                    Button(p.title) { navigation.select(p) }.keyboardShortcut("a", modifiers: [.command, .shift])
                } else if p == .execution {
                    Button(p.title) { navigation.select(p) }.keyboardShortcut("e", modifiers: [.command, .shift])
                } else {
                    Button(p.title) { navigation.select(p) }
                        .keyboardShortcut(KeyEquivalent(Character("\((i + 1) % 10)")), modifiers: .command)
                }
            }
        }
    }
}
