import SwiftUI
import Charts

enum UsageChartMode {
    case cumulative, interval
}

struct CumulativeSeries {
    struct Point: Identifiable {
        let x: Double
        let barHalfWidth: Double
        let date: Date
        let total: Int
        let added: Int
        let requests: Int
        let totalRequests: Int
        let amount: PricedAmount
        let accumulated: PricedAmount
        var id: Date { date }
        var barStart: Double { x - barHalfWidth }
        var barEnd: Double { x + barHalfWidth }
        var baseline: Int { 0 }

        func tokens(for mode: UsageChartMode) -> Int {
            mode == .cumulative ? total : added
        }
    }

    let points: [Point]
    let peak: Int

    init(_ buckets: [Bucket]) {
        var tokens = 0, requests = 0, amount = PricedAmount()
        let halfWidth = min(0.34, 0.04 * Double(buckets.count))
        points = buckets.enumerated().map { index, bucket in
            tokens += bucket.tokens
            requests += bucket.requests
            amount.merge(bucket.totals.amount)
            return Point(x: Double(index) + 0.5, barHalfWidth: halfWidth, date: bucket.date,
                         total: tokens, added: bucket.tokens,
                         requests: bucket.requests, totalRequests: requests, amount: bucket.totals.amount, accumulated: amount)
        }
        peak = buckets.map(\.tokens).max() ?? 0
    }

    func index(at x: CGFloat, width: CGFloat) -> Int? {
        guard width > 0, x >= 0, x <= width, !points.isEmpty else { return nil }
        return min(points.count - 1, Int(x / width * CGFloat(points.count)))
    }

    func maximum(for mode: UsageChartMode) -> Int {
        mode == .cumulative ? (points.last?.total ?? 0) : peak
    }

    func adjacent(to index: Int?, forward: Bool) -> Int? {
        guard !points.isEmpty else { return nil }
        guard let index else { return forward ? 0 : points.count - 1 }
        return min(points.count - 1, max(0, index + (forward ? 1 : -1)))
    }

    var axisTicks: [Double] {
        guard let last = points.last else { return [] }
        let step = max(1, Int(ceil(Double(points.count) / 4)))
        var ticks = stride(from: 0, to: points.count, by: step).map { Double($0) + 0.5 }
        if let previous = ticks.last, previous != last.x {
            // The end label extends left into the plot. Give it room on a partial month.
            if ticks.count > 1, last.x - previous < Double(step) * 0.75 { ticks.removeLast() }
            ticks.append(last.x)
        }
        return ticks
    }
}

struct CumulativeChart: View {
    let series: CumulativeSeries
    let mode: UsageChartMode
    let hourly: Bool
    let tone: Color
    var scope: UsageScope? = nil

    var body: some View {
        let data = series.points
        let upper = max(1, Double(series.maximum(for: mode)))
        let targetStep = upper / 2.5
        let magnitude = pow(10, floor(log10(targetStep)))
        let tickStep = max(1, [1.0, 2, 2.5, 5, 10].map { $0 * magnitude }
            .min { abs($0 - targetStep) < abs($1 - targetStep) } ?? 1)
        let axis = series.axisTicks
        Chart {
            if mode == .cumulative {
                AreaPlot(data, x: .value("时段", \.x), y: .value("累计 Token", \.total))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [tone.opacity(0.30), tone.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                LinePlot(data, x: .value("时段", \.x), y: .value("累计 Token", \.total))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(tone).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let last = data.last {
                    PointMark(x: .value("末次", last.x), y: .value("累计 Token", last.total))
                        .foregroundStyle(tone).symbolSize(22)
                }
            } else {
                // Numeric X values have no categorical unit for a relative bar width.
                // Explicit bucket edges keep the bars visible on continuous scales.
                RectanglePlot(data, xStart: .value("时段", \.barStart), xEnd: .value("时段", \.barEnd),
                              yStart: .value("时段 Token", \.baseline), yEnd: .value("时段 Token", \.added))
                    .foregroundStyle(tone).cornerRadius(2)
            }
        }
        .chartXScale(domain: 0...Double(max(1, data.count)), range: .plotDimension(padding: 0))
        .chartYScale(domain: (mode == .cumulative ? -upper * 0.29 : 0)...(upper * 1.07), range: .plotDimension(padding: 0))
        .chartYAxis {
            AxisMarks(position: .leading, values: Array(stride(from: 0.0, through: upper * 1.07, by: tickStep))) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3])).foregroundStyle(.primary.opacity(0.18))
                AxisValueLabel { if let y = v.as(Double.self) { Text(Fmt.compact(y)).font(.mono(9)) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: axis) { value in
                if let x = value.as(Double.self), data.indices.contains(Int(x)) {
                    let anchor: UnitPoint = x == axis.first ? .topLeading : x == axis.last ? .topTrailing : .top
                    AxisValueLabel(centered: false, anchor: anchor) {
                        Text(data[Int(x)].date, format: hourly ? .dateTime.hour() : .dateTime.month(.defaultDigits).day())
                            .font(.mono(9)).fixedSize()
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let anchor = proxy.plotFrame {
                    let plot = geo[anchor]
                    CumulativeCursor(series: series, mode: mode, hourly: hourly, tone: tone, scope: scope,
                                     yPosition: { proxy.position(forY: Double($0)) })
                        .frame(width: plot.width, height: plot.height)
                        .position(x: plot.midX, y: plot.midY)
                }
            }
        }
        .accessibilityLabel(mode == .cumulative ? "累计 Token 走势与分时新增柱图" : (hourly ? "每小时 Token 用量" : "每日 Token 用量"))
        .interactionMotion(value: mode)
    }
}

/// Keep pointer state inside the overlay so moving the mouse never rebuilds the chart or its parent cards.
private struct CumulativeCursor: View {
    let series: CumulativeSeries
    let mode: UsageChartMode
    let hourly: Bool
    let tone: Color
    let scope: UsageScope?
    let yPosition: (Int) -> CGFloat?
    @Environment(\.pixelLength) private var pixel
    @ViewState private var hover: Int?
    @ViewState private var locked: Int?
    @FocusState private var focused: Bool

