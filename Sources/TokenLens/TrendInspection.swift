import Charts
import SwiftUI

/// Charts in a group use the same numeric bucket centers. This also keeps repeated
/// local hours distinct when clocks move back and calendar days vary in length.
struct TrendSeries {
    enum Gap: String {
        case missing = "无记录"
        case unpriced = "未定价"
    }

    let cumulative: CumulativeSeries
    var count: Int { cumulative.points.count }
    let metric: TrendMetric
    let gaps: [Gap?]
    let runs: [Range<Int>]
    let emptyRanges: [Range<Int>]

    init(_ buckets: [Bucket], metric: TrendMetric) {
        self.metric = metric
        cumulative = CumulativeSeries(buckets)
        gaps = buckets.map { bucket -> Gap? in
            let totals = bucket.totals
            if totals.pricedRecords == 0 && totals.unpriced == 0 && bucket.requests == 0 && bucket.tokens == 0 {
                return .missing
            }
            if metric == .cost && totals.amount.entirelyUnpriced { return .unpriced }
            return nil
        }
        var data: [Range<Int>] = [], holes: [Range<Int>] = []
        var start = 0
        for end in 0..<gaps.count where end + 1 == gaps.count || gaps[end] != gaps[end + 1] {
            if gaps[end] == nil { data.append(start..<(end + 1)) }
            else { holes.append(start..<(end + 1)) }
            start = end + 1
        }
        runs = data
        emptyRanges = holes
    }

    func value(_ index: Int) -> Double {
        let point = cumulative.points[index]
        return metric == .cost ? point.accumulated.value : Double(point.total)
    }
}

/// No parent reads this observable. Only the value captions and transparent guides
/// update on movement, and only when crossing a column boundary.
@Observable @MainActor final class TrendCursor {
    enum Source { case bars, tokens, cost }
    private(set) var selected: Int?
    private(set) var pinned = false
    @ObservationIgnored private var owner: Source?

    func hover(_ index: Int?, from source: Source) {
        guard !pinned, index != nil || owner == source else { return }
        owner = index == nil ? nil : source
        if selected != index { selected = index }
    }

    func pin(_ index: Int) {
        if pinned && selected == index { reset(); return }
        selected = index
        pinned = true
    }

    func move(_ forward: Bool, in series: CumulativeSeries) {
        guard let next = series.adjacent(to: selected, forward: forward) else { return }
        selected = next
        pinned = true
    }

    func reset() {
        selected = nil
        pinned = false
        owner = nil
    }
}

private struct TrendGaps: View {
    let series: TrendSeries
    var body: some View {
        Canvas { context, size in
            let unit = size.width / CGFloat(max(1, series.count))
            for range in series.emptyRanges {
                let x = CGFloat(range.lowerBound) * unit
                let end = CGFloat(range.upperBound) * unit
                let color: Color = series.gaps[range.lowerBound] == .unpriced ? Palette.warning : .secondary
                var path = Path()
                path.move(to: .init(x: x, y: size.height - 1))
                path.addLine(to: .init(x: end, y: size.height - 1))
                context.stroke(path, with: .color(color.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }.allowsHitTesting(false)
    }
}

struct TrendGuide<Tip: View>: View {
    let cursor: TrendCursor
    let source: TrendCursor.Source
    let series: TrendSeries
    let proxy: ChartProxy
    let color: Color
    @ViewBuilder var tip: (Int) -> Tip
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let plot = geometry[anchor]
                inspector(width: plot.width, height: plot.height)
                    .frame(width: plot.width, height: plot.height)
                    .position(x: plot.midX, y: plot.midY)
            }
        }
    }

    private func inspector(width: CGFloat, height: CGFloat) -> some View {
        let current = cursor.selected.flatMap { series.gaps.indices.contains($0) ? $0 : nil }
        return ZStack(alignment: .topLeading) {
            TrendGaps(series: series)
            if let index = current {
                let step = width / CGFloat(max(1, series.count))
                let x = (CGFloat(index) + 0.5) * step
                if source == .bars {
                    Rectangle().fill(color.opacity(0.09)).frame(width: step).offset(x: x - step / 2)
                }
                Path { path in
                    path.move(to: .init(x: x, y: 0))
                    path.addLine(to: .init(x: x, y: height))
                }.stroke(color.opacity(cursor.pinned ? 0.9 : 0.62), style: StrokeStyle(lineWidth: 1, dash: [4, 2]))
                if source != .bars, series.gaps[index] == nil, let y = proxy.position(forY: series.value(index)) {
                    Circle().fill(color).frame(width: 7, height: 7)
                        .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                        .position(x: x, y: y)
                }
                if source == .bars {
                    let box = min(width, 212)
                    tip(index).frame(width: box).fixedSize(horizontal: false, vertical: true)
                        .offset(x: x > width / 2 ? max(0, x - box - 10) : min(width - box, x + 10))
                        .allowsHitTesting(false)
                }
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let location): cursor.hover(series.cumulative.index(at: location.x, width: width), from: source)
            case .ended: cursor.hover(nil, from: source)
            }
        }
        .focusable()
        .focused($focused)
        .onTapGesture { location in
            if let index = series.cumulative.index(at: location.x, width: width) { cursor.pin(index) }
            focused = cursor.pinned
        }
        .onKeyPress(.escape) { cursor.reset(); focused = false; return .handled }
        .onKeyPress(.leftArrow) { cursor.move(false, in: series.cumulative); return .handled }
        .onKeyPress(.rightArrow) { cursor.move(true, in: series.cumulative); return .handled }
        .onDisappear { cursor.hover(nil, from: source) }
    }
}
