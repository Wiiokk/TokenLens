import SwiftUI
import Charts

// MARK: - Trends

struct TrendsPage: View {
    @Environment(UsageStore.self) private var store
    @AppStorage("trendMetric") private var metric: TrendMetric = .tokens
    @AppStorage("trendStack") private var stack: StackMode = .kind
    @ViewState private var cursor = TrendCursor()

    @ViewState private var comparing = false

    var body: some View {
        let s = store.snapshot
        ScrollView {
            LazyVStack(spacing: 10) {
                SummaryStrip(items: summary(s))

                GlassCard(spacing: 12) {
                    HStack {
                        Text(tr("用量趋势")).font(.system(size: 17, weight: .semibold))
                        Spacer()
                        Button { comparing = true } label: {
                            Label(tr("对比时段"), systemImage: "rectangle.split.2x1")
                        }.controlSize(.small)
                    }
                    HStack(spacing: 9) {
                        GlassSegments(tr("指标"), selection: $metric, values: TrendMetric.allCases, label: \.label)
                            .fixedSize()
                        if metric == .tokens || metric == .cost {
                            Picker(tr("分组"), selection: $stack) {
                                ForEach(StackMode.allCases) { mode in
                                    Text(metric == .cost && mode == .kind ? tr("合计") : mode.label).tag(mode)
                                }
                            }.pickerStyle(.menu).labelsHidden().fixedSize()
                                .interactionMotion(value: stack)
                        }
                        Spacer()
                        Text(s.unit == .hour ? tr("按小时") : tr("按天"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .interactionMotion(value: metric)
                    if s.totals.pricedRecords + s.totals.unpriced == 0 {
                        EmptyHint(text: tr("所选时段没有记录")).frame(height: 190)
                    } else if metric == .cost && s.totals.amount.entirelyUnpriced {
                        EmptyHint(text: tr("当前范围的记录均未定价")).frame(height: 190)
                    } else {
                        if metric == .cost && s.totals.unpriced > 0 {
                            Text(tr("已计费用 · ") + String(s.totals.unpriced) + tr(" 条待核"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        StackedTrendChart(snapshot: s, metric: metric, stack: stack, height: 190, sharedCursor: cursor)
                    }
                }

                HStack(spacing: 10) {
                    CumulativeCard(title: tr("累计 Token"), color: Palette.accent, series: TrendSeries(s.buckets, metric: .tokens),
                                   hourly: s.unit == .hour, cursor: cursor)
                    if s.totals.amount.entirelyUnpriced {
                        GlassCard {
                            CardHeader(title: tr("累计费用"), symbol: "sum")
                            EmptyHint(text: tr("当前范围的记录均未定价")).frame(height: 140)
                        }
                    } else {
                        CumulativeCard(title: s.totals.unpriced > 0 ? tr("累计已计费用") : tr("累计费用"), color: Palette.series(6),
                                       series: TrendSeries(s.buckets, metric: .cost), hourly: s.unit == .hour, cursor: cursor)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                GlassCard(spacing: 8) {
                    CardHeader(title: s.unit == .hour ? tr("每小时明细") : tr("每日明细"),
                               symbol: "tablecells", tag: "detail")
                    BucketTable(buckets: s.buckets.filter { $0.totals.pricedRecords + $0.totals.unpriced > 0 }.reversed(), unit: s.unit)
                        .frame(height: 300)
                }
            }
            .padding(14)
        }
        .lensSheet(isPresented: $comparing) { PeriodComparisonSheet(current: s.interval) }
        .onChange(of: s.interval) { cursor.reset() }
        .onChange(of: s.unit) { cursor.reset() }
        .onChange(of: store.scope) { cursor.reset() }
        .onDisappear { cursor.reset() }
    }

    private func summary(_ s: Snapshot) -> [SummaryStrip.Item] {
        let t = s.totals
        let active = max(1, s.buckets.filter { $0.tokens > 0 }.count)
        let peak = s.peakBucket
        let delta: String = {
            guard let p = s.previous, p.total > 0 else { return "—" }
            let c = Double(t.total - p.total) / Double(p.total)
            return (c >= 0 ? "+" : "−") + Fmt.percent(abs(c), digits: 0)
        }()
        return [
            .init(label: s.rangeTitle + tr("总量"), value: Fmt.tokens(t.total), note: tr("\(t.requests) 次")),
            .init(label: s.unit == .hour ? tr("活跃小时均值") : tr("活跃日均"), value: Fmt.tokens(t.total / active),
                  note: Fmt.unitCost(t, per: active, unit: "")),
            .init(label: tr("峰值"), value: peak.map { Fmt.tokens($0.tokens) } ?? "—",
                  note: peak.map { $0.date.formatted(s.unit == .hour ? .dateTime.hour() : .dateTime.month(.defaultDigits).day()) }),
            .init(label: tr("费用"), value: Fmt.coveredMoney(t), note: Fmt.unitCost(t, per: t.total, scale: 1_000_000, unit: "/M")),
            .init(label: tr("较上一周期"), value: delta),
        ]
    }
}

struct CumulativeCard: View {
    @Environment(UsageStore.self) private var store
    let title: String
    let color: Color
    let series: TrendSeries
    let hourly: Bool
    let cursor: TrendCursor

    var body: some View {
        let points = series.cumulative.points.indices.map { (Double($0) + 0.5, series.value($0)) }
        let last = points.last?.1 ?? 0
        let axis = series.cumulative.axisTicks
        GlassCard {
            TrendReadout(title: title, series: series, hourly: hourly, cursor: cursor)
            Chart {
                ForEach(series.runs, id: \.lowerBound) { run in
                    if run.count > 1 {
                        AreaPlot(points[run], x: .value(tr("时段"), \.0), y: .value(tr("累计"), \.1))
                            .foregroundStyle(LinearGradient(colors: [color.opacity(0.23), color.opacity(0.015)],
                                                            startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.stepEnd)
                        LinePlot(points[run], x: .value(tr("时段"), \.0), y: .value(tr("累计"), \.1))
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                            .interpolationMethod(.stepEnd)
                    }
                    let end = points[run.upperBound - 1]
                    PointMark(x: .value(tr("时段"), end.0), y: .value(tr("累计"), end.1))
                        .foregroundStyle(color).symbolSize(22)
                }
            }
            .drawOn(trigger: store.appliedRevision)
            .chartXScale(domain: 0...Double(max(1, series.count)), range: .plotDimension(padding: 0))
            .chartOverlay { proxy in
                TrendGuide(cursor: cursor, source: series.metric == .cost ? .cost : .tokens,
                           series: series, proxy: proxy, color: color) { _ in EmptyView() }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.primary.opacity(0.1))
                    AxisValueLabel { if let d = v.as(Double.self) { Text(series.metric.axis(d)).font(.mono(9.5)) } }
                }
            }
            .chartXAxis {
                AxisMarks(values: axis) { tick in
                    if let x = tick.as(Double.self), points.indices.contains(Int(x)) {
                        let anchor: UnitPoint = x == axis.first ? .topLeading : x == axis.last ? .topTrailing : .top
                        AxisValueLabel(centered: false, anchor: anchor) {
                            Text(series.cumulative.points[Int(x)].date, format: hourly ? .dateTime.hour() : .dateTime.month(.defaultDigits).day())
                                .font(.mono(9.5))
                        }
                    }
                }
            }
            .chartYScale(domain: 0...max(0.001, last * 1.12))
            .padding(.top, 5)
            .frame(height: 108)
        }
    }

}

private struct TrendReadout: View {
    let title: String
    let series: TrendSeries
    let hourly: Bool
    let cursor: TrendCursor

    var body: some View {
        let selected = cursor.selected.flatMap { series.gaps.indices.contains($0) ? $0 : nil }
        let index = selected ?? series.cumulative.points.indices.last
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            if let selected {
                if cursor.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary) }
                Text(series.cumulative.points[selected].date, format: hourly ? .dateTime.hour() : .dateTime.month().day())
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        Group {
            if let selected, let gap = series.gaps[selected] {
                Text(localizedLabel(gap.rawValue)).foregroundStyle(.secondary)
            } else if let index, !series.runs.isEmpty {
                Text(series.metric == .cost ? Fmt.money(series.value(index)) : Fmt.compact(series.value(index)))
            } else {
                Text(tr("无记录")).foregroundStyle(.secondary)
            }
        }
        .font(.mono(20, weight: .semibold)).monospacedDigit()
    }
}

struct BucketTable: View {
    let buckets: [Bucket]
    let unit: Calendar.Component

    var body: some View {
        Table(buckets) {
            TableColumn(unit == .hour ? tr("时间") : tr("日期")) { (b: Bucket) in
                Text(b.date.formatted(unit == .hour ? .dateTime.month(.defaultDigits).day().hour() : .dateTime.month(.defaultDigits).day().weekday()))
            }
            .width(min: 90, ideal: 120)
            TableColumn(tr("请求")) { (b: Bucket) in RollingNumber("\(b.requests)", value: Double(b.requests)).monospacedDigit() }.width(min: 40, ideal: 56)
            TableColumn(tr("新输入")) { (b: Bucket) in RollingNumber(Fmt.tokens(b.totals.input), value: Double(b.totals.input)).monospacedDigit() }.width(min: 50, ideal: 70)
            TableColumn(tr("缓存写入")) { (b: Bucket) in RollingNumber(Fmt.tokens(b.totals.cacheWrite), value: Double(b.totals.cacheWrite)).monospacedDigit() }.width(min: 50, ideal: 76)
            TableColumn(tr("缓存读取")) { (b: Bucket) in RollingNumber(Fmt.tokens(b.totals.cacheRead), value: Double(b.totals.cacheRead)).monospacedDigit() }.width(min: 50, ideal: 76)
            TableColumn(tr("输出")) { (b: Bucket) in RollingNumber(Fmt.tokens(b.totals.output), value: Double(b.totals.output)).monospacedDigit() }.width(min: 50, ideal: 70)
            TableColumn(tr("总 Token")) { (b: Bucket) in RollingNumber(Fmt.tokens(b.tokens), value: Double(b.tokens)).monospacedDigit().fontWeight(.semibold) }
                .width(min: 56, ideal: 80)
            TableColumn(tr("费用")) { (b: Bucket) in RollingNumber(Fmt.coveredMoney(b.totals), value: b.cost).monospacedDigit() }.width(min: 56, ideal: 84)
        }
        .font(.mono(11))
        .scrollContentBackground(.hidden)
        .tableStyle(.inset(alternatesRowBackgrounds: false))
    }
}

// MARK: - Models

struct ModelsPage: View {
    let tableCache: NativeTableCache<ModelTable.Coordinator>
    @ViewState private var review = false
    @Environment(UsageStore.self) private var store

    var body: some View {
        let s = store.snapshot
        let total = max(1, s.totals.total)
        let totalCost = max(0.000001, s.totals.cost)
        let peakTokens = Double(max(1, s.models.first?.tokens ?? 1))
        let byCost = s.models.sorted { $0.cost > $1.cost }
        let peakCost = max(0.000001, byCost.first?.cost ?? 1)
        ScrollView {
            LazyVStack(spacing: 10) {
                SummaryStrip(items: summary(s))

                HStack(alignment: .top, spacing: 10) {
                    GlassCard(spacing: 8) {
                        CardHeader(title: tr("Token 占比"), symbol: "cpu") {
                            Button { review = true } label: {
                                Label(tr("用量复盘"), systemImage: "chart.bar.xaxis")
                            }.controlSize(.small).disabled(store.appliedRevision != store.revision)
                                .lensSheet(isPresented: $review) { UsageReviewSheet() }
                        }
                        if s.models.isEmpty { EmptyHint() } else {
                            RankedBarList(rows: s.models.prefix(8).map { m in
                                RankedRow(id: m.id, name: m.name, detail: m.vendor.label, color: m.color,
                                          fraction: Double(m.tokens) / peakTokens, value: Fmt.tokens(m.tokens),
                                          share: Double(m.tokens) / Double(total))
                            }, nameWidth: 150)
                        }
                    }
                    GlassCard(spacing: 8) {
                        CardHeader(title: tr("费用占比"), subtitle: s.totals.unpriced == 0 ? tr("全部计价") : tr("\(s.totals.unpriced) 条待核 · 已计下限"), symbol: "yensign.circle", tag: "cost") { OpenPriceSettingsButton() }
                        if byCost.isEmpty { EmptyHint() } else {
                            RankedBarList(rows: byCost.prefix(8).map { m in
                                RankedRow(id: m.id, name: m.name, detail: m.vendor.label, color: m.color,
                                          fraction: m.cost / peakCost, value: Fmt.coveredMoney(m.totals),
                                          share: m.totals.pricedRecords > 0 ? m.cost / totalCost : nil)
                            }, nameWidth: 150)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                GlassCard(padding: 8) {
                    ModelTable(rows: s.models, cache: tableCache)
                        .frame(height: CGFloat(min(12, max(3, s.models.count))) * 34 + 34)
                }
            }
            .padding(14)
        }
    }

    private func summary(_ s: Snapshot) -> [SummaryStrip.Item] {
        let t = s.totals
        let top = s.models.first
        let unpriced = s.models.filter { $0.totals.unpriced > 0 }.count
        return [
            .init(label: tr("模型"), value: "\(s.models.count)", note: s.vendors.map(\.vendor.label).joined(separator: " · ")),
            .init(label: tr("主力模型"), value: top?.name ?? "—",
                  note: top.map { Fmt.percent(Double($0.tokens) / Double(max(1, t.total)), digits: 0) }, isName: true),
            .init(label: tr("综合单价"), value: Fmt.unitCost(t, per: t.total, scale: 1_000_000, unit: "/M")),
            .init(label: tr("缓存节省"), value: Fmt.coveredMoney(t, value: t.saved)),
            .init(label: tr("金额待核模型"), value: "\(unpriced)", note: unpriced > 0 ? tr("查看价格设置") : (s.models.isEmpty ? nil : tr("当前记录均已计价"))),
        ]
    }
}

// MARK: - Projects

struct ProjectsPage: View {
    @Environment(UsageStore.self) private var store

    @ViewState private var managing = false
    @ViewState private var story: LocalProject?

    var body: some View {
        let s = store.snapshot
        let total = max(1, s.totals.total)
        let peak = Double(max(1, s.projects.first?.tokens ?? 1))
        ScrollView {
            LazyVStack(spacing: 10) {
                SummaryStrip(items: summary(s))

                GlassCard(spacing: 8) {
                    CardHeader(title: tr("项目排行"), subtitle: tr("前 12 个"), symbol: "folder") {
                        Menu(tr("项目里程碑")) {
                            ForEach(store.projectCatalog.groups) { p in
                                Button(store.projectCatalog.label(p.id)) { story = p }
                            }
                        }.fixedSize().controlSize(.small).disabled(store.projectCatalog.groups.isEmpty)
                        Button(tr("归并项目")) { managing = true }.controlSize(.small)
                    }
                    if s.projects.isEmpty { EmptyHint() } else {
                        RankedBarList(rows: s.projects.prefix(12).map { p in
                            RankedRow(id: p.id, name: p.name,
                                      detail: tr("\(p.sessions) 个会话") + (p.branches.isEmpty ? "" : " · " + p.branches.prefix(3).joined(separator: ", ")),
                                      color: p.vendors.count == 1 ? p.vendors[0].color : Palette.accent,
                                      fraction: Double(p.tokens) / peak, value: Fmt.tokens(p.tokens),
                                      secondary: Fmt.coveredMoney(p.totals), share: Double(p.tokens) / Double(total))
                        }, nameWidth: 230)
                    }
                    Text(tr("单一来源 · 来源色　多来源 · 蓝色"))
                        .font(.mono(9.5)).foregroundStyle(.tertiary)
                }

                GlassCard(padding: 8) {
                    ProjectTable(rows: s.projects)
                        .frame(height: CGFloat(min(14, max(3, s.projects.count))) * 26 + 34)
                }
            }
            .padding(14)
        }
        .lensSheet(isPresented: $managing) { ProjectManagerSheet() }
        .lensSheet(item: $story) { ProjectStoryView(projectID: $0.id) }
    }

    private func summary(_ s: Snapshot) -> [SummaryStrip.Item] {
        let top = s.projects.first
        let loose = s.projects.first { $0.name == "无文件夹会话" }
        return [
            .init(label: tr("项目"), value: "\(s.projects.count)"),
            .init(label: tr("会话"), value: "\(s.sessionCount)"),
            .init(label: tr("用量最多"), value: top?.name ?? "—", note: top.map { Fmt.tokens($0.tokens) }, isName: true),
            .init(label: "无文件夹会话", value: loose.map { Fmt.percent(Double($0.tokens) / Double(max(1, s.totals.total)), digits: 0) } ?? "0%",
                  note: tr("占总量")),
        ]
    }
}

struct ProjectTable: View {
    let rows: [ProjectRow]
    // UsageStore publishes projects in this order. Only user-selected sorts need another pass.
    private static let rankedOrder = [KeyPathComparator(\ProjectRow.tokens, order: .reverse)]
    @ViewState private var sortOrder = Self.rankedOrder
    @ViewState private var columns = ColumnStore<ProjectRow>(key: "projects").load()

    var body: some View {
        Table(of: ProjectRow.self, sortOrder: $sortOrder, columnCustomization: $columns) {
            TableColumn(tr("项目"), value: \ProjectRow.name) { (p: ProjectRow) in
                Label(p.name, systemImage: p.name == "无文件夹会话" ? "tray" : "folder").fontWeight(.medium)
            }
            .width(min: 140, ideal: 220).customizationID("name")
            TableColumn(tr("来源")) { (p: ProjectRow) in
                HStack(spacing: 3) { ForEach(p.vendors) { Swatch(color: $0.color, size: 7).help($0.label) } }
            }
            .width(min: 36, ideal: 48).customizationID("vendor")
            TableColumn(tr("分支"), value: \ProjectRow.branchesText) { (p: ProjectRow) in
                Text(p.branchesText.isEmpty ? "—" : p.branchesText).foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 120).customizationID("branch")
            TableColumn(tr("会话"), value: \ProjectRow.sessions) { (p: ProjectRow) in RollingNumber("\(p.sessions)", value: Double(p.sessions)) }
                .width(min: 36, ideal: 50).customizationID("sessions")
            TableColumn(tr("请求"), value: \ProjectRow.requests) { (p: ProjectRow) in RollingNumber("\(p.requests)", value: Double(p.requests)) }
                .width(min: 40, ideal: 56).customizationID("req")
            TableColumn(tr("总 Token"), value: \ProjectRow.tokens) { (p: ProjectRow) in RollingNumber(Fmt.tokens(p.tokens), value: Double(p.tokens)).fontWeight(.semibold) }
                .width(min: 56, ideal: 80).customizationID("tokens")
            TableColumn(tr("费用"), value: \ProjectRow.cost) { (p: ProjectRow) in RollingNumber(Fmt.coveredMoney(p.totals), value: p.cost) }
                .width(min: 56, ideal: 84).customizationID("cost")
            TableColumn(tr("最近活跃"), value: \ProjectRow.lastActive) { (p: ProjectRow) in
                Text(Fmt.stamp(p.lastActive)).foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 100).customizationID("last")
        } rows: {
            ForEach(sortOrder == Self.rankedOrder ? rows : rows.sorted(using: sortOrder)) { TableRow($0) }
        }
        .font(.mono(11))
        .monospacedDigit()
        .scrollContentBackground(.hidden)
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .onChange(of: columns) { _, c in ColumnStore<ProjectRow>(key: "projects").save(c) }
    }
}
