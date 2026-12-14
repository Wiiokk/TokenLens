import SwiftUI
import Charts

@main
struct Entry {
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--render-icon"), i + 1 < args.count {
            MainActor.assumeIsolated { IconRenderer.render(to: URL(fileURLWithPath: args[i + 1])) }
            return
        }
        if args.contains("--dump") {
            MainActor.assumeIsolated { dump() }
            return
        }
        TokenLensApp.main()
    }

    /// Prints this month's totals per model, for checking the parsers without the UI.
    @MainActor static func dump() {
        let settings = AppSettings()
        let config = LoadConfig(claudeEnabled: settings.claudeEnabled, claudePath: settings.claudePath,
                                codexEnabled: settings.codexEnabled, codexPath: settings.codexPath,
                                codexArchived: settings.codexArchived,
                                harnessEnabled: settings.harnessEnabled, harnessPath: settings.harnessPath)
        let t0 = Date()
        let result = UsageLoader.load(config: config, cache: [:])
        print("full load \(Int(Date().timeIntervalSince(t0) * 1000))ms")
        let t1 = Date()
        _ = UsageLoader.load(config: config, cache: result.cache)
        print("warm reload \(Int(Date().timeIntervalSince(t1) * 1000))ms")
        for s in result.sources {
            print("\(s.client.rawValue): files=\(s.files) events=\(s.events) latest=\(s.latest.map { "\($0)" } ?? "-") \(s.note ?? "")")
        }
        let book = settings.priceBook
        let start = Date()
        let snap = UsageStore.build(events: result.events, costs: result.events.map { book.cost($0) },
                                    savings: result.events.map { book.savings($0) }, metas: result.metas,
                                    range: .month, vendor: nil, now: .now, modelOrder: [:], book: book)
        print("month total=\(snap.totals.total) cost=\(Fmt.money(snap.totals.cost)) saved=\(Fmt.money(snap.totals.saved)) unpriced=\(snap.totals.unpriced) avgCtx=\(snap.totals.avgPrompt) p95=\(snap.p95Prompt) feed=\(snap.feed.count) build=\(Int(Date().timeIntervalSince(start) * 1000))ms")
        let t = snap.totals
        print("hidden=\(t.hiddenTokens) hiddenCost=\(Fmt.money(t.hiddenCost)) compactions=\(t.compactions) estimated=\(t.estimatedTokens) thinking=\(t.thinking) webCalls=\(t.webCalls) avgLatency=\(String(format: "%.1f", t.avgLatency))s speed=\(Int(t.outputSpeed))tok/s errors=\(result.errors.count)")
        print("reconciliation: \(result.reconciliation.sessions) sessions, reported $\(result.reconciliation.reportedUSD)")
        let plan = UsageStore.planStatus(events: result.events, costs: result.events.map { book.cost($0) }, hits: result.limitHits,
                                         plan: result.plan, detected: true, priceUSD: 0, book: book, now: .now)
        print("plan=\(plan.plan) hits=\(result.limitHits.map { "\($0.type)@\($0.date) reset \($0.resetsAt)" }) monthValue=\(Fmt.money(plan.monthValue)) x\(String(format: "%.1f", plan.multiple))")
        if let w = plan.session { print("  5h \(w.start)–\(w.end!) cost=\(Fmt.money(w.cost)) share=\(w.share.map { String(format: "%.2f", $0) } ?? "-")") }
        if let w = plan.week { print("  week \(w.start)–\(w.end.map { "\($0)" } ?? "?") cost=\(Fmt.money(w.cost)) share=\(w.share.map { String(format: "%.2f", $0) } ?? "-")") }
        for e in result.events where e.kind != .request {
            print("  hidden \(e.kind.rawValue) \(e.date) \(e.sessionId.prefix(8)) \(e.model) in=\(e.input) out=\(e.output) read=\(e.cacheRead) write=\(e.cacheWrite)")
        }
        for m in snap.models {
            print("  \(m.vendor.label)\t\(m.model)\t\(m.name)\ttokens=\(m.tokens)\tin=\(m.totals.input) read=\(m.totals.cacheRead) write=\(m.totals.cacheWrite) out=\(m.output)\treq=\(m.requests)\tcost=\(Fmt.money(m.cost))")
        }
        for s in snap.sessions.prefix(6) { print("  session: \(s.client.rawValue) | \(s.title) | \(s.project) | \(Fmt.tokens(s.tokens))") }
    }
}

