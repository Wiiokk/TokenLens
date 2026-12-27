import SwiftUI

enum HUDTurnPalette {
    static let write = Color(light: 0x7866be, dark: 0xb1a3f4)
    static let input = Color(light: 0x398cdb, dark: 0x55a5f6)
    static let thinking = Color(light: 0xc8588c, dark: 0xee80b5)
    static let output = Color(light: 0xc66c12, dark: 0xee9b4c)
    static let cache = Color(light: 0x009e90, dark: 0x2dcfc0)
    static let amber = Color(light: 0xc96b00, dark: 0xffad43)
}

private func tick(_ value: Int) -> String {
    let n = Double(value)
    let scale: Double = n >= 1e9 ? 1e9 : n >= 1e6 ? 1e6 : n >= 1e3 ? 1e3 : 1
    let suffix = scale == 1e9 ? "B" : scale == 1e6 ? "M" : scale == 1e3 ? "k" : ""
    return (n / scale).formatted(.number.locale(AppLanguage.displayLocale).precision(.significantDigits(1...3))) + suffix
}

struct HUDTurnChart: View {
    let series: HUDTurnSeries
    let selection: String?
    let select: (String?) -> Void
    @ViewState private var page = 0
    private typealias P = HUDTurnPalette

    var body: some View {
        let count = series.points.count
        // Fixed-size pages keep every turn addressable on large ledgers. Page
        // zero follows the newest turns, without allocating a view per receipt.
        let size = 48
        let last = max(0, count - 1) / size
        let current = min(page, last)
        let upper = count - current * size
        let lower = max(0, upper - size)
        let points = Array(series.points[lower..<upper])
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(series.turnCount > 0 ? tr("每轮新增 Token") : tr("每次请求新增 Token"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                if last > 0 {
                    Button { changePage(current + 1) } label: { Image(systemName: "chevron.left") }
                        .disabled(current == last).accessibilityLabel(tr("上一页"))
                    Text("\(lower + 1)–\(upper) / \(count)").monospacedDigit().foregroundStyle(.secondary)
                    Button { changePage(current - 1) } label: { Image(systemName: "chevron.right") }
                        .disabled(current == 0).accessibilityLabel(tr("下一页"))
                }
            }.controlSize(.mini)
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        kinds
                        markers
                    }.fixedSize()
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 10) { kinds }
                        HStack(spacing: 10) { markers }
                    }
                }
                if series.turnCount > 0 {
                    Text(tr("数字标出用量最高的几轮，点击查看调用"))
                    if series.turnCount < count { Text(tr("R 表示未记录轮次的请求")) }
                } else {
                    Text(tr("未记录轮次，按请求显示"))
                }
            }
            .foregroundStyle(.secondary)
            HUDTurnPlot(points: points, selection: selection, select: select)
                .id(current)
        }
        .font(.system(size: 11))
        .padding(12)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.075), lineWidth: 0.5))
    }

    @ViewBuilder private var kinds: some View {
        if series.totals.cacheWrite > 0 { key(tr("缓存写入"), P.write) }
        key(tr("输入"), P.input)
        if series.totals.thinking > 0 { key(tr("思考"), P.thinking) }
        key(tr("输出"), P.output)
    }

    @ViewBuilder private var markers: some View {
        if series.hasChildren { Label(tr("浅色为子代理用量"), systemImage: "square.3.layers.3d") }
        if series.hasMisses || series.hasResends {
            Label(series.hasResends ? tr("疑似重发") : tr("缓存未命中"), systemImage: "arrow.clockwise")
                .foregroundStyle(P.amber)
        }
        if series.hasCompactions {
            HStack(spacing: 4) {
                VStack(spacing: 1.5) {
                    ForEach(0..<3, id: \.self) { _ in Rectangle().frame(width: 1.5, height: 2.5) }
                }
                Text(tr("已压缩"))
            }.foregroundStyle(P.amber)
        }
    }

    private func changePage(_ target: Int) {
        page = target
        if selection != nil { select(nil) }
    }

    private func key(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 7, height: 7)
            Text(title)
        }
    }
}

