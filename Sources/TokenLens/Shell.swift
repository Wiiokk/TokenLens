import SwiftUI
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

/// The toolbar's range control; the last segment opens a days editor.
struct RangePicker: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var editing = false

    var body: some View {
        HStack(spacing: 6) {
            Picker("时间范围", selection: Binding(
                get: { store.range },
                set: { r in
                    if r == .custom { editing = true }
                    else { store.select(r) }
                }
            )) {
                ForEach(TimeRange.allCases) { r in
                    Text(r.label).tag(r)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("时间范围")
            if store.range == .custom {
                Button { editing = true } label: { Image(systemName: "slider.horizontal.3") }
                    .help("修改日期范围")
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .popover(isPresented: $editing, arrowEdge: .bottom) { CustomPeriodEditor(period: store.customPeriod) }
    }
}

struct RootView: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var motionDisabled
    @AppStorage("page", store: AppPreferences.defaults) private var page: Page = .overview
    @ViewState private var showWeeklyReport = false
    @ViewState private var recentRequestID: String?
    @ViewState private var requestQuery = RequestLogQuery()
    @ViewState private var requestResult = RequestLogResult()
    @ViewState private var sessionFilter = SessionLogFilter()

    var body: some View {
        NavigationSplitView {
            Sidebar(page: $page)
                .navigationSplitViewColumnWidth(min: 176, ideal: 196, max: 240)
        } detail: {
            NavigationSurface(selection: page) { detail }
                .navigationTitle(page.title)
                .navigationSubtitle(subtitle)
                .toolbar { toolbar }
        }
        .frame(minWidth: 960, minHeight: 620)
        .background(WindowBackdrop())
        .background(WindowAccessor())
        .fontDesign(settings.codeFont ? .monospaced : .default)
        .id(settings.codeFont)
        .preferredColorScheme(settings.theme.scheme)
        .sheet(isPresented: $showWeeklyReport) { WeeklyReportSheet() }
        .transaction { transaction in
            if reduceMotion || motionDisabled {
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
        case .requests: RequestsPage(query: $requestQuery, result: $requestResult, recentRequestID: $recentRequestID)
        case .trends: TrendsPage()
        case .flow: FlowPage()
        case .execution: ExecutionPage()
        case .models: ModelsPage()
        case .projects: ProjectsPage()
        case .sessions: SessionsPage(filter: $sessionFilter)
        case .activity: ActivityPage()
        case .budget: BudgetPage()
        case .sources: SourcesPage()
        }
    }

    private var subtitle: String {
        guard let t = store.lastUpdated else { return "正在读取会话记录…" }
        if store.isCheckingCachedLedger { return "缓存账本 · 上次扫描 " + t.formatted(date: .abbreviated, time: .shortened) + " · 正在核对" }
        let scope = store.vendorFilter?.label ?? "全部来源"
        return (AppPreferences.isDemo ? "合成预览 · " : "") + "\(scope) · \(Fmt.span(store.snapshot.interval)) · 更新于 \(t.formatted(date: .omitted, time: .shortened))"
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            RangePicker()
        }

        ToolbarItem(placement: .primaryAction) {
            Menu {
                Picker("来源", selection: Binding(
                    get: { store.vendorFilter },
                    set: { store.filter($0) }
                )) {
                    Label("全部来源", systemImage: "square.stack.3d.up").tag(Vendor?.none)
                    Divider()
                    ForEach(Vendor.allCases) { v in
                        Label(v.label, systemImage: v.symbol).tag(Vendor?.some(v))
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label(store.vendorFilter?.label ?? "全部来源",
                      systemImage: store.vendorFilter == nil ? "line.3.horizontal.decrease.circle"
                                                             : "line.3.horizontal.decrease.circle.fill")
            }
            .help("按来源筛选")
        }

        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("生成用量周报…") { showWeeklyReport = true }
                Divider()
                if page == .requests {
                    let ready = requestResult.query == requestQuery && requestResult.generation == store.analysisGeneration
                    Button(ready ? "导出筛选结果（\(requestResult.rows.count) 条）…" : "正在筛选…") {
                        export(UsageStore.requestCSV(rows: requestResult.rows, currency: settings.currency), name: "TokenLens-请求")
                    }.disabled(!ready || requestResult.rows.isEmpty)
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
            .help("导出 CSV")
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                Task { await store.reload() }
            } label: {
                // No spinner: reloads run every few seconds while an agent writes, and a looping animation keeps the GPU busy.
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r")
            .help("刷新（⌘R）")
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
                    Label(p.title, systemImage: p.symbol).tag(p)
                }
            }
            Section("分析") {
                ForEach(Page.analysis) { p in
                    Label(p.title, systemImage: p.symbol).tag(p)
                }
            }
            Section("管理") {
                ForEach(Page.manage) { p in
                    Label(p.title, systemImage: p.symbol).tag(p)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { SidebarSummary().padding(10) }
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
            RollingNumber(Fmt.tokens(t.total), value: Double(t.total))
                .font(.mono(20, weight: .semibold))
            HStack {
                RollingNumber(Fmt.coveredMoney(t, approximate: true), value: t.cost)
                Spacer()
                RollingNumber("\(t.requests) 次", value: Double(t.requests))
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

struct TrendPoint: Identifiable {
    let id: String
    let date: Date
    let series: String
    let value: Double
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

    private func value(_ b: Bucket, _ key: SeriesKey) -> Double {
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
            let top = Set(snapshot.models.prefix(7).map(\.model))
            if metric == .cost {
                return b.costByModel.filter { !top.contains($0.key) }.values.reduce(0, +)
            }
            return Double(b.tokensByModel.filter { !top.contains($0.key) }.values.reduce(0, +))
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

    private var points: [TrendPoint] {
        let keys = effectiveSeries
        return snapshot.buckets.flatMap { b in
            keys.map { k in
                TrendPoint(id: "\(b.date.timeIntervalSince1970)-\(k.chartKey)", date: b.date, series: k.chartKey,
                           value: keys.count == 1 ? scalar(b) : value(b, k))
            }
        }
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
        let points = self.points
        let order = Dictionary(uniqueKeysWithValues: snapshot.buckets.enumerated().map { ($1.date, $0) })
        // A fixed scale, so the axis stays still while the bars rise.
        let stacks = Dictionary(grouping: points, by: \.date).values.map { $0.reduce(0) { $0 + $1.value } }
        let top = max(stacks.max() ?? 0, 0.0001) * 1.06
        VStack(alignment: .leading, spacing: 8) {
            if showLegend && keys.count > 1 {
                LegendRow(items: keys.map { ($0.name, $0.color) })
            }
            Entrance(trigger: "\(store.appliedRevision)-\(metric.rawValue)-\(stack.rawValue)") { elapsed in
                chart(elapsed: elapsed, points: points, keys: keys, selected: selected, order: order, top: top, stride: stride)
            }
            .frame(height: height)
        }
    }

    private func chart(elapsed: Double, points: [TrendPoint], keys: [SeriesKey], selected: Bucket?,
                       order: [Date: Int], top: Double, stride: Int) -> some View {
        let count = max(1, snapshot.buckets.count)
        return Chart {
            ForEach(points) { p in
                BarMark(x: .value("时间", p.date, unit: unit),
                        y: .value("值", p.value * Motion.stagger(elapsed, index: order[p.date] ?? 0, count: count)),
                        width: count <= 8 ? .fixed(min(34, 180.0 / Double(count))) : .ratio(0.64))
                    .foregroundStyle(by: .value("系列", p.series))
                    .cornerRadius(2.5)
                    .opacity(selected == nil || selected?.date == p.date ? 1 : 0.4)
            }
            if let selected {
                RuleMark(x: .value("时间", selected.date, unit: unit))
                    .foregroundStyle(Color.primary.opacity(0.10))
                    .annotation(position: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        tooltip(selected, keys: keys)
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
        // Bars move only with the entrance clock; hover dims and the tooltip use their own short spring.
        .transaction(value: store.appliedRevision) { $0.animation = nil }
        .animation(Motion.hover, value: selected?.date)
    }

    private func tooltip(_ b: Bucket, keys: [SeriesKey]) -> some View {
        TooltipSurface {
            Text(b.date.formatted(unit == .hour ? .dateTime.month().day().hour()
                                                : .dateTime.month().day().weekday(.abbreviated)))
                .font(.mono(11, weight: .semibold))
            if keys.count > 1 {
                ForEach(keys, id: \.chartKey) { k in
                    let v = value(b, k)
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
