import SwiftUI
import Charts

// MARK: - Trends

struct TrendsPage: View {
    @Environment(UsageStore.self) private var store
    @AppStorage("trendMetric") private var metric: TrendMetric = .tokens
    @AppStorage("trendStack") private var stack: StackMode = .kind

    var body: some View {
        let s = store.snapshot
        ScrollView {
            VStack(spacing: 12) {
                GlassCard {
                    CardHeader(title: "用量趋势", subtitle: subtitle, symbol: "chart.bar.xaxis") {
                        HStack(spacing: 8) {
                            Picker("指标", selection: $metric) {
                                ForEach(TrendMetric.allCases) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                            Picker("堆叠", selection: $stack) {
                                ForEach(StackMode.allCases) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 190)
                        }
                    }
                    StackedTrendChart(snapshot: s, metric: metric, stack: stack, height: 280)
                }
                .reveal(0)

                HStack(spacing: 12) {
                    CumulativeCard(title: "累计 Token", symbol: "sum", snapshot: s, value: { Double($0.tokens) },
                                   format: Fmt.compact, color: Palette.accent)
                    CumulativeCard(title: "累计费用", symbol: "yensign.circle", snapshot: s, value: { $0.cost },
                                   format: { Fmt.money($0) }, color: Palette.accent)
                }
                .fixedSize(horizontal: false, vertical: true)
                .reveal(1)

                GlassCard {
                    CardHeader(title: snapshot(s).unit == .hour ? "每小时明细" : "每日明细",
                               subtitle: "只列出有用量的时段", symbol: "tablecells")
                    BucketTable(buckets: s.buckets.filter { $0.requests > 0 }.reversed(), unit: s.unit)
                        .frame(height: 300)
                }
                .reveal(2)
            }
            .padding(16)
        }
    }

    private func snapshot(_ s: Snapshot) -> Snapshot { s }

    private var subtitle: String {
        let span = store.snapshot.unit == .hour ? "按小时" : "按天"
        return "\(span) · \(metric.label) · \(stack.label)"
    }
}

struct CumulativeCard: View {
    let title: String
    let symbol: String
    let snapshot: Snapshot
    let value: (Bucket) -> Double
    let format: (Double) -> String
    let color: Color
    @ViewState private var selection: Date?

    var body: some View {
        let points = cumulative
        let last = points.last?.1 ?? 0
        let selected = selection.flatMap { sel in points.min { abs($0.0.timeIntervalSince(sel)) < abs($1.0.timeIntervalSince(sel)) } }
        GlassCard {
            CardHeader(title: title, subtitle: "区间内逐步累加", symbol: symbol) {
                Text(format(selected?.1 ?? last))
                    .font(.mono(15, weight: .semibold).monospacedDigit())
                    .contentTransition(.numericText())
            }
            Chart {
                ForEach(points, id: \.0) { p in
                    AreaMark(x: .value("时间", p.0), y: .value("累计", p.1))
                        .foregroundStyle(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("时间", p.0), y: .value("累计", p.1))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                        .interpolationMethod(.monotone)
                }
                if let selected {
                    RuleMark(x: .value("时间", selected.0)).foregroundStyle(Color.primary.opacity(0.12))
                    PointMark(x: .value("时间", selected.0), y: .value("累计", selected.1))
                        .foregroundStyle(color).symbolSize(60)
                }
            }
            .chartXSelection(value: $selection)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                    AxisValueLabel { if let d = v.as(Double.self) { Text(format(d)) } }
                }
            }
            .frame(height: 150)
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
            TableColumn(unit == .hour ? "时间" : "日期") { b in
                Text(b.date.formatted(unit == .hour ? .dateTime.month().day().hour() : .dateTime.year().month().day().weekday()))
            }
            .width(min: 120, ideal: 150)
            TableColumn("请求") { b in Text("\(b.requests)").monospacedDigit() }.width(60)
            TableColumn("新输入") { b in Text(Fmt.tokens(b.totals.input)).monospacedDigit() }.width(70)
            TableColumn("缓存写入") { b in Text(Fmt.tokens(b.totals.cacheWrite)).monospacedDigit() }.width(80)
            TableColumn("缓存读取") { b in Text(Fmt.tokens(b.totals.cacheRead)).monospacedDigit() }.width(80)
            TableColumn("输出") { b in Text(Fmt.tokens(b.totals.output)).monospacedDigit() }.width(70)
            TableColumn("总 Token") { b in Text(Fmt.tokens(b.tokens)).monospacedDigit().fontWeight(.semibold) }.width(80)
            TableColumn("费用") { b in Text(Fmt.money(b.cost)).monospacedDigit() }.width(80)
        }
        .scrollContentBackground(.hidden)
        .tableStyle(.inset(alternatesRowBackgrounds: false))
    }
}