private struct HUDTurnPlot: View {
    let points: [HUDTurnPoint]
    let selection: String?
    let select: (String?) -> Void
    @ViewState private var hover: Int?
    private typealias P = HUDTurnPalette
    private let top: CGFloat = 176
    private let bottom: CGFloat = 100
    private let origin: CGFloat = 247
    private let axis: CGFloat = 45

    private var limit: Int? {
        let limits = Set(points.compactMap(\.limit))
        return limits.count == 1 ? limits.first : nil
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let step = max(1, width - axis) / CGFloat(max(1, points.count))
            let active = hover ?? points.firstIndex { $0.id == selection }
            ZStack(alignment: .topLeading) {
                if let active, points.indices.contains(active) {
                    let x = CGFloat(active) * step
                    let tint = selection == points[active].id ? Palette.accent.opacity(0.12) : Color.primary.opacity(0.045)
                    Rectangle().fill(tint).frame(width: step, height: top).offset(x: x)
                    Rectangle().fill(tint).frame(width: step, height: bottom).offset(x: x, y: origin)
                }
                Canvas { context, size in
                    draw(&context, width: max(1, size.width - axis), step: step)
                }
                VStack(spacing: 11) {
                    Divider()
                    HStack {
                        Text(tr("上下文窗口")).font(.system(size: 13, weight: .semibold))
                        Spacer(minLength: 4)
                        Text(tr("缓存读取 + 新增输入") + (limit.map { " · " + tr("上限") + " " + tick($0) } ?? ""))
                            .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }.offset(y: top + 26)
                if let hover, points.indices.contains(hover) {
                    let card = min(226, width)
                    let x = CGFloat(hover) * step
                    HUDTurnInspector(point: points[hover])
                        .frame(width: card)
                        .offset(x: x > width / 2 ? max(0, x - card - 8) : min(width - card, x + step + 8))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case let .active(cursor):
                    let next = hit(cursor, step: step)
                    if next != hover { hover = next }
                case .ended: hover = nil
                }
            }
            .onTapGesture { cursor in
                if let i = hit(cursor, step: step) { select(points[i].id) }
            }
            .accessibilityChildren {
                ForEach(points) { item in
                    Button(item.label + " · " + Fmt.exact(item.added) + " " + tr("新增 Token")) { select(item.id) }
                }
            }
        }.frame(height: origin + bottom + 6)
    }

    private func hit(_ cursor: CGPoint, step: CGFloat) -> Int? {
        let i = Int(cursor.x / step)
        guard points.indices.contains(i), cursor.x >= 0,
              cursor.y <= top + 16 || cursor.y >= origin else { return nil }
        return i
    }

