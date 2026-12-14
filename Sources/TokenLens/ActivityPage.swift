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