    var body: some View {
        let data = series.points
        GeometryReader { geo in
            let width = geo.size.width
            let step = width / CGFloat(max(1, data.count))
            let current = (locked ?? hover).flatMap { data.indices.contains($0) ? $0 : nil }
            let baseline = yPosition(0)
            let selectedY = current.flatMap { yPosition(data[$0].tokens(for: mode)) }
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    // The small histogram below zero has its own scale. A shared x-axis
                    // keeps the selected hour or day aligned with the cumulative curve.
                    if mode == .cumulative, let baseline, series.peak > 0 {
                        let room = max(0, size.height - baseline - 4)
                        let barWidth = min(14, max(pixel, step * 0.62))
                        for (index, point) in data.enumerated() where point.added > 0 {
                            let h = max(pixel, room * CGFloat(point.added) / CGFloat(series.peak))
                            let rect = CGRect(x: step * point.x - barWidth / 2, y: size.height - h - 1,
                                              width: barWidth, height: h)
                            let opacity = current == index ? 1.0 : (point.added == series.peak ? 0.85 : 0.48)
                            context.fill(Path(roundedRect: rect, cornerRadius: min(2, h / 2)),
                                         with: .color(tone.opacity(opacity)))
                        }
                    }
                    if let current, let y = selectedY {
                        let point = data[current]
                        let x = point.x * step
                        var rule = Path()
                        rule.move(to: CGPoint(x: x, y: 0))
                        rule.addLine(to: CGPoint(x: x, y: size.height))
                        context.stroke(rule, with: .color(tone.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                        for (radius, color) in [(7.0, tone.opacity(0.2)), (4.5, Color(nsColor: .windowBackgroundColor)), (3.0, tone)] {
                            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: .color(color))
                        }
                    }
                }
                if let current {
                    let row = data[current]
                    let x = step * row.x
                    let box = min(198, width)
                    TooltipSurface {
                        HStack {
                            Text(row.date, format: hourly ? .dateTime.hour().minute() : .dateTime.month().day().weekday())
                            Spacer()
                            if locked != nil { Image(systemName: "pin.fill").foregroundStyle(tone) }
                            Text("\(mode == .cumulative ? row.totalRequests : row.requests) 次").foregroundStyle(.secondary)
                        }.font(.mono(10, weight: .medium))
                        if mode == .cumulative {
                            value("累计 Token", Fmt.exact(row.total), color: tone)
                            value("累计金额", Fmt.coveredMoney(row.accumulated, approximate: true))
                            value(hourly ? "本小时新增" : "当日新增", Fmt.exact(row.added))
                        } else {
                            value(hourly ? "本小时 Token" : "当日 Token", Fmt.exact(row.added), color: tone)
                            value("时段金额", Fmt.coveredMoney(row.amount, approximate: true))
                        }
                    }
                    .frame(width: box)
                    .fixedSize(horizontal: false, vertical: true)
                    .offset(x: x > width / 2 ? max(0, x - box - 12) : min(width - box, x + 12), y: -6)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                var next: Int?
                if case .active(let p) = phase { next = series.index(at: p.x, width: width) }
                if next != hover { hover = next }
            }
            .focusable()
            .focused($focused)
            .onTapGesture { point in
                let index = series.index(at: point.x, width: width)
                locked = locked == index ? nil : index
                focused = locked != nil
            }
            .onChange(of: scope) { hover = nil; locked = nil }
            .onChange(of: data.first?.date) { hover = nil; locked = nil }
            .onChange(of: hourly) { hover = nil; locked = nil }
            .onChange(of: data.last?.date) { if let locked, !data.indices.contains(locked) { self.locked = nil } }
            .onKeyPress(.leftArrow) { move(forward: false) }
            .onKeyPress(.rightArrow) { move(forward: true) }
            .onKeyPress(.escape) {
                guard locked != nil else { return .ignored }
                locked = nil
                focused = false
                return .handled
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(mode == .cumulative ? "累计走势读数" : (hourly ? "每小时读数" : "每日读数"))
            .accessibilityValue(current.map {
                let point = data[$0]
                let date = point.date.formatted(hourly ? .dateTime.hour().minute() : .dateTime.month().day())
                return "\(date)，\(Fmt.exact(point.tokens(for: mode))) Token"
            } ?? "尚未选择时段")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: _ = move(forward: true)
                case .decrement: _ = move(forward: false)
                @unknown default: break
                }
            }
        }
    }

    private func move(forward: Bool) -> KeyPress.Result {
        guard let index = series.adjacent(to: locked ?? hover, forward: forward) else { return .ignored }
        locked = index
        return .handled
    }

    private func value(_ title: String, _ value: String, color: Color = .primary) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 3)
            Text(verbatim: value).fontWeight(.medium).foregroundStyle(color)
        }.font(.mono(10)).lineLimit(1).minimumScaleFactor(0.8)
    }
}
