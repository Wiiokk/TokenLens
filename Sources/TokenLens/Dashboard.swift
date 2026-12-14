import SwiftUI
import Charts

struct RootView: View {
    @AppStorage("tintOpacity") private var tint = 0.18
    @AppStorage("auroraOn") private var auroraOn = true

    var body: some View {
        DashboardView()
            .frame(minWidth: 1080, minHeight: 720)
            .background {
                ZStack {
                    VisualEffectBackground()
                    if auroraOn { AuroraBackground() }
                    Color(nsColor: .windowBackgroundColor).opacity(tint)
                }
                .ignoresSafeArea()
            }
            .background(WindowAccessor())
    }
}

struct DashboardView: View {
    @Environment(UsageStore.self) private var store

    var body: some View {
        let s = store.snapshot
        ScrollView {
            VStack(spacing: 18) {
                HeaderBar().reveal(0)

                if store.hasLoaded && store.eventCount == 0 {
                    EmptyStateCard().reveal(1)
                } else {
                    HeroCard(snapshot: s, revision: store.revision).reveal(1)
                    KPIGrid(snapshot: s).reveal(2)

                    HStack(alignment: .top, spacing: 18) {
                        TrendCard(snapshot: s, revision: store.revision)
                        CompositionCard(totals: s.totals).frame(width: 360)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .reveal(3)

                    HStack(alignment: .top, spacing: 18) {
                        HeatmapCard(cells: s.heat)
                        ModelsCard(models: s.models, total: s.totals)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .reveal(4)

                    HStack(alignment: .top, spacing: 18) {
                        ProjectsCard(projects: s.projects)
                            .frame(width: 400)
                        SessionsCard(sessions: s.sessions)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .reveal(5)

                    FooterNote().reveal(6)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 38)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.automatic)
    }
}

// MARK: - Header

struct HeaderBar: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var showAppearance = false

    var body: some View {
        HStack(spacing: 14) {
            AppIconView().frame(width: 40, height: 40)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text("Token Lens").font(.system(size: 22, weight: .bold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
            Spacer()

            PillPicker(options: TimeRange.allCases, selection: store.range, label: \.label) { store.select($0) }

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        Task { await store.reload() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .symbolEffect(.rotate, options: .repeat(.continuous), isActive: store.isLoading)
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .help("刷新（⌘R）")

                    Button {
                        showAppearance.toggle()
                    } label: {
                        Image(systemName: "circle.lefthalf.filled")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .help("外观")
                    .popover(isPresented: $showAppearance, arrowEdge: .bottom) { AppearancePanel() }
                }
            }
        }
    }

    private var subtitle: String {
        guard let t = store.lastUpdated else { return "正在读取 Claude Code 会话记录…" }
        return "Claude Code 用量 · 更新于 " + t.formatted(date: .omitted, time: .shortened)
    }
}

struct AppearancePanel: View {
    @AppStorage("tintOpacity") private var tint = 0.18
    @AppStorage("auroraOn") private var auroraOn = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("外观").font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("窗口通透度")
                    Spacer()
                    Text(Fmt.percent(1 - tint / 0.7, digits: 0)).foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.system(size: 12))
                Slider(value: Binding(get: { 0.7 - tint }, set: { tint = 0.7 - $0 }), in: 0...0.7)
            }
            Toggle("流动背景光", isOn: $auroraOn).font(.system(size: 12))
        }
        .padding(16)
        .frame(width: 240)
    }
}

// MARK: - Hero

struct HeroCard: View {
    let snapshot: Snapshot
    let revision: Int

