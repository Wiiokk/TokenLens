import SwiftUI
import Charts

enum UsageChartMode {
    case cumulative, interval

    mutating func toggle() {
        self = self == .cumulative ? .interval : .cumulative
    }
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
            // A partial month can put the final bucket too close to the previous tick.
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
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        UsagePlot(series: series, hourly: hourly, tone: tone, scope: scope,
                  progress: mode == .interval ? 1 : 0)
            .animation(disabled || reduced ? nil : .smooth(duration: 0.26), value: mode)
    }
}

/// One histogram grows from the foot of the curve into the interval view.
/// Hide the old scale before revealing its replacement. Dates stay in place.
struct UsageChartPhase {
    let progress: CGFloat
    init(_ progress: CGFloat) { self.progress = min(1, max(0, progress)) }

    var mode: UsageChartMode { progress < 0.5 ? .cumulative : .interval }
    var settled: Bool { progress == 0 || progress == 1 }
    var axisOpacity: Double { Double(max(0, (abs(progress - 0.5) - 0.12) / 0.38)) }
    var expansion: CGFloat { min(1, max(0, (progress - 0.18) / 0.82)) }

    func maximumHeight(_ height: CGFloat) -> CGFloat {
        let compact = max(0, height * 0.29 / 1.36 - 4)
        return compact + (height / 1.07 - compact) * expansion
    }
}

private struct UsagePlot: View, Animatable {
    let series: CumulativeSeries
    let hourly: Bool
    let tone: Color
    let scope: UsageScope?
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let data = series.points
        let phase = UsageChartPhase(progress)
        let mode = phase.mode
        let upper = max(1, Double(series.maximum(for: mode)))
        let targetStep = upper / 2.5
        let magnitude = pow(10, floor(log10(targetStep)))
        let tickStep = max(1, [1.0, 2, 2.5, 5, 10].map { $0 * magnitude }
            .min { abs($0 - targetStep) < abs($1 - targetStep) } ?? 1)
        let axis = series.axisTicks
        Chart {
            if mode == .cumulative {
                AreaPlot(data, x: .value(tr("时段"), \.x), y: .value(tr("累计 Token"), \.total))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [tone.opacity(0.30 * phase.axisOpacity), tone.opacity(0.02 * phase.axisOpacity)],
                                                    startPoint: .top, endPoint: .bottom))
                LinePlot(data, x: .value(tr("时段"), \.x), y: .value(tr("累计 Token"), \.total))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(tone.opacity(phase.axisOpacity)).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let last = data.last {
                    PointMark(x: .value(tr("末次"), last.x), y: .value(tr("累计 Token"), last.total))
                        .foregroundStyle(tone.opacity(phase.axisOpacity)).symbolSize(22)
                }
            } else {
                // The overlay draws the same bars at both ends of the animation.
                RuleMark(y: .value(tr("基线"), 0)).foregroundStyle(.clear)
            }
        }
        .chartXScale(domain: 0...Double(max(1, data.count)), range: .plotDimension(padding: 0))
        .chartYScale(domain: (mode == .cumulative ? -upper * 0.29 : 0)...(upper * 1.07), range: .plotDimension(padding: 0))
        .chartYAxis {
            AxisMarks(position: .leading, values: Array(stride(from: 0.0, through: upper * 1.07, by: tickStep))) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3])).foregroundStyle(.primary.opacity(0.18 * phase.axisOpacity))
                AxisValueLabel {
                    if let y = v.as(Double.self) {
                        // Keep bucket centers fixed when the peak and total have different digit counts.
                        Text(Fmt.compact(y)).font(.mono(9)).lineLimit(1).minimumScaleFactor(0.8)
                            .frame(width: 38, alignment: .trailing).opacity(phase.axisOpacity)
                    }
                }
            }
        }
        .chartXAxis(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let anchor = proxy.plotFrame {
                    let plot = geo[anchor]
                    // Use the same bucket centers as the bars. Charts can shift
                    // edge labels by half a bucket or suppress the last one.
                    let step = plot.width / CGFloat(max(1, data.count))
                    ForEach(axis, id: \.self) { x in
                        Text(data[Int(x)].date, format: hourly ? .dateTime.hour() : .dateTime.month(.defaultDigits).day())
                            .font(.mono(9)).foregroundStyle(.secondary).fixedSize()
                            .position(x: min(geo.size.width - 15, plot.minX + x * step), y: plot.maxY + 9)
                            .allowsHitTesting(false)
                    }
                    CumulativeCursor(series: series, phase: phase, hourly: hourly, tone: tone, scope: scope,
                                     yPosition: { proxy.position(forY: Double($0)) })
                        .id(phase.settled ? phase.mode : nil) // A pin belongs to one scale only.
                        .allowsHitTesting(phase.settled)
                        .frame(width: plot.width, height: plot.height)
                        .position(x: plot.midX, y: plot.midY)
                }
            }
        }
        .padding(.bottom, 17)
        .transaction { $0.animation = nil }
        .accessibilityLabel(mode == .cumulative ? tr("累计 Token 走势与分时新增柱图") : (hourly ? tr("每小时 Token 用量") : tr("每日 Token 用量")))
    }
}

/// Keep pointer state inside the overlay so moving the mouse never rebuilds the chart or its parent cards.
private struct CumulativeCursor: View {
    let series: CumulativeSeries
    let phase: UsageChartPhase
    private var mode: UsageChartMode { phase.mode }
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
            let selectedY = current.flatMap { yPosition(data[$0].tokens(for: mode)) }
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    if series.peak > 0 {
                        let room = phase.maximumHeight(size.height)
                        let compact = min(14, step * 0.62)
                        let full = step * (data.first?.barHalfWidth ?? 0) * 2
                        let width = max(pixel, compact + (full - compact) * phase.expansion)
                        for (index, point) in data.enumerated() where point.added > 0 {
                            let h = max(pixel, room * CGFloat(point.added) / CGFloat(series.peak))
                            let rect = CGRect(x: step * point.x - width / 2, y: size.height - h - (1 - phase.expansion),
                                              width: width, height: h)
                            let base = current == index ? 1.0 : (point.added == series.peak ? 0.85 : 0.48)
                            let opacity = base + (1 - base) * Double(phase.expansion)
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
                            Text(tr("\(mode == .cumulative ? row.totalRequests : row.requests) 次")).foregroundStyle(.secondary)
                        }.font(.mono(10, weight: .medium))
                        if mode == .cumulative {
                            value(tr("累计 Token"), Fmt.exact(row.total), color: tone)
                            value(tr("累计金额"), Fmt.coveredMoney(row.accumulated, approximate: true))
                            value(hourly ? tr("本小时新增") : tr("当日新增"), Fmt.exact(row.added))
                        } else {
                            value(hourly ? tr("本小时 Token") : tr("当日 Token"), Fmt.exact(row.added), color: tone)
                            value(tr("时段金额"), Fmt.coveredMoney(row.amount, approximate: true))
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
            .accessibilityLabel(mode == .cumulative ? tr("累计走势读数") : (hourly ? tr("每小时读数") : tr("每日读数")))
            .accessibilityValue(current.map {
                let point = data[$0]
                let date = point.date.formatted(hourly ? .dateTime.hour().minute() : .dateTime.month().day())
                return "\(date)，\(Fmt.exact(point.tokens(for: mode))) Token"
            } ?? tr("尚未选择时段"))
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
