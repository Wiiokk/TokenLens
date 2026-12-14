import SwiftUI
import Charts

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
    func value(_ c: DayCell) -> Double {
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

struct HeatDistribution {
    var hours = Array(repeating: 0.0, count: 24)
    var weekdays = Array(repeating: 0.0, count: 7)
    var peak: Double

    init(cells: [HeatCell], metric: HeatMetric) {
        peak = cells.isEmpty ? 1 : 0.0001
        for cell in cells {
            let value = metric.value(cell)
            peak = max(peak, value)
            if hours.indices.contains(cell.hour) { hours[cell.hour] += value }
            if weekdays.indices.contains(cell.weekday) { weekdays[cell.weekday] += value }
        }
    }
}

struct ActivityPage: View {
    @Environment(UsageStore.self) private var store
    @AppStorage("heatMetric") private var metric: HeatMetric = .tokens
    @ViewState private var hovered: HeatCell?
    @ViewState private var hoveredDay: DayCell?
    @ViewState private var replayDay: DayCell?
    @ViewState private var atlas = false
    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        let cells = store.snapshot.heat
        let distribution = HeatDistribution(cells: cells, metric: metric)
        ScrollView {
            VStack(spacing: 12) {
                GlassCard {
                    CardHeader(title: "活跃热力图", subtitle: "星期 × 半小时，颜色越深越多", symbol: "square.grid.3x3.fill") {
                        Picker("指标", selection: $metric) {
                            ForEach(HeatMetric.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                    }
                    Entrance(trigger: "\(store.appliedRevision)-\(metric.rawValue)") { elapsed in
                        HeatmapCanvas(cells: cells, metric: metric, peak: distribution.peak, hovered: $hovered, elapsed: elapsed)
                    }
                        .frame(height: 7 * HeatmapCanvas.cellH + 16)
                    HStack {
                        if let h = hovered {
                            let from = String(format: "%02d:%02d", h.hour, h.slot % 2 * 30)
                            let to = String(format: "%02d:%02d", (h.slot + 1) / 2, (h.slot + 1) % 2 * 30)
                            activityReadout("周\(weekdays[h.weekday]) \(from)–\(to)", tokens: h.tokens, requests: h.requests, amount: h.amount)
                                .font(.mono(11, weight: .medium).monospacedDigit())
                        } else {
                            Text("把指针放在格子上查看详情").font(.mono(11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        HeatLegend()
                    }
                }

                GlassCard {
                    let days = store.snapshot.calendar
                    let dayPeak = max(0.0001, days.map(metric.value).max() ?? 1)
                    CardHeader(title: "每日热力图", subtitle: "最近一年，每格一天", symbol: "calendar") {
                        Button { atlas = true } label: { Label("月度星图", systemImage: "sparkle.magnifyingglass") }
                            .controlSize(.small)
                        let active = days.filter { $0.requests > 0 }.count
                        RollingNumber("活跃 \(active) 天", value: Double(active)).font(.mono(11)).foregroundStyle(.secondary)
                        Button {
                            replayDay = days.last(where: { $0.requests > 0 }) ?? DayCell(date: .now)
                        } label: { Label("回放一天", systemImage: "play.rectangle") }
                            .controlSize(.small)
                    }
                    Entrance(trigger: "\(store.appliedRevision)-\(metric.rawValue)") { elapsed in
                        CalendarCanvas(days: days, metric: metric, peak: dayPeak, hovered: $hoveredDay, elapsed: elapsed) { replayDay = $0 }
                    }
                        .frame(height: 14 + 7 * CalendarCanvas.cell)
                    HStack {
                        if let d = hoveredDay {
                            activityReadout(d.date.formatted(.dateTime.year().month().day().weekday(.abbreviated)), tokens: d.tokens, requests: d.requests, amount: d.amount)
                                .font(.mono(11, weight: .medium).monospacedDigit())
                        } else {
                            Text("点击日期回放当天的项目与会话").font(.mono(11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        HeatLegend()
                    }
                }

                HStack(spacing: 12) {
                    DistributionCard(title: "按小时分布", symbol: "clock", labels: (0..<24).map { "\($0)" },
                                     values: distribution.hours,
                                     format: metric.format)
                    DistributionCard(title: "按星期分布", symbol: "calendar", labels: weekdays.map { "周" + $0 },
                                     values: distribution.weekdays,
                                     format: metric.format)
                        .frame(width: 320)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .sheet(item: $replayDay) { DayReplayView(day: $0.date) }
        .sheet(isPresented: $atlas) { ProjectAtlasView() }
    }
}

/// Shared heat colour: square-root scale so a few huge hours don't wash out the rest.
func heatColor(_ v: Double, peak: Double) -> Color {
    v == 0 ? Color.primary.opacity(0.06) : Palette.accent.opacity(0.18 + 0.82 * sqrt(v / peak))
}

private func activityReadout(_ time: String, tokens: Int, requests: Int, amount: PricedAmount) -> some View {
    HStack(spacing: 0) {
        Text(time + " · ")
        RollingNumber(Fmt.tokens(tokens), value: Double(tokens))
        Text(" · ")
        RollingNumber("\(requests) 次", value: Double(requests))
        Text(" · ")
        RollingNumber(Fmt.coveredMoney(amount), value: amount.entirelyUnpriced ? nil : amount.value)
    }.accessibilityElement(children: .combine)
}

struct HeatLegend: View {
    var body: some View {
        HStack(spacing: 3) {
            Text("少").font(.mono(10)).foregroundStyle(.secondary)
            ForEach([0.0, 0.06, 0.25, 0.56, 1.0], id: \.self) { v in
                RoundedRectangle(cornerRadius: 2).fill(heatColor(v, peak: 1)).frame(width: 10, height: 10)
            }
            Text("多").font(.mono(10)).foregroundStyle(.secondary)
        }
    }
}

/// 7 × 48 grid (half hours) in one Canvas with one hover handler, instead of 336 views each tracking the pointer.
struct HeatmapCanvas: View {
    let cells: [HeatCell]
    let metric: HeatMetric
    let peak: Double
    @Binding var hovered: HeatCell?
    var elapsed = Double.infinity
    static let cellH: CGFloat = 15
    private let labelWidth: CGFloat = 22
    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        Canvas { ctx, size in
            let cellW = (size.width - labelWidth) / 48
            let cellH = Self.cellH
            let gap: CGFloat = 2
            for d in 0..<7 {
                ctx.draw(Text(weekdays[d]).font(.mono(9.5)).foregroundStyle(.secondary),
                         at: CGPoint(x: 8, y: CGFloat(d) * cellH + cellH / 2), anchor: .center)
                for slot in 0..<48 {
                    let cell = cells.count == 7 * 48 ? cells[d * 48 + slot] : HeatCell(weekday: d, slot: slot)
                    let rect = CGRect(x: labelWidth + CGFloat(slot) * cellW, y: CGFloat(d) * cellH,
                                      width: cellW - gap, height: cellH - gap)
                    // Cells bloom in a diagonal wave from the top left.
                    let grow = Motion.spring(elapsed - 0.5 * (Double(slot) / 48 + Double(d) / 7) / 2)
                    let shown = rect.insetBy(dx: rect.width / 2 * (1 - grow), dy: rect.height / 2 * (1 - grow))
                    ctx.fill(Path(roundedRect: shown, cornerRadius: 2), with: .color(heatColor(metric.value(cell), peak: peak)))
                    if hovered?.id == cell.id {
                        ctx.stroke(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: 3),
                                   with: .color(.primary.opacity(0.7)), lineWidth: 1.2)
                    }
                }
            }
            for h in stride(from: 0, to: 24, by: 2) {
                ctx.draw(Text("\(h)").font(.mono(9)).foregroundStyle(.secondary),
                         at: CGPoint(x: labelWidth + CGFloat(h * 2) * cellW, y: 7 * cellH + 8), anchor: .leading)
            }
        }
        .overlay {
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    var hit: HeatCell?
                    if case .active(let p) = phase, cells.count == 7 * 48,
                       p.x >= labelWidth, p.x < geo.size.width, p.y >= 0, p.y < 7 * Self.cellH {
                        let cellW = (geo.size.width - labelWidth) / 48
                        let slot = min(47, Int((p.x - labelWidth) / cellW))
                        hit = cells[Int(p.y / Self.cellH) * 48 + slot]
                    }
                    if hovered?.id != hit?.id { hovered = hit }
                }
            }
        }
    }

}

/// GitHub-style grid: one column per week, Monday on top, small fixed-size squares.
struct CalendarCanvas: View {
    let days: [DayCell]
    let metric: HeatMetric
    let peak: Double
    @Binding var hovered: DayCell?
    var elapsed = Double.infinity
    var openDay: (DayCell) -> Void
    static let cell: CGFloat = 13
    private let labelWidth: CGFloat = 22
    private let top: CGFloat = 14

    var body: some View {
        Canvas { ctx, size in
            let c = Self.cell
            for (row, label) in [(0, "一"), (2, "三"), (4, "五"), (6, "日")] {
                ctx.draw(Text(label).font(.mono(9)).foregroundStyle(.secondary),
                         at: CGPoint(x: 8, y: top + CGFloat(row) * c + c / 2), anchor: .center)
            }
            let cal = Calendar.current
            var lastMonth = -1
            for (i, day) in days.enumerated() {
                let col = i / 7, row = i % 7
                let rect = CGRect(x: labelWidth + CGFloat(col) * c, y: top + CGFloat(row) * c, width: c - 2.5, height: c - 2.5)
                let grow = Motion.spring(elapsed - 0.55 * Double(i) / Double(max(1, days.count - 1)))
                let shown = rect.insetBy(dx: rect.width / 2 * (1 - grow), dy: rect.height / 2 * (1 - grow))
                ctx.fill(Path(roundedRect: shown, cornerRadius: 2), with: .color(heatColor(metric.value(day), peak: peak)))
                if hovered?.id == day.id {
                    ctx.stroke(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: 3),
                               with: .color(.primary.opacity(0.7)), lineWidth: 1.2)
                }
                let month = cal.component(.month, from: day.date)
                if row == 0, month != lastMonth {
                    ctx.draw(Text("\(month)月").font(.mono(9)).foregroundStyle(.secondary),
                             at: CGPoint(x: rect.minX, y: 5), anchor: .leading)
                    lastMonth = month
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { point in if let day = hit(point) { openDay(day) } }
        .onContinuousHover { phase in
            guard case .active(let point) = phase else { hovered = nil; return }
            let day = hit(point)
            if hovered?.id != day?.id { hovered = day }
        }
    }

    private func hit(_ p: CGPoint) -> DayCell? {
        guard p.x >= labelWidth, p.y >= top else { return nil }
        let col = Int((p.x - labelWidth) / Self.cell), row = Int((p.y - top) / Self.cell)
        let i = col * 7 + row
        guard row < 7, days.indices.contains(i) else { return nil }
        return days[i]
    }
}

struct DistributionCard: View {
    let title: String
    let symbol: String
    let labels: [String]
    let values: [Double]
    let format: (Double) -> String
    @ViewState private var selection: String?
    @Environment(UsageStore.self) private var store

    var body: some View {
        let peakIndex = values.indices.max { values[$0] < values[$1] }
        GlassCard {
            CardHeader(title: title, symbol: symbol) {
                if let sel = selection, let i = labels.firstIndex(of: sel) {
                    HStack(spacing: 0) {
                        Text(sel + " · ")
                        RollingNumber(format(values[i]), value: values[i])
                    }.font(.mono(11, weight: .medium).monospacedDigit()).accessibilityElement(children: .combine)
                } else if let p = peakIndex, values[p] > 0 {
                    Text("高峰 \(labels[p])").font(.mono(11)).foregroundStyle(.secondary)
                }
            }
            Entrance(trigger: store.appliedRevision) { elapsed in
                chart(elapsed: elapsed)
            }
            .frame(height: 170)
        }
    }

    private func chart(elapsed: Double) -> some View {
            Chart(labels.indices, id: \.self) { i in
                BarMark(x: .value("时段", labels[i]),
                        y: .value("值", values[i] * Motion.stagger(elapsed, index: i, count: labels.count)),
                        width: .ratio(0.6))
                    .foregroundStyle(Palette.accent.opacity(selection == nil || selection == labels[i] ? 1 : 0.4))
                    .cornerRadius(2.5)
            }
            .chartYScale(domain: 0...(max(values.max() ?? 0, 0.0001) * 1.06))
            .transaction { $0.animation = nil }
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
    }
}