    var body: some View {
        let t = snapshot.totals
        let (number, unit) = Fmt.compactParts(Double(t.total))
        GlassCard(padding: 26) {
            HStack(alignment: .center, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    Label(snapshot.range.heroLabel, systemImage: "sparkles")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(number)
                            .font(.system(size: 72, weight: .semibold))
                            .contentTransition(.numericText(value: Double(t.total)))
                        Text(unit.isEmpty ? "tokens" : unit)
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Text(Fmt.exact(t.total) + " tokens · " + Fmt.exact(t.requests) + " 次请求")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText(value: Double(t.total)))
                    HStack(spacing: 10) {
                        DeltaChip(current: Double(t.total), previous: snapshot.previous.map { Double($0.total) })
                        HStack(spacing: 4) {
                            Image(systemName: "dollarsign.circle").font(.system(size: 11, weight: .semibold))
                            Text("≈ " + Fmt.usd(t.cost))
                                .contentTransition(.numericText(value: t.cost))
                            Text("API 等价费用").foregroundStyle(.secondary)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .glassEffect(.regular, in: Capsule())
                    }
                    .padding(.top, 2)
                }
                .fixedSize()

                Spacer(minLength: 0)

                HeroSparkline(buckets: snapshot.buckets, unit: snapshot.unit, revision: revision)
                    .frame(maxWidth: 560)
                    .frame(height: 150)
            }
        }
    }
}

struct HeroSparkline: View {
    let buckets: [Bucket]
    let unit: Calendar.Component
    let revision: Int
    @ViewState private var grow: Double = 0

    var body: some View {
        let peak = buckets.max { $0.totals.total < $1.totals.total }
        let active = buckets.filter { $0.totals.total > 0 }
        let avg = active.isEmpty ? 0 : active.reduce(0) { $0 + $1.totals.total } / active.count
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 14) {
                stat("峰值", peak.map { Fmt.tokens($0.totals.total) } ?? "—")
                stat(unit == .hour ? "活跃小时均值" : "活跃日均值", Fmt.tokens(avg))
            }
            Chart(buckets) { b in
                AreaMark(x: .value("时间", b.date, unit: unit), y: .value("Token", Double(b.totals.total) * grow))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [Palette.accent.opacity(0.28), Palette.accent.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("时间", b.date, unit: unit), y: .value("Token", Double(b.totals.total) * grow))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(Palette.accent)
                if let peak, b.id == peak.id, peak.totals.total > 0 {
                    PointMark(x: .value("时间", b.date, unit: unit), y: .value("Token", Double(b.totals.total) * grow))
                        .symbolSize(70)
                        .foregroundStyle(Palette.accent)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: 0...max(1, Double(peak?.totals.total ?? 1)) * 1.08)
        }
        .task(id: revision) {
            grow = 0
            withAnimation(.spring(response: 1.1, dampingFraction: 0.85).delay(0.15)) { grow = 1 }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 15, weight: .semibold)).contentTransition(.numericText())
        }
    }
}

// MARK: - KPI tiles

struct KPIGrid: View {
    let snapshot: Snapshot