    private func draw(_ c: inout GraphicsContext, width: CGFloat, step: CGFloat) {
        guard !points.isEmpty else { return }
        let high = points.map(\.added).max() ?? 0
        let unit = pow(10, floor(log10(max(1, Double(high) / 3))))
        let spacing = [1.0, 2, 2.5, 5, 10].first { $0 * unit * 3 >= Double(high) } ?? 10
        let grid = max(1, Int(ceil(spacing * unit)))
        let scale = (top - 27) / CGFloat(grid * 3)
        let contextMax = max(1, limit ?? 0, points.map(\.peak).max() ?? 0)
        let contextScale = bottom / CGFloat(contextMax)
        let bar = min(34, step * 0.67)
        let muted = Color.secondary
        let rule = Color.primary.opacity(0.09)
        let edge = origin + bottom
        let line = StrokeStyle(lineWidth: 1, dash: [3, 3])
        let cap = limit
        func x(_ i: Int) -> CGFloat { (CGFloat(i) + 0.5) * step }
        func label(_ text: String, _ point: CGPoint, _ anchor: UnitPoint, _ color: Color, bold: Bool = false) {
            let t = Text(verbatim: text).font(.system(size: 10, weight: bold ? .semibold : .regular))
                .monospacedDigit().foregroundStyle(color)
            c.draw(t, at: point, anchor: anchor)
        }
        func stroke(_ a: CGPoint, _ b: CGPoint, _ color: Color, style: StrokeStyle = StrokeStyle(lineWidth: 0.5)) {
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            c.stroke(path, with: .color(color), style: style)
        }
        if let cap {
            let band = CGRect(x: 0, y: edge - CGFloat(cap) * contextScale,
                              width: width, height: CGFloat(cap) * contextScale * 0.2)
            c.fill(Path(band), with: .color(P.amber.opacity(0.06)))
        }
        for i in 0...3 {
            let y = top - CGFloat(i * grid) * scale
            stroke(.init(x: 0, y: y), .init(x: width, y: y), rule)
            label(tick(i * grid), .init(x: width + 8, y: y), .leading, muted)
        }
        for i in 0...2 {
            let y = edge - CGFloat(i) * bottom / 2
            stroke(.init(x: 0, y: y), .init(x: width, y: y), rule)
            label(tick(contextMax * i / 2), .init(x: width + 8, y: y), .leading, cap == contextMax && i == 2 ? P.amber : muted)
        }
        let labels = min(points.count, width > 300 ? 4 : 2)
        for i in 0..<labels {
            let j = (points.count - 1) * i / max(1, labels - 1)
            let first = i == 0 && labels > 1
            let last = i == labels - 1 && labels > 1
            label(points[j].label, .init(x: first ? 0 : last ? width : x(j), y: top + 11),
                  first ? .leading : last ? .trailing : .center, muted)
        }
        var peaks = [Int]()
        for i in points.indices.sorted(by: { points[$0].added > points[$1].added }) {
            guard points[i].added > 0, peaks.allSatisfy({ abs(x($0) - x(i)) > 45 }) else { continue }
            peaks.append(i)
            if peaks.count >= min(3, 1 + points.count / 12) { break }
        }

        var segment = Path()
        var start = 0
        var priorLabel: CGFloat = -100
        for (i, point) in points.enumerated() {
            let mid = x(i)
            let left = mid - bar / 2
            var y = top
            let t = point.totals, child = point.child
            for (value, portion, color) in [
                (t.cacheWrite, child.cacheWrite, P.write),
                (t.input, child.input, P.input),
                (t.thinking, child.thinking, P.thinking),
                (t.output - t.thinking, child.output - child.thinking, P.output)
            ] {
                for (part, tint) in [(value - portion, color), (portion, color.opacity(0.42))] where part > 0 {
                    let h = CGFloat(part) * scale
                    y -= h
                    let rect = CGRect(x: left, y: y, width: bar, height: h)
                    c.fill(Path(rect), with: .color(tint))
                }
            }
            let resend = point.missed > 0 || point.resent > 0
            if point.child.requests > 0 || resend {
                let pair = point.child.requests > 0 && resend
                let iconWidth = min(8, step * 0.9 / (pair ? 2 : 1))
                let iconY = y - iconWidth - 2
                if point.child.requests > 0 {
                    let icon = Image(systemName: "square.3.layers.3d")
                    c.draw(icon, in: CGRect(x: mid - (pair ? iconWidth : iconWidth / 2), y: iconY, width: iconWidth, height: iconWidth))
                }
                if resend {
                    var icon = c.resolve(Image(systemName: "arrow.clockwise"))
                    icon.shading = .color(P.amber)
                    c.draw(icon, in: CGRect(x: mid - (pair ? 0 : iconWidth / 2), y: iconY, width: iconWidth, height: iconWidth))
                }
                y -= 10
            }
            if peaks.contains(i) {
                label(tick(point.added), .init(x: min(width - 15, max(16, mid)), y: y - 1), .bottom, .primary, bold: true)
            }
            let p = CGPoint(x: mid, y: edge - CGFloat(point.context) * contextScale)
            if i == 0 || point.breakBefore || points[i - 1].limit != point.limit {
                start = i
                segment = Path()
                segment.move(to: p)
            } else { segment.addLine(to: p) }
            let final = i == points.count - 1
            if final || points[i + 1].breakBefore || points[i + 1].limit != point.limit {
                var area = segment
                area.addLine(to: .init(x: mid, y: edge))
                area.addLine(to: .init(x: x(start), y: edge))
                area.closeSubpath()
                c.fill(area, with: .color(P.cache.opacity(0.16)))
                c.stroke(segment, with: .color(P.cache), lineWidth: 1.5)
                if i == start {
                    c.fill(Path(ellipseIn: .init(x: mid - 2, y: p.y - 2, width: 4, height: 4)), with: .color(P.cache))
                }
            }
            if point.peak > point.context {
                let y = edge - CGFloat(point.peak) * contextScale
                stroke(.init(x: mid, y: y), p, P.cache)
                stroke(.init(x: mid - 2.5, y: y), .init(x: mid + 2.5, y: y), P.cache)
            }
            if point.breakBefore || final && point.compressed {
                let boundary = mid + (point.breakBefore ? -step : step) / 2
                stroke(.init(x: boundary, y: 0), .init(x: boundary, y: top), P.amber, style: line)
                stroke(.init(x: boundary, y: origin), .init(x: boundary, y: edge), P.amber, style: line)
                let labelWidth = AppLanguage.current == .chinese ? 44.0 : 76.0
                if boundary - priorLabel > labelWidth && width - boundary > labelWidth {
                    label(tr("已压缩"), .init(x: boundary + 3, y: edge - 1), .bottomLeading, P.amber)
                    priorLabel = boundary
                }
            }
            if final {
                let dot = Path(ellipseIn: .init(x: mid - 3, y: p.y - 3, width: 6, height: 6))
                c.fill(dot, with: .color(P.cache))
                c.stroke(dot, with: .color(Color(nsColor: .controlBackgroundColor)), lineWidth: 1.25)
                let pct = point.limit.map { " · " + Fmt.percent(Double(point.context) / Double($0), digits: 0) } ?? ""
                label(tick(point.context) + pct, .init(x: mid - 6, y: max(origin + 12, p.y - 3)), .bottomTrailing, .primary, bold: true)
            }
        }
        if let cap {
            let y = edge - CGFloat(cap) * contextScale
            stroke(.init(x: 0, y: y), .init(x: width, y: y), P.amber, style: line)
            label(tr("上限") + " " + tick(cap), .init(x: 3, y: y + 2), .topLeading, P.amber)
        }
    }
}