struct TokenLensApp: App {
    @ViewState private var settings: AppSettings
    @ViewState private var store: UsageStore

    init() {
        let settings = AppSettings()
        _settings = ViewState(initialValue: settings)
        _store = ViewState(initialValue: UsageStore(settings: settings))
    }

    var body: some Scene {
        Window("Token Lens", id: "dashboard") {
            RootView()
                .environment(store)
                .environment(settings)
        }
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands { PageCommands() }

        Settings {
            SettingsView()
                .environment(store)
                .environment(settings)
                .preferredColorScheme(settings.theme.scheme)
        }

        MenuBarExtra {
            MenuBarPanel()
                .environment(store)
                .environment(settings)
        } label: {
            Image(systemName: "chart.bar.xaxis")
            if settings.menuBarMode != .icon { Text(store.menuBarTitle) }
        }
        .menuBarExtraStyle(.window)
    }
}

/// ⌘1…⌘9 jump between pages.
struct PageCommands: Commands {
    @AppStorage("page") private var page: Page = .overview

    var body: some Commands {
        CommandMenu("页面") {
            ForEach(Array(Page.allCases.enumerated()), id: \.element) { i, p in
                Button(p.title) { page = p }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
        }
    }
}

struct MenuBarPanel: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let t = store.today
        let (number, unit) = Fmt.compactParts(Double(t.total))
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppIconView().frame(width: 20, height: 20)
                Text("今天").font(.mono(13, weight: .semibold))
                Spacer()
                if let u = store.lastUpdated {
                    Text("更新于 " + u.formatted(date: .omitted, time: .shortened)).font(.mono(10.5)).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(number).font(.mono(36, weight: .semibold))
                    .contentTransition(.numericText(value: Double(t.total)))
                Text(unit.isEmpty ? "tokens" : unit).font(.mono(16, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("≈ " + Fmt.money(t.cost)).font(.mono(13, weight: .semibold).monospacedDigit())
                    Text("\(t.requests) 次 · 命中 " + Fmt.percent(t.hitRate, digits: 0)).font(.mono(10.5)).foregroundStyle(.secondary)
                }
            }

            if store.plan.active {
                let p = store.plan
                HStack(spacing: 10) {
                    if let w = p.session, let end = w.end {
                        Label("5h 剩 " + Fmt.shortDuration(max(0, end.timeIntervalSinceNow)) + (w.share.map { " · " + Fmt.percent(min($0, 9.99), digits: 0) } ?? ""),
                              systemImage: "timer")
                    } else {
                        Label("5h 窗口未开始", systemImage: "timer")
                    }
                    Spacer()
                    if let w = p.week {
                        Text("本周 " + (w.share.map { Fmt.percent(min($0, 9.99), digits: 0) } ?? Fmt.money(w.cost)))
                    }
                }
                .font(.mono(10.5).monospacedDigit()).foregroundStyle(.secondary)
            }

            if settings.monthlyBudget > 0 {
                let frac = store.month.spent / settings.monthlyBudget
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("本月预算").font(.mono(10.5)).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Fmt.money(store.month.spent)) / \(Fmt.money(settings.monthlyBudget, digits: 0))")
                            .font(.mono(10.5).monospacedDigit())
                    }
                    MeterBar(fraction: frac, color: frac >= 1 ? Palette.critical : (frac >= 0.8 ? Palette.warning : Palette.accent))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("近 7 天").font(.mono(10.5)).foregroundStyle(.secondary)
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
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                    }
                }
                .frame(height: 64)
                LegendRow(items: store.presentVendors.map { ($0.label, $0.color) })
            }

            HStack(spacing: 8) {
                Button {
                    openWindow(id: "dashboard")
                    NSApp.activate()
                } label: {
                    Label("打开 Token Lens", systemImage: "macwindow").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)

                Button {
                    Task { await store.reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .symbolEffect(.rotate, options: .repeat(.continuous), isActive: store.isLoading)
                }
                .buttonStyle(.glass)
                .help("刷新")

                SettingsLink { Image(systemName: "gearshape") }
                    .buttonStyle(.glass)
                    .help("设置")

                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .buttonStyle(.glass)
                    .help("退出")
            }
            .controlSize(.large)
        }
        .padding(16)
        .frame(width: 310)
    }
}