    var body: some View {
        let t = snapshot.totals
        let perRequest = t.requests > 0 ? t.total / t.requests : 0
        let perDay = snapshot.activeDays > 0 ? t.total / snapshot.activeDays : 0
        let projects = Set(snapshot.sessions.map(\.project)).count
        Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            GridRow {
                ForEach(TokenKind.allCases) { kind in
                    KPITile(label: kind.label, value: t.value(kind), display: Fmt.tokens(t.value(kind)),
                            caption: "占 " + Fmt.percent(t.share(kind), digits: t.share(kind) < 0.001 ? 2 : 1) + " · " + kind.note,
                            mark: .swatch(kind.color))
                }
            }
            GridRow {
                KPITile(label: "缓存命中率", value: Int(t.hitRate * 10000), display: Fmt.percent(t.hitRate),
                        caption: "缓存读取 ÷ 全部输入侧 Token", mark: .symbol("bolt.fill"))
                KPITile(label: "请求次数", value: t.requests, display: Fmt.exact(t.requests),
                        caption: "平均每次 " + Fmt.tokens(perRequest), mark: .symbol("arrow.left.arrow.right"))
                KPITile(label: "会话", value: snapshot.sessionCount, display: Fmt.exact(snapshot.sessionCount),
                        caption: "\(projects) 个项目 · \(snapshot.activeDays) 个活跃日", mark: .symbol("bubble.left.and.text.bubble.right"))
                KPITile(label: "活跃日均", value: perDay, display: Fmt.tokens(perDay),
                        caption: "按有用量的日子平均", mark: .symbol("calendar"))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

enum TileMark {
    case swatch(Color)
    case symbol(String)
}

struct KPITile: View {
    let label: String
    let value: Int
    let display: String
    let caption: String
    let mark: TileMark

    var body: some View {
        GlassCard(padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    switch mark {
                    case .swatch(let c): Swatch(color: c, size: 10)
                    case .symbol(let name):
                        Image(systemName: name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    Text(label).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
                }
                Text(display)
                    .font(.system(size: 26, weight: .semibold))
                    .contentTransition(.numericText(value: Double(value)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(caption)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Trend

enum TrendMetric: String, CaseIterable, Identifiable {
    case tokens, output, cost
    var id: String { rawValue }
    var label: String {
        switch self {
        case .tokens: "Token 构成"
        case .output: "输出"
        case .cost: "API 费用"
        }
    }
}

struct TrendPoint: Identifiable {
    let id: String
    let date: Date
    let series: String
    let value: Double
}

struct TrendCard: View {
    let snapshot: Snapshot
    let revision: Int
    @ViewState private var metric: TrendMetric = .tokens
    @ViewState private var rawSelection: Date?
    @ViewState private var grow: Double = 0

    private var unit: Calendar.Component { snapshot.unit }

    var body: some View {
        GlassCard {
            CardHeader(title: "用量趋势", subtitle: subtitle) {
                PillPicker(options: TrendMetric.allCases, selection: metric, label: \.label, onSelect: { metric = $0 }, size: 12)
            }
            legend
            chart.frame(height: 270)
        }
        .task(id: "\(revision)-\(metric.rawValue)") {
            grow = 0
            withAnimation(.spring(response: 0.9, dampingFraction: 0.82).delay(0.1)) { grow = 1 }
        }
    }

    private var subtitle: String {
        let span = unit == .hour ? "按小时" : "按天"
        switch metric {
        case .tokens: return span + " · 四类 Token 堆叠"
        case .output: return span + " · 模型生成的 Token"
        case .cost: return span + " · 按模型堆叠，API 单价估算"
        }
    }

    private var series: [(name: String, color: Color)] {
        switch metric {
        case .tokens: TokenKind.allCases.map { ($0.label, $0.color) }
        case .output: [("输出", TokenKind.output.color)]
        case .cost: snapshot.models.map { ($0.name, $0.color) }
        }
    }

    private var points: [TrendPoint] {
        switch metric {
        case .tokens:
            snapshot.buckets.flatMap { b in
                TokenKind.allCases.map { k in
                    TrendPoint(id: "\(b.date.timeIntervalSince1970)-\(k.rawValue)", date: b.date, series: k.label,
                               value: Double(b.totals.value(k)))
                }
            }
        case .output:
            snapshot.buckets.map {
                TrendPoint(id: "\($0.date.timeIntervalSince1970)", date: $0.date, series: "输出", value: Double($0.totals.output))
            }
        case .cost:
            snapshot.buckets.flatMap { b in
                snapshot.models.map { m in
                    TrendPoint(id: "\(b.date.timeIntervalSince1970)-\(m.model)", date: b.date, series: m.name,
                               value: b.costByModel[m.model] ?? 0)
                }
            }
        }
    }

    private var selectedBucket: Bucket? {
        guard let rawSelection else { return nil }
        let cal = Calendar.current
        return snapshot.buckets.first { cal.isDate($0.date, equalTo: rawSelection, toGranularity: unit) }
    }

    @ViewBuilder private var legend: some View {
        if series.count > 1 {
            HStack(spacing: 14) {
                ForEach(series, id: \.name) { s in
                    HStack(spacing: 6) {
                        Swatch(color: s.color)
                        Text(s.name).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                }
            }
            .transition(.opacity)
        }
    }

    private var chart: some View {
        let selected = selectedBucket
        let count = max(1, snapshot.buckets.count)
        let stride = unit == .hour ? max(1, count / 8) : max(1, Int((Double(count) / 9).rounded(.up)))
        return Chart {
            ForEach(points) { p in
                BarMark(x: .value("时间", p.date, unit: unit), y: .value("值", p.value * grow), width: .ratio(0.62))
                    .foregroundStyle(by: .value("系列", p.series))
                    .cornerRadius(3)
                    .opacity(selected == nil || selected?.date == p.date ? 1 : 0.4)
            }
            if let selected {
                RuleMark(x: .value("时间", selected.date, unit: unit))
                    .foregroundStyle(Color.primary.opacity(0.12))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        TrendTooltip(bucket: selected, unit: unit, metric: metric, models: snapshot.models)
                    }
            }
        }
        .chartForegroundStyleScale(domain: series.map(\.name), range: series.map(\.color))
        .chartLegend(.hidden)
        .chartXSelection(value: $rawSelection)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.primary.opacity(0.08))
                AxisValueLabel {
                    if let d = v.as(Double.self) {
                        Text(metric == .cost ? Fmt.usd(d) : Fmt.compact(d)).monospacedDigit()
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: unit, count: stride)) { _ in
                AxisValueLabel(format: unit == .hour ? .dateTime.hour() : .dateTime.month(.defaultDigits).day(),
                               centered: true)
            }
        }
        .animation(.smooth(duration: 0.45), value: metric)
    }
}

struct TrendTooltip: View {
    let bucket: Bucket
    let unit: Calendar.Component
    let metric: TrendMetric
    let models: [ModelRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(bucket.date.formatted(unit == .hour
                                       ? .dateTime.month().day().hour()
                                       : .dateTime.month().day().weekday(.abbreviated)))
                .font(.system(size: 11.5, weight: .semibold))
            switch metric {
            case .tokens:
                ForEach(TokenKind.allCases) { k in
                    row(k.color, k.label, Fmt.tokens(bucket.totals.value(k)))
                }
                Divider()
                row(nil, "合计", Fmt.tokens(bucket.totals.total))
            case .output:
                row(TokenKind.output.color, "输出", Fmt.tokens(bucket.totals.output))
                row(nil, "请求", Fmt.exact(bucket.totals.requests))
            case .cost:
                ForEach(models.filter { (bucket.costByModel[$0.model] ?? 0) > 0 }) { m in
                    row(m.color, m.name, Fmt.usd(bucket.costByModel[m.model] ?? 0))
                }
                Divider()
                row(nil, "合计", Fmt.usd(bucket.totals.cost))
            }
        }
        .padding(10)
        .frame(minWidth: 160)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func row(_ color: Color?, _ label: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            if let color { Swatch(color: color, size: 8) } else { Color.clear.frame(width: 8, height: 8) }
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).monospacedDigit().fontWeight(.medium)
        }
        .font(.system(size: 11.5))
    }
}

// MARK: - Composition donut

struct CompositionCard: View {
    let totals: Totals
    @ViewState private var angleSelection: Double?
    @ViewState private var hovered: TokenKind?

    private var selectedKind: TokenKind? {
        if let hovered { return hovered }
        guard let angleSelection else { return nil }
        var running = 0.0
        for k in TokenKind.allCases {
            running += Double(totals.value(k))
            if angleSelection <= running { return k }
        }
        return nil
    }

    var body: some View {
        let focus = selectedKind
        GlassCard {
            CardHeader(title: "Token 构成", subtitle: "四类 Token 的占比")
            ZStack {
                Chart(TokenKind.allCases) { k in
                    SectorMark(angle: .value("Token", Double(totals.value(k))),
                               innerRadius: .ratio(focus == k ? 0.6 : 0.66),
                               outerRadius: .ratio(focus == k ? 1 : 0.95),
                               angularInset: 1.5)
                        .cornerRadius(5)
                        .foregroundStyle(k.color)
                        .opacity(focus == nil || focus == k ? 1 : 0.35)
                }
                .chartAngleSelection(value: $angleSelection)
                .animation(.spring(response: 0.35, dampingFraction: 0.75), value: focus)

                VStack(spacing: 2) {
                    Text(focus?.label ?? "缓存命中率")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Text(focus.map { Fmt.percent(totals.share($0)) } ?? Fmt.percent(totals.hitRate))
                        .font(.system(size: 26, weight: .semibold))
                        .contentTransition(.numericText())
                    if let focus {
                        Text(Fmt.tokens(totals.value(focus)))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .animation(.smooth(duration: 0.25), value: focus)
                .allowsHitTesting(false)
            }
            .frame(height: 190)

            VStack(spacing: 4) {
                ForEach(TokenKind.allCases) { k in
                    HStack(spacing: 8) {
                        Swatch(color: k.color)
                        Text(k.label).font(.system(size: 12))
                        Spacer()
                        Text(Fmt.tokens(totals.value(k)))
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                        Text(Fmt.percent(totals.share(k), digits: totals.share(k) < 0.001 ? 2 : 1))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .trailing)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hovered == k ? 0.07 : 0)))
                    .onHover { hovered = $0 ? k : (hovered == k ? nil : hovered) }
                }
            }
        }
    }
}

// MARK: - Heatmap

struct HeatmapCard: View {
    let cells: [HeatCell]
    @ViewState private var hovered: HeatCell?
    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        let peak = max(1, cells.map(\.tokens).max() ?? 1)
        GlassCard {
            CardHeader(title: "活跃时段", subtitle: "星期 × 小时，颜色越深 Token 越多") {
                if let h = hovered {
                    Text("周\(weekdays[h.weekday]) \(h.hour):00 · \(Fmt.tokens(h.tokens)) · \(h.requests) 次")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .glassEffect(.regular, in: Capsule())
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<7, id: \.self) { d in
                    HStack(spacing: 3) {
                        Text(weekdays[d]).font(.system(size: 10.5)).foregroundStyle(.secondary).frame(width: 18)
                        ForEach(0..<24, id: \.self) { h in
                            let cell = cells.isEmpty ? HeatCell(weekday: d, hour: h) : cells[d * 24 + h]
                            let level = cell.tokens == 0 ? 0 : 0.18 + 0.82 * sqrt(Double(cell.tokens) / Double(peak))
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(cell.tokens == 0 ? Color.primary.opacity(0.06) : Palette.accent.opacity(level))
                                .frame(maxWidth: .infinity)
                                .frame(height: 20)
                                .scaleEffect(hovered?.id == cell.id ? 1.25 : 1)
                                .zIndex(hovered?.id == cell.id ? 1 : 0)
                                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovered?.id)
                                .onHover { inside in
                                    withAnimation(.smooth(duration: 0.15)) {
                                        if inside { hovered = cell } else if hovered?.id == cell.id { hovered = nil }
                                    }
                                }
                        }
                    }
                }
                HStack(spacing: 3) {
                    Color.clear.frame(width: 18, height: 1)
                    ForEach(0..<24, id: \.self) { h in
                        Text(h % 6 == 0 ? "\(h)" : "")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            HStack(spacing: 6) {
                Spacer()
                Text("少").font(.system(size: 10.5)).foregroundStyle(.secondary)
                ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { v in
                    RoundedRectangle(cornerRadius: 3).fill(v == 0 ? Color.primary.opacity(0.06) : Palette.accent.opacity(0.18 + 0.82 * v))
                        .frame(width: 14, height: 10)
                }
                Text("多").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Models

struct ModelsCard: View {
    let models: [ModelRow]
    let total: Totals

    var body: some View {
        GlassCard {
            CardHeader(title: "模型", subtitle: "按 Token 用量排序")
            if models.isEmpty {
                EmptyRow()
            } else {
                VStack(spacing: 14) {
                    ForEach(models.prefix(6)) { m in
                        let share = total.total > 0 ? Double(m.totals.total) / Double(total.total) : 0
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 8) {
                                Swatch(color: m.color, size: 10)
                                Text(m.name).font(.system(size: 13, weight: .semibold))
                                Text(m.model).font(.system(size: 11).monospaced()).foregroundStyle(.tertiary)
                                Spacer()
                                Text(Fmt.tokens(m.totals.total)).font(.system(size: 13, weight: .semibold).monospacedDigit())
                                Text(Fmt.percent(share)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                                    .frame(width: 48, alignment: .trailing)
                            }
                            MeterBar(fraction: share, color: m.color)
                            HStack(spacing: 14) {
                                miniStat("输出", Fmt.tokens(m.totals.output))
                                miniStat("请求", Fmt.exact(m.totals.requests))
                                miniStat("命中率", Fmt.percent(m.totals.hitRate))
                                Spacer()
                                Text("≈ " + Fmt.usd(m.totals.cost)).font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func miniStat(_ label: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
        .font(.system(size: 11.5))
    }
}

struct MeterBar: View {
    let fraction: Double
    let color: Color
    @ViewState private var shown = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.14))
                Capsule().fill(color)
                    .frame(width: max(4, geo.size.width * (shown ? fraction : 0)))
            }
        }
        .frame(height: 6)
        .onAppear { withAnimation(.spring(response: 0.9, dampingFraction: 0.85).delay(0.3)) { shown = true } }
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: fraction)
    }
}

// MARK: - Projects

struct ProjectsCard: View {
    let projects: [ProjectRow]

    var body: some View {
        let peak = max(1, projects.first?.totals.total ?? 1)
        GlassCard {
            CardHeader(title: "项目", subtitle: "按工作目录汇总")
            if projects.isEmpty {
                EmptyRow()
            } else {
                VStack(spacing: 12) {
                    ForEach(projects.prefix(7)) { p in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: p.name == "无文件夹会话" ? "tray" : "folder")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                                Text(p.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                Spacer()
                                Text(Fmt.tokens(p.totals.total)).font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            }
                            MeterBar(fraction: Double(p.totals.total) / Double(peak), color: Palette.accent)
                            Text("\(p.sessions) 个会话 · ≈ \(Fmt.usd(p.totals.cost)) · 最近 \(p.lastActive.formatted(.relative(presentation: .named)))")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Sessions

struct SessionsCard: View {
    let sessions: [SessionRow]
    @ViewState private var showAll = false
    @ViewState private var hovered: String?

    var body: some View {
        GlassCard {
            CardHeader(title: "会话", subtitle: "最近活跃在前 · 共 \(sessions.count) 个") {
                if sessions.count > 8 {
                    Button(showAll ? "收起" : "显示全部") {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { showAll.toggle() }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
            if sessions.isEmpty {
                EmptyRow()
            } else {
                VStack(spacing: 2) {
                    HStack {
                        Text("会话").frame(maxWidth: .infinity, alignment: .leading)
                        Text("时间").frame(width: 120, alignment: .leading)
                        Text("Token").frame(width: 80, alignment: .trailing)
                        Text("费用").frame(width: 70, alignment: .trailing)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)

                    ForEach(showAll ? sessions : Array(sessions.prefix(8))) { s in
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                HStack(spacing: 5) {
                                    Text(s.project)
                                    ForEach(s.models, id: \.self) { m in
                                        Text(m)
                                            .padding(.horizontal, 6).padding(.vertical, 1)
                                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                                    }
                                }
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.end.formatted(.dateTime.month().day().hour().minute()))
                                Text(Fmt.duration(s.end.timeIntervalSince(s.start))).foregroundStyle(.secondary)
                            }
                            .font(.system(size: 11.5).monospacedDigit())
                            .frame(width: 120, alignment: .leading)
                            Text(Fmt.tokens(s.totals.total))
                                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                                .frame(width: 80, alignment: .trailing)
                            Text(Fmt.usd(s.totals.cost))
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 70, alignment: .trailing)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(hovered == s.id ? 0.07 : 0)))
                        .onHover { inside in
                            withAnimation(.smooth(duration: 0.15)) { hovered = inside ? s.id : (hovered == s.id ? nil : hovered) }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
    }
}

// MARK: - Misc

struct EmptyRow: View {
    var body: some View {
        Text("这个时间段没有用量")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 80)
    }
}

struct EmptyStateCard: View {
    var body: some View {
        GlassCard(padding: 40) {
            VStack(spacing: 12) {
                Image(systemName: "tray").font(.system(size: 36)).foregroundStyle(.secondary)
                Text("没有找到 Claude Code 会话记录").font(.title3.weight(.semibold))
                Text("Token Lens 会读取 ~/.claude/projects 下的 .jsonl 记录。用 Claude Code 跑一次会话后再刷新。")
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

struct FooterNote: View {
    @Environment(UsageStore.self) private var store

    var body: some View {
        Text("数据来源 ~/.claude/projects · \(store.fileCount) 个记录文件 · \(Fmt.exact(store.eventCount)) 次 API 响应 · 每分钟自动刷新\n费用按 Anthropic API 官方单价估算（缓存写入 5 分钟 1.25×、1 小时 2×）；订阅用户不按此计费。仅统计本机 Claude Code，不含网页版和其他设备。")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
    }
}
