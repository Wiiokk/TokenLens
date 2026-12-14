import SwiftUI
import Combine
import UniformTypeIdentifiers
import Charts

enum Page: String, CaseIterable, Identifiable, Hashable {
    case overview, requests, trends, models, projects, sessions, activity, budget, sources, flow, execution

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "控制台"
        case .requests: "请求流"
        case .trends: "趋势"
        case .execution: "执行分析"
        case .flow: "用量流向"
        case .models: "模型"
        case .projects: "项目"
        case .sessions: "会话"
        case .activity: "活跃时段"
        case .budget: "预算"
        case .sources: "数据源"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .requests: "text.line.last.and.arrowtriangle.forward"
        case .trends: "chart.bar.xaxis"
        case .execution: "chart.bar.doc.horizontal"
        case .flow: "arrow.triangle.branch"
        case .models: "cpu"
        case .projects: "folder"
        case .sessions: "bubble.left.and.text.bubble.right"
        case .activity: "calendar.day.timeline.left"
        case .budget: "gauge.with.dots.needle.67percent"
        case .sources: "externaldrive.connected.to.line.below"
        }
    }

    static let monitor: [Page] = [.overview, .requests]
    static let analysis: [Page] = [.trends, .flow, .execution, .models, .projects, .sessions, .activity]
    static let manage: [Page] = [.budget, .sources]
}

/// The circular ends of the track and the outermost segments share a center.
/// Hover follows the pointer independently of the applied date range.
struct RangePicker: View {
    let compact: Bool
    @Environment(UsageStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.pixelLength) private var pixel
    @ViewState private var editing = false
    @ViewState private var hovered: TimeRange?
    @FocusState private var focused: TimeRange?

    private var width: CGFloat { compact ? 48 : 58 }
    private let gap: CGFloat = 2
    private let height: CGFloat = 28
    private let capsule = Capsule(style: .circular)

