import SwiftUI

struct AtlasMap: View {
    @Environment(\.pixelLength) private var pixel
    let stars: [AtlasStar]
    let slots: [String]
    let highlighted: String
    let selected: AtlasLink?
    let showNames: Bool
    var maxTokens: Int? = nil
    var modelColors: [String: Color] = [:]
    var onStar: ((String) -> Void)?
    var onLink: ((AtlasLink) -> Void)?

    private struct Dot {
        let star: AtlasStar
        let p: CGPoint
        let radius: CGFloat
        let index: Int

        var bounds: CGRect {
            CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)
        }
    }
    private struct Line {
        let a, b: Dot
        let edge: AtlasLink
    }

    static func colors(_ models: [String]) -> [String: Color] {
        let swatches: [UInt32] = [0x78C8F3, 0xB0A1FD, 0xF3B976, 0x73D9CA, 0xF599B8, 0xA3DB97, 0xF0DB88, 0x93A6F9]
        var result: [String: Color] = [:]
        for (index, model) in Set(models).sorted().enumerated() {
            result[model] = index < swatches.count ? Color(hex: swatches[index])
                : Color(hue: (Double(index) * 0.61803398875).truncatingRemainder(dividingBy: 1), saturation: 0.41, brightness: 0.94)
        }
        return result
    }
    var body: some View {
        GeometryReader { box in
            let dots = layout(box.size)
            let lines = connections(dots)
            Canvas { ctx, size in
                let rect = CGRect(origin: .zero, size: size)
                ctx.fill(Path(rect), with: .linearGradient(Gradient(colors: [Color(hex: 0x192B42), Color(hex: 0x101A2D), Color(hex: 0x21243B)]),
                                                           startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                for line in lines {
                    var p = Path()
                    p.move(to: line.a.p); p.addLine(to: line.b.p)
                    let focus = selected?.id == line.edge.id
                    let related = !highlighted.isEmpty && (line.edge.a == highlighted || line.edge.b == highlighted)
                    let alpha = focus ? 0.95 : (related ? 0.47 : 0.13)
                    ctx.stroke(p, with: .color(Color(hex: 0xBCDCEC).opacity(alpha)),
                               style: StrokeStyle(lineWidth: focus ? 2.4 : min(1.8, 0.6 + Double(line.edge.days.count) * 0.045),
                                                  lineCap: .round))
                }
                for dot in dots {
                    let tint = modelColors[dot.star.model] ?? .cyan
                    let r = dot.radius
                    let shape = dot.bounds
                    let focused = highlighted == dot.star.id || selected.map { $0.a == dot.star.id || $0.b == dot.star.id } == true
                    ctx.fill(Path(ellipseIn: shape), with: .radialGradient(
                        Gradient(colors: [tint.mix(with: .white, by: 0.2), tint.mix(with: Color(hex: 0x193656), by: 0.24)]), center: .init(x: dot.p.x-r/3, y: dot.p.y-r/2),
                        startRadius: 0, endRadius: max(1, r*1.55)))
                    ctx.stroke(Path(ellipseIn: shape), with: .color(tint.opacity(0.94)), lineWidth: pixel)
                    if focused {
                        ctx.stroke(Path(ellipseIn: shape.insetBy(dx: -4, dy: -4)), with: .color(.white), lineWidth: 1)
                    }
                }
                drawLabels(dots, in: rect, context: ctx)
            }
            .contentShape(Rectangle())
            .onTapGesture { point in
                if let dot = dots.min(by: { distance($0.p, point) < distance($1.p, point) }),
                   distance(dot.p, point) <= max(11, dot.radius+4) { onStar?(dot.star.id); return }
                let hits = lines.map { ($0.edge, distance(point, from: $0.a.p, to: $0.b.p)) }
                if let near = hits.min(by: { $0.1 < $1.1 }), near.1 <= 6 { onLink?(near.0) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("项目星图，\(dots.count) 个项目，\(lines.count) 组同日活跃。可从右侧选择项目与连线。"))
        }.clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func drawLabels(_ dots: [Dot], in rect: CGRect, context: GraphicsContext) {
        let safe = rect.insetBy(dx: 6, dy: 6)
        var occupied = dots.map { $0.bounds.insetBy(dx: -5, dy: -5) }
        let priority = Set([highlighted, selected?.a, selected?.b].compactMap { $0 })
        let ordered = dots.filter { priority.contains($0.star.id) } + dots.filter { !priority.contains($0.star.id) }
        for dot in ordered {
            let name = showNames ? dot.star.name : tr("项目 ") + String(dot.index + 1)
            let weight: Font.Weight = priority.contains(dot.star.id) ? .semibold : .medium
            // Keep as much of the name as fits. Preserve the suffix to distinguish similar names.
            for count in [17, 10, 6] {
                let tail = count / 3
                let title = name.count <= count ? name : String(name.prefix(count - tail - 1)) + "…" + name.suffix(tail)
                let text = context.resolve(Text(title).font(.system(size: 11, weight: weight)).foregroundStyle(.white))
                let measured = text.measure(in: CGSize(width: CGFloat.infinity, height: 18))
                let width = ceil(measured.width) + 6, height = ceil(measured.height) + 2
                guard width <= safe.width, height <= safe.height else { continue }
                let dx = width / 2 + dot.radius + 7, dy = height / 2 + dot.radius + 7
                let centers = [CGPoint(x: dot.p.x, y: dot.p.y + dy), CGPoint(x: dot.p.x, y: dot.p.y - dy),
                               CGPoint(x: dot.p.x + dx, y: dot.p.y), CGPoint(x: dot.p.x - dx, y: dot.p.y),
                               CGPoint(x: dot.p.x + dx, y: dot.p.y + dy), CGPoint(x: dot.p.x - dx, y: dot.p.y + dy),
                               CGPoint(x: dot.p.x + dx, y: dot.p.y - dy), CGPoint(x: dot.p.x - dx, y: dot.p.y - dy)]
                var placed = false
                for center in centers {
                    let x = min(max(center.x - width / 2, safe.minX), safe.maxX - width)
                    let y = min(max(center.y - height / 2, safe.minY), safe.maxY - height)
                    let plate = CGRect(x: (x / pixel).rounded() * pixel, y: (y / pixel).rounded() * pixel,
                                       width: width, height: height)
                    guard occupied.allSatisfy({ !$0.intersects(plate) }) else { continue }
                    context.fill(Path(roundedRect: plate, cornerRadius: 3), with: .color(Color(hex: 0x122036).opacity(0.78)))
                    context.draw(text, at: CGPoint(x: plate.midX, y: plate.midY))
                    occupied.append(plate.insetBy(dx: -1, dy: -1))
                    placed = true
                    break
                }
                if placed { break }
            }
        }
    }

    private func layout(_ size: CGSize) -> [Dot] {
        let peak = max(1, maxTokens ?? stars.map(\.tokens).max() ?? 1)
        let byID = Dictionary(uniqueKeysWithValues: stars.map { ($0.id, $0) })
        let count = slots.count
        let radius = min(31, size.width * 0.052, size.height * 0.079)
        // Stable slots across the monthly scrubber. An inner ring leaves the larger nodes clear of the rim.
        let innerCount = count <= 5 ? 0 : min(3, count / 3)
        return slots.enumerated().compactMap { i, id in
            guard let star = byID[id] else { return nil }
            let inner = i < innerCount
            let n = max(1, inner ? innerCount : count-innerCount)
            let k = inner ? i : i-innerCount
            let angle = Double(k)*2*Double.pi/Double(n) - Double.pi*0.5 + (inner ? 0.71 : 0.17)
            let xScale: Double = count == 1 ? 0 : inner ? 0.185 : 0.395
            let yScale: Double = count == 1 ? 0 : inner ? 0.135 : 0.343
            let point = CGPoint(x: size.width*(0.5 + xScale*cos(angle)), y: size.height*(0.46 + yScale*sin(angle)))
            return Dot(star: star, p: point, radius: radius * sqrt(Double(star.tokens)/Double(peak)), index: i)
        }
    }
    private func connections(_ dots: [Dot]) -> [Line] {
        var result: [Line] = []
        for (index, first) in dots.enumerated() {
            for second in dots.dropFirst(index+1) {
                if let edge = AtlasLink.between(first.star, second.star) { result.append(Line(a: first, b: second, edge: edge)) }
            }
        }
        return result
    }
    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x-b.x, a.y-b.y) }
    private func distance(_ p: CGPoint, from a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x-a.x, dy = b.y-a.y
        let len = dx*dx + dy*dy
        guard len > 0 else { return distance(p, a) }
        let t = min(1, max(0, ((p.x-a.x)*dx + (p.y-a.y)*dy)/len))
        return distance(p, CGPoint(x: a.x + t*dx, y: a.y + t*dy))
    }
}

struct AtlasLegend: View {
    let stars: [AtlasStar]
    let colors: [String: Color]
    var body: some View {
        let models = Array(Set(stars.map(\.model))).sorted()
        FlowLayout(spacing: 9) {
            ForEach(models, id: \.self) { model in
                HStack(spacing: 4) {
                    Circle().fill(colors[model] ?? .cyan).frame(width: 7, height: 7)
                    Text(Pricing.displayName(model)).font(.caption2).lineLimit(1)
                }.accessibilityElement(children: .combine)
            }
        }
    }
}