private struct HUDTurnInspector: View {
    let point: HUDTurnPoint
    private typealias P = HUDTurnPalette

    var body: some View {
        let t = point.totals
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(point.label + " · " + point.date.formatted(.dateTime.weekday().hour().minute().locale(AppLanguage.displayLocale)))
                Spacer(minLength: 4)
                if point.compressed { Text(tr("已压缩")).foregroundStyle(P.amber) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(tick(point.added)).font(.system(size: 14, weight: .bold)).foregroundStyle(Color.primary)
                Text(tr("新增 Token"))
            }
            if t.cacheWrite > 0 { row(P.write, tr("缓存写入"), t.cacheWrite) }
            row(P.input, tr("输入"), t.input)
            row(P.thinking, tr("思考"), t.thinking)
            row(P.output, tr("输出"), max(0, t.output - t.thinking))
            row(P.cache, tr("缓存读取"), t.cacheRead)
            Text(point.rows.count == 1 ? tr("1 次调用") : Fmt.exact(point.rows.count) + " " + tr("次调用"))
            if point.child.requests > 0 { Text(tr("子代理新增") + " " + tick(point.childAdded)) }
            if point.resent > 0 { Text(tr("疑似重发") + " ≈" + tick(point.resent)) }
            if point.missed > 0 { Text(tr("估计漏读") + " " + tick(point.missed)) }
            Text(tr("上下文") + " " + tick(point.context) + " · " + tr("轮中最高") + " " + tick(point.peak))
            if let cap = point.limit { Text(tr("上限") + " " + tick(cap)) }
            if t.amount.entirelyUnpriced { Text(tr("未定价")) }
            else { Text("≈" + Fmt.money(t.cost) + (t.unpriced > 0 ? "+ " : " ") + tr("API 等价金额")) }
        }
        .lineLimit(1).minimumScaleFactor(0.76)
        .font(.system(size: 11)).monospacedDigit()
        .foregroundStyle(.secondary)
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .shadow(color: Color.black.opacity(0.14), radius: 9, y: 4)
    }

    private func row(_ color: Color, _ name: String, _ value: Int) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 7, height: 7)
            Text(name)
            Spacer(minLength: 4)
            Text(tick(value)).foregroundStyle(Color.primary)
        }
    }
}