    var body: some View {
        let selected = store.range
        let index = TimeRange.allCases.firstIndex(of: selected) ?? 0
        HStack(spacing: gap) {
            ForEach(TimeRange.allCases) { range in
                Button {
                    if range == .custom { editing = true }
                    else { store.select(range) }
                } label: {
                    Text(range.label)
                        .font(.system(size: compact ? 12 : 13, weight: range == selected ? .semibold : .medium))
                        .foregroundStyle(Color.primary.opacity(range == selected || range == hovered ? 1 : 0.77))
                        .lineLimit(1)
                        .frame(width: width, height: height)
                        .background {
                            if hovered == range && selected != range {
                                capsule.fill(Color.primary.opacity(scheme == .dark ? 0.11 : 0.08))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focused, equals: range)
                .onHover { inside in
                    if inside { hovered = range }
                    else if hovered == range { hovered = nil }
                }
                .accessibilityAddTraits(range == selected ? .isSelected : [])
                .help(range == .custom ? "选择或修改日期范围" : range.longLabel)
            }
        }
        .background(alignment: .leading) {
            capsule.fill(Color.white.opacity(scheme == .dark ? 0.20 : 0.86))
                .overlay(capsule.strokeBorder(Color.primary.opacity(0.08), lineWidth: pixel))
                .frame(width: width, height: height)
                .offset(x: CGFloat(index) * (width + gap))
                .interactionMotion(value: selected)
                .allowsHitTesting(false)
        }
        .padding(4)
        .fixedSize()
        .glassEffect(.regular, in: capsule)
        .onMoveCommand { direction in
            guard let focused, let next = focused.neighbor(direction) else { return }
            self.focused = next
            if next != .custom { store.select(next) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("时间范围")
        .popover(isPresented: $editing, arrowEdge: .bottom) { CustomPeriodEditor(period: store.customPeriod) }
    }
}

extension TimeRange {
    func neighbor(_ direction: MoveCommandDirection) -> TimeRange? {
        guard direction == .left || direction == .right, let index = Self.allCases.firstIndex(of: self) else { return nil }
        let next = index + (direction == .right ? 1 : -1)
        return Self.allCases.indices.contains(next) ? Self.allCases[next] : nil
    }
}

struct RootView: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var motionDisabled
    @AppStorage("page", store: AppPreferences.defaults) private var page: Page = .overview
    @ViewState private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @ViewState private var pageCadence = MotionCadence<Page>()
    @ViewState private var refreshPulse = 0
    @ViewState private var showWeeklyReport = false
    @ViewState private var compactToolbar = true
    @ViewState private var recentRequestID: String?
    @ViewState private var requestQuery = RequestLogQuery()
    @ViewState private var requestResult = RequestLogResult()
    @ViewState private var requestBrowser = RequestBrowserState()
    @ViewState private var sessionFilter = SessionLogFilter()
    @ViewState private var sessionBrowser = SessionBrowserState()

    private struct AnalysisLoad: Equatable { let page: Page; let generation: Int }

    private var suppressMotion: Bool { motionDisabled || reduceMotion || lowPower }

    var body: some View {
        let visit = pageCadence.observe(page, at: CACurrentMediaTime())
        NavigationSplitView {
            Sidebar(page: $page)
                .navigationSplitViewColumnWidth(min: 176, ideal: 196, max: 240)
        } detail: {
            // The split view owns the viewport; a wide table or segmented picker must not resize the window.
            GeometryReader { _ in
                NavigationSurface(selection: page) {
                    if page == .requests || page == .sessions {
                        detail
                    } else {
                        detail.clipped()
                    }
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            // Never sample an incoming table or chart through the title bar.
            .scrollEdgeEffectHidden(true, for: .top)
            .navigationTitle(page.title)
            .navigationSubtitle(compactToolbar ? compactSubtitle : subtitle)
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width < 900
            } action: { compactToolbar = $0 }
        }
        .task(id: AnalysisLoad(page: page, generation: store.analysisGeneration)) {
            await store.prepareAnalysis(for: page)
        }
        .toolbar { toolbar }
        .transaction(value: page) { $0.animation = nil }
        .environment(\.pageVisit, visit)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .frame(minWidth: 960, minHeight: 620)
        .background(WindowBackdrop(boosted: store.boost.enabled))
        .tint(store.boost.enabled ? BoostStyle.accent : nil)
        .background(WindowAccessor())
        .fontDesign(settings.codeFont ? .monospaced : .default)
        .id(settings.codeFont)
        .preferredColorScheme(settings.theme.scheme)
        .onChange(of: page) { _, destination in
            if destination != .requests { recentRequestID = nil }
        }
        .sheet(isPresented: $showWeeklyReport) { WeeklyReportSheet() }
        .environment(\.motionDisabled, motionDisabled || lowPower)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        .transaction { transaction in
            if suppressMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if !store.hasLoaded && page != .sources {
            VStack(alignment: .center, spacing: 10) {
                ProgressView().controlSize(.small)
                Text("正在读取本机用量").font(.headline)
                Text("首次读取压缩会话可能需要一些时间。").font(.caption).foregroundStyle(.secondary)
                Button("查看数据源") { page = .sources }.controlSize(.small)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            pageContent
        }
    }

    @ViewBuilder private var pageContent: some View {
        switch page {
        case .overview:
            OverviewPage(page: $page, showWeeklyReport: $showWeeklyReport) { row in
                let range = store.snapshot.interval
                if row.date < range.start || row.date >= range.end { store.select(.all) }
                requestQuery = RequestLogQuery()
                recentRequestID = row.id
                page = .requests
            }
        case .requests:
            if store.recordsGeneration < 0 { ProgressView("正在整理请求…") }
            else { RequestsPage(query: $requestQuery, result: $requestResult, recentRequestID: $recentRequestID, browser: $requestBrowser) }
        case .trends: TrendsPage().pageArrival()
        case .flow:
            if store.flowsGeneration < 0 { ProgressView("正在整理用量流向…") }
            else { FlowPage() }
        case .execution:
            if store.executionGeneration < 0 { ProgressView("正在整理执行记录…") }
            else { ExecutionPage().pageArrival() }
        case .models: ModelsPage()
        case .projects: ProjectsPage()
        case .sessions: SessionsPage(filter: $sessionFilter, browser: sessionBrowser)
        case .activity: ActivityPage().pageArrival()
        case .budget: BudgetPage().pageArrival()
        case .sources: SourcesPage().pageArrival()
        }
    }

    private var compactSubtitle: String {
        guard store.lastUpdated != nil else { return "正在读取记录" }
        if store.isCheckingCachedLedger { return "缓存账本 · 正在核对" }
        return (AppPreferences.isDemo ? "演示 · " : "") + store.scope.label + " · " + Fmt.span(store.snapshot.interval)
    }

    private var subtitle: String {
        guard let t = store.lastUpdated else { return "正在读取会话记录…" }
        if store.isCheckingCachedLedger { return "缓存账本 · 上次扫描 " + t.formatted(date: .abbreviated, time: .shortened) + " · 正在核对" }
        let scope = store.scope.label
        return (AppPreferences.isDemo ? "合成预览 · " : "") + "\(scope) · \(Fmt.span(store.snapshot.interval)) · 更新于 \(t.formatted(date: .omitted, time: .shortened))"
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(id: "tokenlens.range", placement: .principal) {
            RangePicker(compact: compactToolbar)
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarItem(id: "tokenlens.source", placement: .primaryAction) {
            Menu {
                Picker("来源", selection: Binding(
                    get: { store.scope },
                    set: { store.selectScope($0) }
                )) {
                    Label("全部来源", systemImage: "square.stack.3d.up").tag(UsageScope.all)
                    Divider()
                    ForEach(Vendor.allCases) { v in
                        Label(v.label, systemImage: v.symbol).tag(UsageScope.vendor(v))
                    }
                    Divider()
                    Label("Antigravity · 客户端", systemImage: Client.antigravity.symbol).tag(UsageScope.antigravity)
                }
                .pickerStyle(.inline)
            } label: {
                Label(store.scope.label,
                      systemImage: store.scope == .all ? "line.3.horizontal.decrease.circle"
                                                             : "line.3.horizontal.decrease.circle.fill")
            }
            .help("按来源筛选 · " + store.scope.label)
        }

        ToolbarItem(id: "tokenlens.export", placement: .primaryAction) {
            Menu {
                Button("生成用量周报…") { showWeeklyReport = true }
                Divider()
                if page == .requests {
                    let ready = store.appliedRevision == store.revision && requestResult.matches(requestQuery, generation: store.analysisGeneration)
                    Button(ready ? "导出筛选结果（\(requestResult.count) 条）…" : "正在筛选…") {
                        export(UsageStore.requestCSV(rows: requestResult.rows, currency: settings.currency), name: "TokenLens-请求")
                    }.disabled(!ready || requestResult.count == 0)
                } else {
                    Button("导出范围内请求 (CSV)…") { export(store.csvRequests(), name: "TokenLens-请求") }
                }
                Button(page == .sessions ? "导出筛选后的会话 (CSV)…" : "导出范围内会话 (CSV)…") {
                    let rows = page == .sessions ? sessionFilter.apply(to: store.snapshot.sessions) : store.snapshot.sessions
                    export(UsageStore.csvSessions(rows, currency: settings.currency), name: "TokenLens-会话")
                }
                Button("导出按\(store.snapshot.unit == .hour ? "小时" : "天")明细 (CSV)…") {
                    export(UsageStore.csvDaily(store.snapshot.buckets, unit: store.snapshot.unit, currency: settings.currency), name: "TokenLens-明细")
                }
            } label: {
                Label("导出", systemImage: "square.and.arrow.up")
            }
            .disabled(!store.pricingIsCurrent)
            .help(store.pricingIsCurrent ? "导出 CSV" : "正在更新费用")
        }

        ToolbarItem(id: "tokenlens.refresh", placement: .primaryAction) {
            Button {
                if !suppressMotion { refreshPulse &+= 1 }
                Task { await store.reload() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
                    .symbolEffect(.rotate, options: .speed(1.5), value: refreshPulse)
            }
            .keyboardShortcut("r")
            .help("刷新（⌘R）\n" + subtitle)
        }
    }

    private func export(_ csv: @autoclosure () -> String, name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(name)-\(store.range.label).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // BOM so Excel opens the Chinese headers as UTF-8.
        do {
            try ("\u{FEFF}" + csv()).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

struct Sidebar: View {
    @Binding var page: Page
    @Environment(UsageStore.self) private var store

    var body: some View {
        List(selection: Binding(get: { page }, set: { if let p = $0 { page = p } })) {
            Section("监控") {
                ForEach(Page.monitor) { p in
                    SidebarPageLabel(destination: p, selected: p == page).tag(p)
                }
            }
            Section("分析") {
                ForEach(Page.analysis) { p in
                    SidebarPageLabel(destination: p, selected: p == page).tag(p)
                }
            }
            Section("管理") {
                ForEach(Page.manage) { p in
                    SidebarPageLabel(destination: p, selected: p == page).tag(p)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { SidebarSummary().environment(\.boostCounting, store.boost.enabled).padding(10) }
    }
}

/// Play the sidebar symbol once, independently of the destination’s entrance.
private struct SidebarPageLabel: View {
    let destination: Page
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.pageVisit) private var visit
    @ViewState private var pulse = 0

    var body: some View {
        Label {
            Text(destination.title)
        } icon: {
            Image(systemName: destination.symbol)
                .symbolEffect(.bounce.byLayer, options: .speed(1.8), value: pulse)
        }
        .onChange(of: selected) { _, selected in
            if selected && visit.animated && !reduced && !disabled { pulse &+= 1 }
        }
    }
}

/// Totals for the range picked in the toolbar, so switching ranges visibly changes it.
struct SidebarSummary: View {
    @Environment(\.pixelLength) private var pixel
    @Environment(UsageStore.self) private var store

    var body: some View {
        let t = store.snapshot.totals
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                AppIconView().frame(width: 18, height: 18)
                Text(store.snapshot.rangeTitle).font(.mono(11.5, weight: .semibold)).lineLimit(1)
                Spacer()
                Text(Fmt.span(store.snapshot.interval)).font(.mono(9.5)).foregroundStyle(.tertiary).lineLimit(1)
            }
            RollingNumber(Fmt.tokens(t.total), value: Double(t.total), counting: Fmt.compact)
                .font(.mono(20, weight: .semibold))
            HStack {
                RollingNumber(Fmt.coveredMoney(t, approximate: true), value: t.cost,
                              counting: { Fmt.coveredMoney(t, value: $0, approximate: true) })
                Spacer()
                RollingNumber("\(t.requests) 次", value: Double(t.requests), counting: { String(Int($0.rounded())) + " 次" })
            }
            .font(.mono(11).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(11)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: pixel))
    }
}

// MARK: - Shared chart pieces

/// What a trend chart stacks by.
enum StackMode: String, CaseIterable, Identifiable {
    case kind, vendor, model
    var id: String { rawValue }
    var label: String {
        switch self {
        case .kind: "按类型"
        case .vendor: "按来源"
        case .model: "按模型"
        }
    }
}

enum TrendMetric: String, CaseIterable, Identifiable {
    case tokens, cost, output, requests
    var id: String { rawValue }
    var label: String {
        switch self {
        case .tokens: "Token"
        case .cost: "费用"
        case .output: "输出"
        case .requests: "请求"
        }
    }

    /// Axis labels: whole currency units, so the baseline reads "¥0", not "¥0.00".
    func axis(_ v: Double) -> String {
        self == .cost ? Fmt.money(v, digits: v == 0 || v >= 10 ? 0 : 2) : format(v)
    }

    func format(_ v: Double) -> String {
        switch self {
        case .cost: Fmt.money(v, digits: v >= 100 ? 0 : 2)
        case .requests: Int(v).formatted()
        default: Fmt.compact(v)
        }
    }
}

private struct TrendPoint {
    let date: Date
    let series: String
    let value: Double
    let opacity: CGFloat
}

struct SeriesKey: Hashable {
    let name: String
    let color: Color
    var modelID: String? = nil
    var chartKey: String { modelID ?? name }
}

/// Stacked bar chart over the snapshot's buckets with a hover tooltip.
struct StackedTrendChart: View {
    let snapshot: Snapshot
    let metric: TrendMetric
    let stack: StackMode
    var height: CGFloat = 260
    var showLegend = true
    @ViewState private var rawSelection: Date?
    @Environment(UsageStore.self) private var store

    private var unit: Calendar.Component { snapshot.unit }

    /// Series in fixed order; colour follows the entity.
    var series: [SeriesKey] {
        switch (metric, stack) {
        case (.tokens, .kind): return TokenKind.allCases.map { SeriesKey(name: $0.label, color: $0.color) }
        case (_, .vendor): return snapshot.vendors.map { SeriesKey(name: $0.vendor.label, color: $0.vendor.color) }
        case (_, .model):
            let models = snapshot.models.prefix(7)
            let byLabel = Dictionary(grouping: models, by: \.name)
            return models.map { model in
                let label = byLabel[model.name]?.count == 1 ? model.name : model.model
                return SeriesKey(name: label, color: model.color, modelID: model.model)
            }
                + (snapshot.models.count > 7 ? [SeriesKey(name: "其他模型", color: Palette.other)] : [])
        default: return [SeriesKey(name: metric.label, color: Palette.accent)]
        }
    }

    private func value(_ b: Bucket, _ key: SeriesKey, topModels: Set<String>) -> Double {
        switch (metric, stack) {
        case (.tokens, .kind):
            let kind = TokenKind.allCases.first { $0.label == key.name }!
            return Double(b.totals.value(kind))
        case (.tokens, .vendor):
            return Double(b.tokensByVendor[vendor(key)] ?? 0)
        case (.cost, .vendor):
            return b.costByVendor[vendor(key)]?.value ?? 0
        case (.tokens, .model), (.cost, .model):
            if let model = key.modelID {
                return metric == .cost ? b.costByModel[model, default: 0] : Double(b.tokensByModel[model, default: 0])
            }
            if metric == .cost {
                return b.costByModel.filter { !topModels.contains($0.key) }.values.reduce(0, +)
            }
            return Double(b.tokensByModel.filter { !topModels.contains($0.key) }.values.reduce(0, +))
        default:
            return scalar(b)
        }
    }

    private func vendor(_ key: SeriesKey) -> Vendor { Vendor.allCases.first { $0.label == key.name } ?? .other }

    private func scalar(_ b: Bucket) -> Double {
        switch metric {
        case .tokens: Double(b.tokens)
        case .cost: b.cost
        case .output: Double(b.output)
        case .requests: Double(b.requests)
        }
    }

    /// Model stacking only has per-model cost; token/request metrics fall back to a single series there.
    private var effectiveSeries: [SeriesKey] {
        if stack == .model && (metric == .output || metric == .requests) {
            return [SeriesKey(name: metric.label, color: Palette.accent)]
        }
        if stack == .kind && metric != .tokens { return [SeriesKey(name: metric.label, color: Palette.accent)] }
        if stack == .vendor && (metric == .output || metric == .requests) {
            return [SeriesKey(name: metric.label, color: Palette.accent)]
        }
        return series
    }

    private var selectedBucket: Bucket? {
        guard let rawSelection else { return nil }
        let cal = Calendar.current
        return snapshot.buckets.first { cal.isDate($0.date, equalTo: rawSelection, toGranularity: unit) }
    }

    var body: some View {
        let keys = effectiveSeries
        let selected = selectedBucket
        let count = max(1, snapshot.buckets.count)
        let stride = unit == .hour ? max(1, count / 8) : max(1, Int((Double(count) / 8).rounded(.up)))
        let topModels = stack == .model ? Set(snapshot.models.prefix(7).map(\.model)) : []
        var points: [TrendPoint] = []
        points.reserveCapacity(snapshot.buckets.count * keys.count)
        var highest = 0.0001
        for bucket in snapshot.buckets {
            var total = 0.0
            for key in keys {
                let amount = keys.count == 1 ? scalar(bucket) : value(bucket, key, topModels: topModels)
                points.append(TrendPoint(date: bucket.date, series: key.chartKey, value: amount,
                                         opacity: selected == nil || selected?.date == bucket.date ? 1 : 0.4))
                total += amount
            }
            highest = max(highest, total)
        }
        return VStack(alignment: .leading, spacing: 8) {
            if showLegend && keys.count > 1 {
                LegendRow(items: keys.map { ($0.name, $0.color) })
            }
            chart(points: points, keys: keys, selected: selected, top: highest * 1.06, stride: stride,
                  topModels: topModels)
                .drawOn(trigger: "\(store.appliedRevision)-\(metric.rawValue)-\(stack.rawValue)")
                .frame(height: height)
        }
    }

    private func chart(points: [TrendPoint], keys: [SeriesKey], selected: Bucket?, top: Double, stride: Int,
                       topModels: Set<String>) -> some View {
        let count = max(1, snapshot.buckets.count)
        return Chart {
            BarPlot(points, x: .value("时间", \.date, unit: unit), y: .value("值", \.value),
                    width: count <= 8 ? .fixed(min(34, 180.0 / Double(count))) : .ratio(0.64))
                .foregroundStyle(by: .value("系列", \.series))
                .opacity(\.opacity)
                .cornerRadius(2.5)
            if let selected {
                RuleMark(x: .value("时间", selected.date, unit: unit))
                    .foregroundStyle(Color.primary.opacity(0.10))
                    .annotation(position: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        tooltip(selected, keys: keys, topModels: topModels)
                    }
            }
        }
        .chartForegroundStyleScale(domain: keys.map(\.chartKey), range: keys.map(\.color))
        .chartLegend(.hidden)
        .chartXSelection(value: $rawSelection)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.65, dash: [3, 4])).foregroundStyle(Color.primary.opacity(0.16))
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text(metric.axis(d)).font(.mono(9.5)).monospacedDigit() }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: unit, count: stride)) { _ in
                AxisValueLabel(format: unit == .hour ? .dateTime.hour() : .dateTime.month(.defaultDigits).day(),
                               centered: true)
                    .font(.mono(9.5))
            }
        }
        .chartYScale(domain: 0...top)
        .transaction(value: store.appliedRevision) { $0.animation = nil }
        .animation(Motion.hover, value: selected?.date)
    }

    private func tooltip(_ b: Bucket, keys: [SeriesKey], topModels: Set<String>) -> some View {
        TooltipSurface {
            Text(b.date.formatted(unit == .hour ? .dateTime.month().day().hour()
                                                : .dateTime.month().day().weekday(.abbreviated)))
                .font(.mono(11, weight: .semibold))
            if keys.count > 1 {
                ForEach(keys, id: \.chartKey) { k in
                    let v = value(b, k, topModels: topModels)
                    if v > 0 { TooltipRow(color: k.color, label: k.name, value: metric.format(v)) }
                }
                Divider()
            }
            TooltipRow(color: nil, label: "合计", value: metric == .cost ? Fmt.coveredMoney(b.totals) : metric.format(scalar(b)))
            if metric != .cost { TooltipRow(color: nil, label: "费用", value: Fmt.coveredMoney(b.totals)) }
            if metric != .requests { TooltipRow(color: nil, label: "请求", value: "\(b.requests)") }
        }
    }
}
