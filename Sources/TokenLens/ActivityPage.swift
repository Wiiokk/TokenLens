import SwiftUI
import Charts

// MARK: - Activity

enum HeatMetric: String, CaseIterable, Identifiable {
    case tokens, requests, cost
    var id: String { rawValue }
    var label: String {
        switch self {
        case .tokens: "Token"
        case .requests: tr("请求")
        case .cost: tr("费用")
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
        case .requests: tr("\(Int(v)) 次")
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

/// The weekly grid is row-major and the calendar is column-major. Stop at a row
/// boundary instead of unexpectedly jumping to the next week or day.
enum ActivityGrid {
    case hours, calendar

    func move(from index: Int, dx: Int, dy: Int, count: Int) -> Int {
        let row = self == .hours ? index / 48 : index % 7
        let column = self == .hours ? index % 48 : index / 7
        guard (0..<7).contains(row + dy), column + dx >= 0 else { return index }
        if self == .hours && column + dx >= 48 { return index }
        let next = index + (self == .hours ? dx + dy * 48 : dx * 7 + dy)
        return (0..<count).contains(next) ? next : index
    }
}

private struct ActivityNavigation: ViewModifier {
    let grid: ActivityGrid
    let count: Int
    let index: Int?
    let initial: Int
    let label: String
    let value: String
    let select: (Int?) -> Void
    var open: ((Int) -> Void)?
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable(count > 0)
            .focused($focused)
            .onChange(of: focused) { _, active in
                if active && index == nil && count > 0 { select(initial) }
                if !active { select(nil) }
            }
            .onKeyPress(.leftArrow) { move(-1, 0) }
            .onKeyPress(.rightArrow) { move(1, 0) }
            .onKeyPress(.upArrow) { move(0, -1) }
            .onKeyPress(.downArrow) { move(0, 1) }
            .onKeyPress(.return) {
                guard let open, let index, (0..<count).contains(index) else { return .ignored }
                open(index)
                return .handled
            }
            .onKeyPress(.escape) {
                select(nil)
                focused = false
                return .handled
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityAdjustableAction { direction in
                guard count > 0 else { return }
                switch direction {
                case .increment: select(min(count - 1, (index ?? initial) + 1))
                case .decrement: select(max(0, (index ?? initial) - 1))
                @unknown default: break
                }
            }
    }

    private func move(_ x: Int, _ y: Int) -> KeyPress.Result {
        guard count > 0 else { return .ignored }
        select(grid.move(from: index ?? initial, dx: x, dy: y, count: count))
        return .handled
    }
}

private extension HeatCell {
    var timeLabel: String {
        let day = [tr("一"), tr("二"), tr("三"), tr("四"), tr("五"), tr("六"), tr("日")][weekday]
        let from = String(format: "%02d:%02d", hour, slot % 2 * 30)
        let to = String(format: "%02d:%02d", (slot + 1) / 2, (slot + 1) % 2 * 30)
        return tr("周\(day) \(from)–\(to)")
    }
}

private func activityDescription(_ time: String, _ tokens: Int, _ requests: Int, _ amount: PricedAmount) -> String {
    tr("\(time)，\(Fmt.exact(tokens)) Token，\(requests) 次请求，\(Fmt.coveredMoney(amount))")
}

struct ActivityPage: View {
    var exploreProjects: () -> Void = {}
    @Environment(UsageStore.self) private var store
    @AppStorage("heatMetric") private var metric: HeatMetric = .tokens
    @ViewState private var hovered: HeatCell?
    @ViewState private var hoveredDay: DayCell?
    @ViewState private var replayDay: DayCell?
    @ViewState private var atlas = false
    private let weekdays = [tr("一"), tr("二"), tr("三"), tr("四"), tr("五"), tr("六"), tr("日")]

    var body: some View {
        let cells = store.snapshot.heat
        let distribution = HeatDistribution(cells: cells, metric: metric)
        let days = store.snapshot.calendar
        let period = Fmt.span(store.snapshot.interval)
        let dateRange = days.first.map { $0.date.formatted(.dateTime.year().month().day()) } ?? ""
        let calendarRange = days.last.map { tr("近 52 周 · ") + dateRange + tr(" 至 ") + $0.date.formatted(.dateTime.month().day()) } ?? tr("近 52 周")
        let lastActiveIndex = days.lastIndex { $0.requests > 0 } ?? max(0, days.count - 1)
        ScrollView {
            VStack(spacing: 12) {
                GlassCard {
                    CardHeader(title: tr("活跃热力图"), subtitle: period + tr(" · 每格半小时"), symbol: "square.grid.3x3.fill") {
                        GlassSegments(tr("指标"), selection: $metric, values: HeatMetric.allCases, label: \.label)
                            .frame(width: 180)
                        .interactionMotion(value: metric)
                    }
                    Entrance(trigger: "\(store.appliedRevision)-\(metric.rawValue)") { elapsed in
                        HeatmapCanvas(cells: cells, metric: metric, peak: distribution.peak, hovered: $hovered, elapsed: elapsed)
                    }
                        .frame(height: 7 * HeatmapCanvas.cellH + 16)
                        .modifier(ActivityNavigation(grid: .hours, count: cells.count, index: hovered?.id,
                            initial: 0, label: tr("活跃热力图，") + period,
                            value: (hovered ?? cells.first).map { activityDescription($0.timeLabel, $0.tokens, $0.requests, $0.amount) } ?? tr("暂无数据"),
                            select: { i in hovered = i.map { cells[$0] } }))
                        .help(tr("悬停或用方向键查看该时段用量"))
                    HStack {
                        if let h = hovered {
                            activityReadout(h.timeLabel, tokens: h.tokens, requests: h.requests, amount: h.amount)
                                .font(.mono(11, weight: .medium).monospacedDigit())
                        } else if !cells.contains(where: { $0.requests > 0 || $0.tokens > 0 }) {
                            Text(tr("所选时段没有活动记录")).font(.caption).foregroundStyle(.secondary)
                        } else if metric == .cost && cells.contains(where: { $0.amount.unpriced > 0 }) {
                            Text(tr("斜线表示仅包含已计费用")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        HeatLegend()
                    }
                }

                GlassCard {
                    let dayPeak = max(0.0001, days.map(metric.value).max() ?? 1)
                    CardHeader(title: tr("每日热力图"), subtitle: calendarRange, symbol: "calendar") {
                        Button(action: exploreProjects) { Label(tr("项目排行"), systemImage: "chart.bar.xaxis") }
                            .controlSize(.small)
                        Button { atlas = true } label: { Label(tr("月度星图"), systemImage: "sparkle.magnifyingglass") }
                            .controlSize(.small)
                        let active = days.filter { $0.requests > 0 }.count
                        RollingNumber(tr("活跃 \(active) 天"), value: Double(active)).font(.mono(11)).foregroundStyle(.secondary)
                        Button {
                            if !days.isEmpty { replayDay = hoveredDay ?? days[lastActiveIndex] }
                        } label: { Label(tr("回放一天"), systemImage: "play.rectangle") }
                            .controlSize(.small)
                            .disabled(days.isEmpty)
                    }
                    Entrance(trigger: "\(store.appliedRevision)-\(metric.rawValue)") { elapsed in
                        CalendarCanvas(days: days, metric: metric, peak: dayPeak, hovered: $hoveredDay, elapsed: elapsed) { replayDay = $0 }
                    }
                        .frame(height: 14 + 7 * CalendarCanvas.cell)
                        .modifier(ActivityNavigation(grid: .calendar, count: days.count,
                            index: days.firstIndex { $0.date == hoveredDay?.date }, initial: lastActiveIndex,
                            label: tr("每日热力图，") + calendarRange,
                            value: (hoveredDay ?? (days.isEmpty ? nil : days[lastActiveIndex])).map {
                                activityDescription($0.date.formatted(date: .abbreviated, time: .omitted), $0.tokens, $0.requests, $0.amount)
                            } ?? tr("暂无数据"),
                            select: { i in hoveredDay = i.map { days[$0] } }, open: { replayDay = days[$0] }))
                        .accessibilityAction {
                            if !days.isEmpty { replayDay = hoveredDay ?? days[lastActiveIndex] }
                        }
                        .help(tr("用方向键选择日期，按回车或点击回放当天"))
                    HStack {
                        if let d = hoveredDay {
                            activityReadout(d.date.formatted(.dateTime.year().month().day().weekday(.abbreviated)), tokens: d.tokens, requests: d.requests, amount: d.amount)
                                .font(.mono(11, weight: .medium).monospacedDigit())
                        } else if metric == .cost && days.contains(where: { $0.amount.unpriced > 0 }) {
                            Text(tr("斜线表示仅包含已计费用")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        HeatLegend()
                    }
                }

                HStack(spacing: 12) {
                    DistributionCard(title: tr("按小时分布"), symbol: "clock", labels: (0..<24).map { "\($0)" },
                                     values: distribution.hours,
                                     format: metric.format)
                    DistributionCard(title: tr("按星期分布"), symbol: "calendar", labels: weekdays.map { tr("周") + $0 },
                                     values: distribution.weekdays,
                                     format: metric.format)
                        .frame(width: 320)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .lensSheet(item: $replayDay) { DayReplayView(day: $0.date) }
        .lensSheet(isPresented: $atlas) { ProjectAtlasView() }
        .onChange(of: store.analysisGeneration) {
            if let id = hovered?.id { hovered = cells.first { $0.id == id } }
            if let date = hoveredDay?.date { hoveredDay = days.first { $0.date == date } }
        }
    }
}

/// Shared heat colour: square-root scale so a few huge hours don't wash out the rest.
func heatColor(_ v: Double, peak: Double) -> Color {
    v == 0 ? Color.primary.opacity(0.06) : Palette.accent.opacity(0.18 + 0.82 * sqrt(v / peak))
}

private func drawPending(_ rect: CGRect, in context: inout GraphicsContext) {
    guard rect.width > 3 && rect.height > 3 else { return }
    var slash = Path()
    slash.move(to: CGPoint(x: rect.minX + 1, y: rect.maxY - 1))
    slash.addLine(to: CGPoint(x: rect.maxX - 1, y: rect.minY + 1))
    context.stroke(slash, with: .color(.primary.opacity(0.68)), lineWidth: 1)
}

private func activityReadout(_ time: String, tokens: Int, requests: Int, amount: PricedAmount) -> some View {
    HStack(spacing: 0) {
        Text(time + " · ")
        RollingNumber(Fmt.tokens(tokens), value: Double(tokens))
        Text(" · ")
        RollingNumber(tr("\(requests) 次"), value: Double(requests))
        Text(" · ")
        RollingNumber(Fmt.coveredMoney(amount), value: amount.entirelyUnpriced ? nil : amount.value)
    }.accessibilityElement(children: .combine)
}

struct HeatLegend: View {
    var body: some View {
        HStack(spacing: 3) {
            Text(tr("少")).font(.mono(10)).foregroundStyle(.secondary)
            ForEach([0.0, 0.06, 0.25, 0.56, 1.0], id: \.self) { v in
                RoundedRectangle(cornerRadius: 2).fill(heatColor(v, peak: 1)).frame(width: 10, height: 10)
            }
            Text(tr("多")).font(.mono(10)).foregroundStyle(.secondary)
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
    private let weekdays = [tr("一"), tr("二"), tr("三"), tr("四"), tr("五"), tr("六"), tr("日")]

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
                    if metric == .cost, cell.amount.unpriced > 0 { drawPending(shown, in: &ctx) }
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

/// One column per week, Monday on top. Draw and hit-test at the same width, even
/// in narrow windows where a full year of square cells would clip the latest day.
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

    private func columnWidth(for width: CGFloat) -> CGFloat {
        let weeks = max(1, (days.count + 6) / 7)
        return min(Self.cell, max(1, (width - labelWidth) / CGFloat(weeks)))
    }

    var body: some View {
        Canvas { ctx, size in
            let c = Self.cell
            let w = columnWidth(for: size.width)
            for (row, label) in [(0, tr("一")), (2, tr("三")), (4, tr("五")), (6, tr("日"))] {
                ctx.draw(Text(label).font(.mono(9)).foregroundStyle(.secondary),
                         at: CGPoint(x: 8, y: top + CGFloat(row) * c + c / 2), anchor: .center)
            }
            let cal = Calendar.current
            var lastMonth = -1
            for (i, day) in days.enumerated() {
                let col = i / 7, row = i % 7
                let rect = CGRect(x: labelWidth + CGFloat(col) * w, y: top + CGFloat(row) * c,
                                  width: max(1, w - 2.5), height: c - 2.5)
                let grow = Motion.spring(elapsed - 0.55 * Double(i) / Double(max(1, days.count - 1)))
                let shown = rect.insetBy(dx: rect.width / 2 * (1 - grow), dy: rect.height / 2 * (1 - grow))
                ctx.fill(Path(roundedRect: shown, cornerRadius: 2), with: .color(heatColor(metric.value(day), peak: peak)))
                if metric == .cost, day.amount.unpriced > 0 { drawPending(shown, in: &ctx) }
                if hovered?.id == day.id {
                    ctx.stroke(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: 3),
                               with: .color(.primary.opacity(0.7)), lineWidth: 1.2)
                }
                let month = cal.component(.month, from: day.date)
                if row == 0, month != lastMonth, rect.minX + 20 < size.width {
                    ctx.draw(Text(tr("\(month)月")).font(.mono(9)).foregroundStyle(.secondary),
                             at: CGPoint(x: rect.minX, y: 5), anchor: .leading)
                    lastMonth = month
                }
            }
        }
        .overlay {
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { point in
                        if let day = hit(point, width: geo.size.width) { openDay(day) }
                    }
                    .onContinuousHover { phase in
                        guard case .active(let point) = phase else { hovered = nil; return }
                        let day = hit(point, width: geo.size.width)
                        if hovered?.id != day?.id { hovered = day }
                    }
            }
        }
    }

    private func hit(_ p: CGPoint, width: CGFloat) -> DayCell? {
        guard p.x >= labelWidth, p.y >= top else { return nil }
        let col = Int((p.x - labelWidth) / columnWidth(for: width)), row = Int((p.y - top) / Self.cell)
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
                    Text(tr("高峰 \(labels[p])")).font(.mono(11)).foregroundStyle(.secondary)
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
                BarMark(x: .value(tr("时段"), labels[i]),
                        y: .value(tr("值"), values[i] * Motion.stagger(elapsed, index: i, count: labels.count)),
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
