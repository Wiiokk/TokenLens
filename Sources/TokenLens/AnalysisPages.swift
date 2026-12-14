import SwiftUI
import Charts

// MARK: - Trends

struct TrendsPage: View {
    @Environment(UsageStore.self) private var store
    @AppStorage("trendMetric") private var metric: TrendMetric = .tokens
    @AppStorage("trendStack") private var stack: StackMode = .kind

    @ViewState private var comparing = false

    var body: some View {
        let s = store.snapshot
        ScrollView {
            VStack(spacing: 10) {
                SummaryStrip(items: summary(s)).reveal(0)

                GlassCard(spacing: 12) {
                    HStack {
                        Text("用量趋势").font(.system(size: 17, weight: .semibold))
                        Spacer()
                        Button { comparing = true } label: {
                            Label("对比时段", systemImage: "rectangle.split.2x1")
                        }.controlSize(.small)
                    }
                    HStack(spacing: 9) {
                        Picker("指标", selection: $metric) {
                            ForEach(TrendMetric.allCases) { Text($0.label).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 225)
                        if metric == .tokens || metric == .cost {
                            Picker("分组", selection: $stack) {
                                ForEach(StackMode.allCases) { mode in
                                    Text(metric == .cost && mode == .kind ? "合计" : mode.label).tag(mode)
                                }
                            }.pickerStyle(.menu).labelsHidden().fixedSize()
                        }
                        Spacer()
                        Text(s.unit == .hour ? "按小时" : "按天")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if s.totals.pricedRecords + s.totals.unpriced == 0 {
                        EmptyHint(text: "所选时段没有记录").frame(height: 190)
                    } else if metric == .cost && s.totals.amount.entirelyUnpriced {
                        EmptyHint(text: "当前范围的记录均未定价").frame(height: 190)
                    } else {
                        if metric == .cost && s.totals.unpriced > 0 {
                            Text("已计费用 · " + String(s.totals.unpriced) + " 条缺价")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        StackedTrendChart(snapshot: s, metric: metric, stack: stack, height: 190)
                    }
                }
                .reveal(1)

                HStack(spacing: 10) {
                    CumulativeCard(title: "累计 Token", color: Palette.accent, snapshot: s, value: { Double($0.tokens) },
                                   format: Fmt.compact, axisFormat: Fmt.compact)
                    if s.totals.amount.entirelyUnpriced {
                        GlassCard {
                            CardHeader(title: "累计费用", symbol: "sum")
                            EmptyHint(text: "当前范围的记录均未定价").frame(height: 140)
                        }
                    } else {
                        CumulativeCard(title: s.totals.unpriced > 0 ? "累计已计费用" : "累计费用", color: Palette.series(6),
                                       snapshot: s, value: { $0.cost },
                                       format: { Fmt.money($0) }, axisFormat: { Fmt.money($0, digits: 0) })
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .reveal(2)

                GlassCard(spacing: 8) {
                    CardHeader(title: s.unit == .hour ? "每小时明细" : "每日明细", subtitle: "只列出有用量的时段",
                               symbol: "tablecells", tag: "detail")
                    BucketTable(buckets: s.buckets.filter { $0.totals.pricedRecords + $0.totals.unpriced > 0 }.reversed(), unit: s.unit)
                        .frame(height: 300)
                }
                .reveal(3)
            }
            .padding(14)
        }
        .sheet(isPresented: $comparing) { PeriodComparisonSheet(current: s.interval) }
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
            .init(label: s.rangeTitle + "总量", value: Fmt.tokens(t.total), note: "\(t.requests) 次"),
            .init(label: s.unit == .hour ? "活跃小时均值" : "活跃日均", value: Fmt.tokens(t.total / active),
                  note: Fmt.unitCost(t, per: active, unit: "")),
            .init(label: "峰值", value: peak.map { Fmt.tokens($0.tokens) } ?? "—",
                  note: peak.map { $0.date.formatted(s.unit == .hour ? .dateTime.hour() : .dateTime.month(.defaultDigits).day()) }),
            .init(label: "费用", value: Fmt.coveredMoney(t), note: Fmt.unitCost(t, per: t.total, scale: 1_000_000, unit: "/M")),
            .init(label: "较上一周期", value: delta),
        ]
    }
}

struct CumulativeCard: View {
    @Environment(UsageStore.self) private var store
    let title: String
    let color: Color
    let snapshot: Snapshot
    let value: (Bucket) -> Double
    let format: (Double) -> String
    let axisFormat: (Double) -> String
    @ViewState private var selection: Date?

    var body: some View {
        let points = cumulative
        let last = points.last?.1 ?? 0
        let selected = selection.flatMap { sel in points.min { abs($0.0.timeIntervalSince(sel)) < abs($1.0.timeIntervalSince(sel)) } }
        GlassCard {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                if let selected {
                    Text(selected.0.formatted(snapshot.unit == .hour ? .dateTime.hour() : .dateTime.month().day()))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(format(selected?.1 ?? last))
                .font(.mono(20, weight: .semibold)).monospacedDigit()
            Chart {
                ForEach(points, id: \.0) { p in
                    AreaMark(x: .value("时间", p.0), y: .value("累计", p.1))
                        .foregroundStyle(LinearGradient(colors: [color.opacity(0.23), color.opacity(0.015)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.stepEnd)
                    LineMark(x: .value("时间", p.0), y: .value("累计", p.1))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                        .interpolationMethod(.stepEnd)
                }
                if let endpoint = points.last, selected == nil {
                    PointMark(x: .value("时间", endpoint.0), y: .value("累计", endpoint.1))
                        .foregroundStyle(color).symbolSize(24)
                }
                if let selected {
                    RuleMark(x: .value("时间", selected.0)).foregroundStyle(Color.primary.opacity(0.12))
                    PointMark(x: .value("时间", selected.0), y: .value("累计", selected.1))
                        .foregroundStyle(color).symbolSize(50)
                }
            }
            .drawOn(trigger: store.appliedRevision)
            .chartXSelection(value: $selection)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.primary.opacity(0.1))
                    AxisValueLabel { if let d = v.as(Double.self) { Text(axisFormat(d)).font(.mono(9.5)) } }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisValueLabel(format: snapshot.unit == .hour ? .dateTime.hour() : .dateTime.month(.defaultDigits).day())
                        .font(.mono(9.5))
                }
            }
            .chartYScale(domain: 0...max(0.001, last * 1.12))
            .padding(.top, 5)
            .frame(height: 108)
        }
    }

    private var cumulative: [(Date, Double)] {
        var running = 0.0
        return snapshot.buckets.map { b in
            running += value(b)
            return (b.date, running)
        }
    }
}

struct BucketTable: View {
    let buckets: [Bucket]
    let unit: Calendar.Component

    var body: some View {
        Table(buckets) {
            TableColumn(unit == .hour ? "时间" : "日期") { (b: Bucket) in
                Text(b.date.formatted(unit == .hour ? .dateTime.month(.defaultDigits).day().hour() : .dateTime.month(.defaultDigits).day().weekday()))
            }
            .width(min: 90, ideal: 120)
            TableColumn("请求") { (b: Bucket) in Text("\(b.requests)").monospacedDigit() }.width(min: 40, ideal: 56)
            TableColumn("新输入") { (b: Bucket) in Text(Fmt.tokens(b.totals.input)).monospacedDigit() }.width(min: 50, ideal: 70)
            TableColumn("缓存写入") { (b: Bucket) in Text(Fmt.tokens(b.totals.cacheWrite)).monospacedDigit() }.width(min: 50, ideal: 76)
            TableColumn("缓存读取") { (b: Bucket) in Text(Fmt.tokens(b.totals.cacheRead)).monospacedDigit() }.width(min: 50, ideal: 76)
            TableColumn("输出") { (b: Bucket) in Text(Fmt.tokens(b.totals.output)).monospacedDigit() }.width(min: 50, ideal: 70)
            TableColumn("总 Token") { (b: Bucket) in Text(Fmt.tokens(b.tokens)).monospacedDigit().fontWeight(.semibold) }
                .width(min: 56, ideal: 80)
            TableColumn("费用") { (b: Bucket) in Text(Fmt.coveredMoney(b.totals)).monospacedDigit() }.width(min: 56, ideal: 84)
        }
        .font(.mono(11))
        .scrollContentBackground(.hidden)
        .tableStyle(.inset(alternatesRowBackgrounds: false))
    }
}

// MARK: - Models

struct ModelsPage: View {
    @Environment(UsageStore.self) private var store

    var body: some View {
        let s = store.snapshot
        let total = max(1, s.totals.total)
        let totalCost = max(0.000001, s.totals.cost)
        let peakTokens = Double(max(1, s.models.first?.tokens ?? 1))
        let byCost = s.models.sorted { $0.cost > $1.cost }
        let peakCost = max(0.000001, byCost.first?.cost ?? 1)
        ScrollView {
            VStack(spacing: 10) {
                SummaryStrip(items: summary(s)).reveal(0)

                HStack(alignment: .top, spacing: 10) {
                    GlassCard(spacing: 8) {
                        CardHeader(title: "Token 占比", subtitle: "按 Token 排序", symbol: "cpu", tag: "tokens")
                        if s.models.isEmpty { EmptyHint() } else {
                            RankedBarList(rows: s.models.prefix(8).map { m in
                                RankedRow(id: m.id, name: m.name, detail: m.vendor.label, color: m.color,
                                          fraction: Double(m.tokens) / peakTokens, value: Fmt.tokens(m.tokens),
                                          share: Double(m.tokens) / Double(total))
                            }, nameWidth: 150)
                        }
                    }
                    GlassCard(spacing: 8) {
                        CardHeader(title: "费用占比", subtitle: s.totals.unpriced == 0 ? "按费用排序" : "按已计金额排序", symbol: "yensign.circle", tag: "cost") { OpenPriceSettingsButton() }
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
                .reveal(1)

                GlassCard(padding: 8) {
                    ModelTable(rows: s.models)
                        .frame(height: CGFloat(min(12, max(3, s.models.count))) * 34 + 34)
                }
                .reveal(2)
            }
            .padding(14)
        }
    }

    private func summary(_ s: Snapshot) -> [SummaryStrip.Item] {
        let t = s.totals
        let top = s.models.first
        let unpriced = s.models.filter { $0.totals.unpriced > 0 }.count
        return [
            .init(label: "模型", value: "\(s.models.count)", note: s.vendors.map(\.vendor.label).joined(separator: " · ")),
            .init(label: "主力模型", value: top?.name ?? "—",
                  note: top.map { Fmt.percent(Double($0.tokens) / Double(max(1, t.total)), digits: 0) }),
            .init(label: "综合单价", value: Fmt.unitCost(t, per: t.total, scale: 1_000_000, unit: "/M")),
            .init(label: "缓存节省", value: Fmt.coveredMoney(t, value: t.saved)),
            .init(label: "缺价模型", value: "\(unpriced)", note: unpriced > 0 ? "查看价格设置" : (s.models.isEmpty ? nil : "当前记录均已计价")),
        ]
    }
}

struct ModelTable: View {
    let rows: [ModelRow]
    @ViewState private var sortOrder = [KeyPathComparator(\ModelRow.tokens, order: .reverse)]
    @ViewState private var columns = ColumnStore<ModelRow>(key: "models.v2").load()

    var body: some View {
        Table(of: ModelRow.self, sortOrder: $sortOrder, columnCustomization: $columns) {
            Group {
                TableColumn("模型", value: \ModelRow.name) { (m: ModelRow) in
                    HStack(spacing: 6) {
                        Swatch(color: m.color, size: 7)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(m.name).fontWeight(.medium)
                            Text(m.model).font(.mono(9.5)).foregroundStyle(.tertiary)
                        }
                    }
                }
                .width(min: 130, ideal: 160).customizationID("name")
                TableColumn("来源", value: \ModelRow.vendorName) { (m: ModelRow) in Text(m.vendorName).foregroundStyle(.secondary) }
                    .width(min: 46, ideal: 62).customizationID("vendor")
                TableColumn("总 Token", value: \ModelRow.tokens) { (m: ModelRow) in Text(Fmt.tokens(m.tokens)).fontWeight(.semibold) }
                    .width(min: 60, ideal: 78).customizationID("tokens")
                TableColumn("输出", value: \ModelRow.output) { (m: ModelRow) in Text(Fmt.tokens(m.output)) }
                    .width(min: 46, ideal: 58).customizationID("output")
                TableColumn("命中率", value: \ModelRow.hitRate) { (m: ModelRow) in Text(Fmt.percent(m.hitRate)) }
                    .width(min: 46, ideal: 56).customizationID("hit")
                TableColumn("思考", value: \ModelRow.thinking) { (m: ModelRow) in
                    Text(m.thinking > 0 ? Fmt.tokens(m.thinking) : "—").foregroundStyle(m.thinking > 0 ? .primary : .tertiary)
                        .help(m.thinking > 0 ? "占输出 " + Fmt.percent(m.thinkingShare) : "记录中没有思考 token")
                }
                .width(min: 40, ideal: 54).customizationID("thinking")
                TableColumn("耗时", value: \ModelRow.latency) { (m: ModelRow) in
                    Text(m.latency > 0 ? String(format: "%.1fs", m.latency) : "—").foregroundStyle(.secondary)
                }
                .width(min: 38, ideal: 48).customizationID("latency")
                TableColumn("速度", value: \ModelRow.speed) { (m: ModelRow) in
                    Text(m.speed > 0 ? "\(Int(m.speed))/s" : "—").foregroundStyle(.secondary)
                }
                .width(min: 38, ideal: 50).customizationID("speed")
            }
            Group {
                TableColumn("平均上下文", value: \ModelRow.avgPrompt) { (m: ModelRow) in Text(Fmt.tokens(m.avgPrompt)) }
                    .width(min: 50, ideal: 66).customizationID("ctx")
                TableColumn("请求", value: \ModelRow.requests) { (m: ModelRow) in Text("\(m.requests)") }
                    .width(min: 36, ideal: 48).customizationID("req")
                TableColumn("每次", value: \ModelRow.perRequest) { (m: ModelRow) in Text(Fmt.unitCost(m.totals, per: m.requests, unit: "")) }
                    .width(min: 46, ideal: 56).customizationID("perReq")
                TableColumn("单价/M", value: \ModelRow.blended) { (m: ModelRow) in Text(Fmt.unitCost(m.totals, per: m.tokens, scale: 1_000_000, unit: "")) }
                    .width(min: 46, ideal: 58).customizationID("blended").defaultVisibility(.hidden)
                TableColumn("隐藏用量", value: \ModelRow.hidden) { (m: ModelRow) in
                    Text(m.hidden > 0 ? Fmt.tokens(m.hidden) : "—").foregroundStyle(.secondary)
                }
                .width(min: 46, ideal: 60).customizationID("hidden").defaultVisibility(.hidden)
                TableColumn("费用", value: \ModelRow.cost) { (m: ModelRow) in
                    Text(Fmt.coveredMoney(m.totals)).fontWeight(.semibold)
                }
                .width(min: 56, ideal: 76).customizationID("cost")
                TableColumn("计价说明") { (m: ModelRow) in
                    Text(m.priceNote ?? (m.totals.unpriced > 0 ? "查看价格设置" : "已计价")).foregroundStyle(.tertiary)
                }
                .width(min: 50, ideal: 96).customizationID("note").defaultVisibility(.hidden)
            }
        } rows: {
            ForEach(rows.sorted(using: sortOrder)) { TableRow($0) }
        }
        .font(.mono(11))
        .monospacedDigit()
        .scrollContentBackground(.hidden)
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .onChange(of: columns) { _, c in ColumnStore<ModelRow>(key: "models").save(c) }
    }
}

// MARK: - Projects

struct ProjectsPage: View {
    @Environment(UsageStore.self) private var store

    var body: some View {
        let s = store.snapshot
        let total = max(1, s.totals.total)
        let peak = Double(max(1, s.projects.first?.tokens ?? 1))
        ScrollView {
            VStack(spacing: 10) {
                SummaryStrip(items: summary(s)).reveal(0)

                GlassCard(spacing: 8) {
                    CardHeader(title: "项目排行", subtitle: "按工作目录汇总，前 12 个", symbol: "folder", tag: "projects")
                    if s.projects.isEmpty { EmptyHint() } else {
                        RankedBarList(rows: s.projects.prefix(12).map { p in
                            RankedRow(id: p.id, name: p.name,
                                      detail: "\(p.sessions) 个会话" + (p.branches.isEmpty ? "" : " · " + p.branches.prefix(3).joined(separator: ", ")),
                                      color: p.vendors.count == 1 ? p.vendors[0].color : Palette.accent,
                                      fraction: Double(p.tokens) / peak, value: Fmt.tokens(p.tokens),
                                      secondary: Fmt.coveredMoney(p.totals), share: Double(p.tokens) / Double(total))
                        }, nameWidth: 230)
                    }
                    Text("色块表示来源：单一来源用该来源的颜色，多个来源用蓝色。")
                        .font(.mono(9.5)).foregroundStyle(.tertiary)
                }
                .reveal(1)

                GlassCard(padding: 8) {
                    ProjectTable(rows: s.projects)
                        .frame(height: CGFloat(min(14, max(3, s.projects.count))) * 26 + 34)
                }
                .reveal(2)
            }
            .padding(14)
        }
    }

    private func summary(_ s: Snapshot) -> [SummaryStrip.Item] {
        let top = s.projects.first
        let loose = s.projects.first { $0.name == "无文件夹会话" }
        return [
            .init(label: "项目", value: "\(s.projects.count)"),
            .init(label: "会话", value: "\(s.sessionCount)"),
            .init(label: "用量最多", value: top?.name ?? "—", note: top.map { Fmt.tokens($0.tokens) }),
            .init(label: "无文件夹会话", value: loose.map { Fmt.percent(Double($0.tokens) / Double(max(1, s.totals.total)), digits: 0) } ?? "0%",
                  note: "占总量"),
        ]
    }
}

struct ProjectTable: View {
    let rows: [ProjectRow]
    @ViewState private var sortOrder = [KeyPathComparator(\ProjectRow.tokens, order: .reverse)]
    @ViewState private var columns = ColumnStore<ProjectRow>(key: "projects").load()

    var body: some View {
        Table(of: ProjectRow.self, sortOrder: $sortOrder, columnCustomization: $columns) {
            TableColumn("项目", value: \ProjectRow.name) { (p: ProjectRow) in
                Label(p.name, systemImage: p.name == "无文件夹会话" ? "tray" : "folder").fontWeight(.medium)
            }
            .width(min: 140, ideal: 220).customizationID("name")
            TableColumn("来源") { (p: ProjectRow) in
                HStack(spacing: 3) { ForEach(p.vendors) { Swatch(color: $0.color, size: 7).help($0.label) } }
            }
            .width(min: 36, ideal: 48).customizationID("vendor")
            TableColumn("分支", value: \ProjectRow.branchesText) { (p: ProjectRow) in
                Text(p.branchesText.isEmpty ? "—" : p.branchesText).foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 120).customizationID("branch")
            TableColumn("会话", value: \ProjectRow.sessions) { (p: ProjectRow) in Text("\(p.sessions)") }
                .width(min: 36, ideal: 50).customizationID("sessions")
            TableColumn("请求", value: \ProjectRow.requests) { (p: ProjectRow) in Text("\(p.requests)") }
                .width(min: 40, ideal: 56).customizationID("req")
            TableColumn("总 Token", value: \ProjectRow.tokens) { (p: ProjectRow) in Text(Fmt.tokens(p.tokens)).fontWeight(.semibold) }
                .width(min: 56, ideal: 80).customizationID("tokens")
            TableColumn("费用", value: \ProjectRow.cost) { (p: ProjectRow) in Text(Fmt.coveredMoney(p.totals)) }
                .width(min: 56, ideal: 84).customizationID("cost")
            TableColumn("最近活跃", value: \ProjectRow.lastActive) { (p: ProjectRow) in
                Text(Fmt.stamp(p.lastActive)).foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 100).customizationID("last")
        } rows: {
            ForEach(rows.sorted(using: sortOrder)) { TableRow($0) }
        }
        .font(.mono(11))
        .monospacedDigit()
        .scrollContentBackground(.hidden)
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .onChange(of: columns) { _, c in ColumnStore<ProjectRow>(key: "projects").save(c) }
    }
}