// MARK: - Models

struct ModelsPage: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var sortOrder = [KeyPathComparator(\ModelRow.tokens, order: .reverse)]

    var body: some View {
        let s = store.snapshot
        let rows = s.models.sorted(using: sortOrder)
        VStack(spacing: 12) {
            GlassCard {
                CardHeader(title: "模型用量", subtitle: "Token 与费用占比（按 Token 排序，最多 10 个）", symbol: "cpu")
                if s.models.isEmpty {
                    EmptyHint()
                } else {
                    Chart(s.models.prefix(10)) { m in
                        BarMark(x: .value("Token", m.tokens), y: .value("模型", m.name), height: .fixed(14))
                            .foregroundStyle(m.color)
                            .cornerRadius(3)
                            .annotation(position: .trailing, spacing: 6) {
                                Text("\(Fmt.tokens(m.tokens)) · \(m.priced ? Fmt.money(m.cost) : "未定价")")
                                    .font(.mono(10.5).monospacedDigit()).foregroundStyle(.secondary)
                            }
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { v in
                            AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                            AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.compact(d)) } }
                        }
                    }
                    .frame(height: CGFloat(min(10, s.models.count)) * 26 + 24)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .reveal(0)

            GlassCard(padding: 10) {
                Table(rows, sortOrder: $sortOrder) {
                    TableColumn("模型", value: \.name) { m in
                        HStack(spacing: 6) {
                            Swatch(color: m.color)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(m.name).fontWeight(.medium)
                                Text(m.model).font(.mono(10).monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .width(min: 160, ideal: 200)
                    TableColumn("来源") { m in Text(m.vendor.label) }.width(70)
                    TableColumn("总 Token", value: \.tokens) { m in Text(Fmt.tokens(m.tokens)).monospacedDigit().fontWeight(.semibold) }.width(80)
                    TableColumn("输出", value: \.output) { m in Text(Fmt.tokens(m.output)).monospacedDigit() }.width(70)
                    TableColumn("缓存读取") { m in Text(Fmt.tokens(m.totals.cacheRead)).monospacedDigit() }.width(80)
                    TableColumn("命中率", value: \.hitRate) { m in Text(Fmt.percent(m.hitRate)).monospacedDigit() }.width(64)
                    TableColumn("请求", value: \.requests) { m in Text("\(m.requests)").monospacedDigit() }.width(56)
                    TableColumn("费用", value: \.cost) { m in
                        Text(m.priced ? Fmt.money(m.cost) : "未定价").monospacedDigit()
                            .foregroundStyle(m.priced ? .primary : .secondary)
                    }
                    .width(80)
                    TableColumn("计价") { m in
                        Text(m.priceNote ?? (m.priced ? "官方单价" : "在设置中添加价格"))
                            .font(.mono(11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .width(min: 100, ideal: 160)
                }
                .scrollContentBackground(.hidden)
                .tableStyle(.inset(alternatesRowBackgrounds: false))
            }
            .reveal(1)
        }
        .padding(16)
    }
}

// MARK: - Projects

struct ProjectsPage: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var sortOrder = [KeyPathComparator(\ProjectRow.tokens, order: .reverse)]

    var body: some View {
        let s = store.snapshot
        let rows = s.projects.sorted(using: sortOrder)
        VStack(spacing: 12) {
            GlassCard {
                CardHeader(title: "项目用量", subtitle: "按工作目录汇总（最多 10 个）", symbol: "folder")
                if s.projects.isEmpty {
                    EmptyHint()
                } else {
                    Chart(s.projects.prefix(10)) { p in
                        BarMark(x: .value("Token", p.tokens), y: .value("项目", p.name), height: .fixed(14))
                            .foregroundStyle(Palette.accent)
                            .cornerRadius(3)
                            .annotation(position: .trailing, spacing: 6) {
                                Text("\(Fmt.tokens(p.tokens)) · \(Fmt.money(p.cost))")
                                    .font(.mono(10.5).monospacedDigit()).foregroundStyle(.secondary)
                            }
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { v in
                            AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                            AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.compact(d)) } }
                        }
                    }
                    .frame(height: CGFloat(min(10, s.projects.count)) * 26 + 24)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .reveal(0)

            GlassCard(padding: 10) {
                Table(rows, sortOrder: $sortOrder) {
                    TableColumn("项目", value: \.name) { p in
                        Label(p.name, systemImage: p.name == "无文件夹会话" ? "tray" : "folder").fontWeight(.medium)
                    }
                    .width(min: 160, ideal: 220)
                    TableColumn("来源") { p in
                        HStack(spacing: 3) { ForEach(p.vendors) { Swatch(color: $0.color, size: 8).help($0.label) } }
                    }
                    .width(60)
                    TableColumn("会话", value: \.sessions) { p in Text("\(p.sessions)").monospacedDigit() }.width(50)
                    TableColumn("请求", value: \.requests) { p in Text("\(p.requests)").monospacedDigit() }.width(60)
                    TableColumn("总 Token", value: \.tokens) { p in Text(Fmt.tokens(p.tokens)).monospacedDigit().fontWeight(.semibold) }.width(90)
                    TableColumn("费用", value: \.cost) { p in Text(Fmt.money(p.cost)).monospacedDigit() }.width(90)
                    TableColumn("最近活跃", value: \.lastActive) { p in
                        Text(p.lastActive.formatted(.relative(presentation: .named))).foregroundStyle(.secondary)
                    }
                    .width(min: 80, ideal: 110)
                }
                .scrollContentBackground(.hidden)
                .tableStyle(.inset(alternatesRowBackgrounds: false))
            }
            .reveal(1)
        }
        .padding(16)
    }
}

// MARK: - Sessions

struct SessionsPage: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var sortOrder = [KeyPathComparator(\SessionRow.end, order: .reverse)]
    @ViewState private var selection: SessionRow.ID?
    @ViewState private var query = ""
    @ViewState private var client: Client?
    @ViewState private var showInspector = false

    var body: some View {
        let rows = filtered.sorted(using: sortOrder)
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Picker("工具", selection: $client) {
                    Text("全部工具").tag(Client?.none)
                    ForEach(Client.allCases, id: \.self) { Text($0.rawValue).tag(Client?.some($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)
                Spacer()
                Text("\(rows.count) 个会话 · \(Fmt.tokens(rows.reduce(0) { $0 + $1.tokens })) · \(Fmt.money(rows.reduce(0) { $0 + $1.cost }))")
                    .font(.mono(11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            GlassCard(padding: 10) {
                Table(rows, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn("会话", value: \.title) { s in
                        HStack(spacing: 7) {
                            Image(systemName: s.vendor.symbol)
                                .font(.mono(9, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(Circle().fill(s.vendor.color))
                            VStack(alignment: .leading, spacing: 0) {
                                Text(s.title).fontWeight(.medium).lineLimit(1)
                                Text(s.models.joined(separator: " · ")).font(.mono(10)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .width(min: 220, ideal: 300)
                    TableColumn("项目", value: \.project) { s in Text(s.project).lineLimit(1) }.width(min: 80, ideal: 120)
                    TableColumn("工具", value: \.clientName) { s in Text(s.client.rawValue).foregroundStyle(.secondary) }.width(80)
                    TableColumn("最近活跃", value: \.end) { s in
                        Text(s.end.formatted(.dateTime.month().day().hour().minute())).monospacedDigit()
                    }
                    .width(100)
                    TableColumn("时长", value: \.duration) { s in Text(Fmt.duration(s.duration)).foregroundStyle(.secondary) }.width(80)
                    TableColumn("请求", value: \.requests) { s in Text("\(s.requests)").monospacedDigit() }.width(50)
                    TableColumn("Token", value: \.tokens) { s in Text(Fmt.tokens(s.tokens)).monospacedDigit().fontWeight(.semibold) }.width(76)
                    TableColumn("费用", value: \.cost) { s in Text(Fmt.money(s.cost)).monospacedDigit() }.width(76)
                }
                .scrollContentBackground(.hidden)
                .tableStyle(.inset(alternatesRowBackgrounds: false))
                .contextMenu(forSelectionType: SessionRow.ID.self) { ids in
                    if let id = ids.first {
                        Button("查看详情") { selection = id; showInspector = true }
                        if let file = store.filePath(for: id) {
                            Button("在访达中显示记录文件") { NSWorkspace.shared.selectFile(file, inFileViewerRootedAtPath: "") }
                        }
                        Button("拷贝会话 ID") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(id, forType: .string)
                        }
                    }
                } primaryAction: { ids in
                    if let id = ids.first { selection = id; showInspector = true }
                }
            }
        }
        .padding(16)
        .searchable(text: $query, placement: .toolbar, prompt: "搜索会话、项目或模型")
        .onChange(of: selection) { _, new in if new != nil { showInspector = true } }
        .inspector(isPresented: $showInspector) {
            Group {
                if let id = selection, let row = store.snapshot.sessions.first(where: { $0.id == id }) {
                    SessionInspector(row: row)
                } else {
                    ContentUnavailableView("选择一个会话", systemImage: "sidebar.right", description: Text("在列表中选中会话即可查看请求明细。"))
                }
            }
            .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
        }
    }

    private var filtered: [SessionRow] {
        store.snapshot.sessions.filter { s in
            (client == nil || s.client == client)
                && (query.isEmpty || s.title.localizedCaseInsensitiveContains(query)
                    || s.project.localizedCaseInsensitiveContains(query)
                    || s.models.contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }
}

struct SessionInspector: View {
    let row: SessionRow
    @Environment(UsageStore.self) private var store
    @ViewState private var hovered: Date?

    var body: some View {
        let requests = store.requests(for: row.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(row.vendor.label + " · " + row.client.rawValue, systemImage: row.vendor.symbol)
                        .font(.mono(11, weight: .medium)).foregroundStyle(.secondary)
                    Text(row.title).font(.mono(15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text("\(row.project) · \(row.start.formatted(.dateTime.month().day().hour().minute())) 起 · \(Fmt.duration(row.duration))")
                        .font(.mono(11)).foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    inspectorStat("Token", Fmt.tokens(row.tokens))
                    inspectorStat("费用", Fmt.money(row.cost))
                    inspectorStat("请求", "\(row.requests)")
                    inspectorStat("命中率", Fmt.percent(row.totals.hitRate))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Token 构成").font(.mono(12, weight: .semibold))
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(TokenKind.allCases) { k in
                                let share = row.totals.share(k)
                                if share > 0 {
                                    RoundedRectangle(cornerRadius: 3).fill(k.color)
                                        .frame(width: max(3, (geo.size.width - 6) * share))
                                }
                            }
                        }
                    }
                    .frame(height: 10)
                    ForEach(TokenKind.allCases) { k in
                        HStack {
                            Swatch(color: k.color, size: 8)
                            Text(k.label).font(.mono(11))
                            Spacer()
                            Text(Fmt.tokens(row.totals.value(k))).font(.mono(11, weight: .medium).monospacedDigit())
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("每次请求的 Token").font(.mono(12, weight: .semibold))
                    Chart(requests.indices, id: \.self) { i in
                        let e = requests[i].event
                        BarMark(x: .value("时间", e.date), y: .value("Token", e.total), width: .fixed(3))
                            .foregroundStyle(e.vendor.color)
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                            AxisValueLabel(format: .dateTime.hour().minute())
                        }
                    }
                    .chartYAxis {
                        AxisMarks(values: .automatic(desiredCount: 3)) { v in
                            AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                            AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.compact(d)) } }
                        }
                    }
                    .frame(height: 120)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("模型").font(.mono(12, weight: .semibold))
                    ForEach(row.models, id: \.self) { m in
                        Text(m).font(.mono(11)).padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    if let file = row.file {
                        Button {
                            NSWorkspace.shared.selectFile(file, inFileViewerRootedAtPath: "")
                        } label: { Label("在访达中显示记录文件", systemImage: "folder") }
                    }
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(row.id, forType: .string)
                    } label: { Label("拷贝会话 ID", systemImage: "doc.on.doc") }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .padding(16)
        }
    }

    private func inspectorStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.mono(10)).foregroundStyle(.secondary)
            Text(value).font(.mono(13, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Activity

enum HeatMetric: String, CaseIterable, Identifiable {
    case tokens, requests, cost
    var id: String { rawValue }
    var label: String {
        switch self {
        case .tokens: "Token"
        case .requests: "请求"
        case .cost: "费用"
        }
    }
    func value(_ c: HeatCell) -> Double {
        switch self {
        case .tokens: Double(c.tokens)
        case .requests: Double(c.requests)
        case .cost: c.cost
        }
    }
    func format(_ v: Double) -> String {
        switch self {
        case .tokens: Fmt.compact(v)
        case .requests: "\(Int(v)) 次"
        case .cost: Fmt.money(v)
        }
    }
}

struct ActivityPage: View {
    @Environment(UsageStore.self) private var store
    @AppStorage("heatMetric") private var metric: HeatMetric = .tokens
    @ViewState private var hovered: HeatCell?
    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        let cells = store.snapshot.heat
        let peak = max(0.0001, cells.map(metric.value).max() ?? 1)
        ScrollView {
            VStack(spacing: 12) {
                GlassCard {
                    CardHeader(title: "活跃热力图", subtitle: "星期 × 小时，颜色越深越多", symbol: "square.grid.3x3.fill") {
                        Picker("指标", selection: $metric) {
                            ForEach(HeatMetric.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                    }
                    HeatmapCanvas(cells: cells, metric: metric, peak: peak, hovered: $hovered)
                        .frame(height: 7 * 26 + 16)
                    HStack {
                        if let h = hovered {
                            Text("周\(weekdays[h.weekday]) \(h.hour):00–\(h.hour + 1):00 · \(Fmt.tokens(h.tokens)) · \(h.requests) 次 · \(Fmt.money(h.cost))")
                                .font(.mono(11, weight: .medium).monospacedDigit())
                        } else {
                            Text("把指针放在格子上查看详情").font(.mono(11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("少").font(.mono(10)).foregroundStyle(.secondary)
                        ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { v in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(v == 0 ? Color.primary.opacity(0.06) : Palette.accent.opacity(0.18 + 0.82 * v))
                                .frame(width: 14, height: 9)
                        }
                        Text("多").font(.mono(10)).foregroundStyle(.secondary)
                    }
                }
                .reveal(0)

                HStack(spacing: 12) {
                    DistributionCard(title: "按小时分布", symbol: "clock", labels: (0..<24).map { "\($0)" },
                                     values: (0..<24).map { h in cells.filter { $0.hour == h }.map(metric.value).reduce(0, +) },
                                     format: metric.format)
                    DistributionCard(title: "按星期分布", symbol: "calendar", labels: weekdays.map { "周" + $0 },
                                     values: (0..<7).map { d in cells.filter { $0.weekday == d }.map(metric.value).reduce(0, +) },
                                     format: metric.format)
                        .frame(width: 320)
                }
                .fixedSize(horizontal: false, vertical: true)
                .reveal(1)
            }
            .padding(16)
        }
    }
}

/// 7 × 24 grid in one Canvas with one hover handler, instead of 168 views each tracking the pointer.
struct HeatmapCanvas: View {
    let cells: [HeatCell]
    let metric: HeatMetric
    let peak: Double
    @Binding var hovered: HeatCell?
    private let labelWidth: CGFloat = 22
    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        Canvas { ctx, size in
            let cellW = (size.width - labelWidth) / 24
            let cellH: CGFloat = 26
            let gap: CGFloat = 3
            for d in 0..<7 {
                ctx.draw(Text(weekdays[d]).font(.mono(10)).foregroundStyle(.secondary),
                         at: CGPoint(x: 8, y: CGFloat(d) * cellH + cellH / 2), anchor: .center)
                for h in 0..<24 {
                    let cell = cells.isEmpty ? HeatCell(weekday: d, hour: h) : cells[d * 24 + h]
                    let v = metric.value(cell)
                    let rect = CGRect(x: labelWidth + CGFloat(h) * cellW, y: CGFloat(d) * cellH,
                                      width: cellW - gap, height: cellH - gap)
                    let color = v == 0 ? Color.primary.opacity(0.06) : Palette.accent.opacity(0.18 + 0.82 * sqrt(v / peak))
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 3.5), with: .color(color))
                    if hovered?.id == cell.id {
                        ctx.stroke(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: 4.5),
                                   with: .color(.primary.opacity(0.7)), lineWidth: 1.5)
                    }
                }
            }
            for h in stride(from: 0, to: 24, by: 3) {
                ctx.draw(Text("\(h)").font(.mono(9)).foregroundStyle(.secondary),
                         at: CGPoint(x: labelWidth + CGFloat(h) * cellW, y: 7 * cellH + 8), anchor: .leading)
            }
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let p):
                guard !cells.isEmpty, p.x >= labelWidth else { hovered = nil; return }
                // Width isn't known here; the Canvas fills the view, so recompute from the geometry reader below.
                hoverPoint = p
            case .ended:
                hovered = nil
                hoverPoint = nil
            }
        }
        .background(GeometryReader { geo in
            Color.clear.onChange(of: hoverPoint) { _, p in
                guard let p else { return }
                let cellW = (geo.size.width - labelWidth) / 24
                let h = Int((p.x - labelWidth) / cellW), d = Int(p.y / 26)
                if (0..<24).contains(h), (0..<7).contains(d) {
                    let cell = cells[d * 24 + h]
                    if hovered?.id != cell.id { hovered = cell }
                } else {
                    hovered = nil
                }
            }
        })
    }

    @ViewState private var hoverPoint: CGPoint?
}

struct DistributionCard: View {
    let title: String
    let symbol: String
    let labels: [String]
    let values: [Double]
    let format: (Double) -> String
    @ViewState private var selection: String?

    var body: some View {
        let peakIndex = values.indices.max { values[$0] < values[$1] }
        GlassCard {
            CardHeader(title: title, symbol: symbol) {
                if let sel = selection, let i = labels.firstIndex(of: sel) {
                    Text("\(sel) · \(format(values[i]))").font(.mono(11, weight: .medium).monospacedDigit())
                } else if let p = peakIndex, values[p] > 0 {
                    Text("高峰 \(labels[p])").font(.mono(11)).foregroundStyle(.secondary)
                }
            }
            Chart(labels.indices, id: \.self) { i in
                BarMark(x: .value("时段", labels[i]), y: .value("值", values[i]), width: .ratio(0.6))
                    .foregroundStyle(Palette.accent.opacity(selection == nil || selection == labels[i] ? 1 : 0.4))
                    .cornerRadius(2.5)
            }
            .chartXSelection(value: $selection)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                    AxisValueLabel { if let d = v.as(Double.self) { Text(format(d)) } }
                }
            }
            .chartXAxis {
                AxisMarks { v in
                    if let s = v.as(String.self), labels.count <= 7 || (Int(s) ?? 1) % 3 == 0 { AxisValueLabel() }
                }
            }
            .frame(height: 170)
        }
    }
}
