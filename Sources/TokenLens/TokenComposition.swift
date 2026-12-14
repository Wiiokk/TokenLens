import SwiftUI

/// Fractions start at twelve o'clock, clockwise. Keep tiny slices selectable in
/// the legend even when the adjacent arcs are closer than a screen pixel.
struct TokenCompositionScale {
    struct Sector: Identifiable {
        let kind: TokenKind
        let start: Double
        let end: Double
        var id: TokenKind { kind }
    }

    let sectors: [Sector]
    let largest: TokenKind?

    init(_ totals: Totals) {
        var offset = 0
        let total = Double(max(1, totals.total))
        sectors = TokenKind.allCases.compactMap { kind in
            let count = totals.value(kind)
            guard count > 0 else { return nil }
            defer { offset += count }
            return Sector(kind: kind, start: Double(offset) / total, end: Double(offset + count) / total)
        }
        largest = sectors.max { totals.value($0.kind) < totals.value($1.kind) }?.kind
    }

    func kind(at point: CGPoint, diameter: CGFloat, stroke: CGFloat) -> TokenKind? {
        let radius = diameter / 2
        let x = point.x - radius, y = point.y - radius
        guard abs(hypot(x, y) - (radius - stroke / 2)) <= stroke / 2 else { return nil }
        let angle = atan2(x, -y) / (2 * .pi)
        let fraction = angle < 0 ? angle + 1 : angle
        return sectors.first { fraction < $0.end }?.kind
    }
}

/// Hover is local to this card. No chart data or parent layout changes as the
/// pointer moves, and the same four amounts remain available without hovering.
struct TokenComposition: View {
    let totals: Totals
    @ViewState private var hovered: TokenKind?

    var body: some View {
        let scale = TokenCompositionScale(totals)
        GeometryReader { bounds in
            // Reserve four full Chinese characters as well as both number
            // columns. The ring absorbs changes in available width first.
            let compact = bounds.size.width < 260
            let diameter = min(110, max(76, bounds.size.width - (compact ? 156 : 178)))
            HStack(spacing: compact ? 8 : 12) {
                ring(scale, diameter: diameter)
                VStack(spacing: 4) {
                    ForEach(TokenKind.allCases) { kind in
                        entry(kind, compact: compact)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 110)
        .onHover { if !$0 { hovered = nil } }
    }

    private func percent(_ kind: TokenKind) -> String {
        let fraction = totals.share(kind)
        if fraction > 0 && fraction < 0.0001 { return "<0.01%" }
        return Fmt.percent(fraction, digits: fraction > 0 && fraction < 0.001 ? 2 : 1)
    }

    private func ring(_ scale: TokenCompositionScale, diameter: CGFloat) -> some View {
        let stroke = (diameter / 10).rounded()
        let radius = (diameter - stroke) / 2
        let gap = scale.sectors.count > 1 ? 1.5 / (2 * Double.pi * radius) : 0
        let focus = hovered ?? scale.largest
        return ZStack {
            if scale.largest == nil {
                Circle().strokeBorder(.quaternary, lineWidth: stroke)
            }
            ForEach(scale.sectors) { sector in
                let trim = min(gap / 2, (sector.end - sector.start) * 0.1)
                Circle()
                    .trim(from: sector.start + trim, to: sector.end - trim)
                    .stroke(sector.kind.color, lineWidth: stroke)
                    .frame(width: radius * 2, height: radius * 2)
                    .rotationEffect(.degrees(-90))
                    .opacity(hovered == nil || hovered == sector.kind ? 1 : 0.32)
            }
            if let focus, totals.total > 0 {
                VStack(spacing: 2) {
                    Text(percent(focus))
                        .font(.system(size: diameter > 90 ? 17 : 14, weight: .semibold, design: .rounded))
                        .monospacedDigit().minimumScaleFactor(0.72)
                    Text(focus.label).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                }
                .lineLimit(1).frame(width: diameter - 2 * stroke - 5)
            } else {
                Text("—").foregroundStyle(.secondary)
            }
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                let kind = scale.kind(at: point, diameter: diameter, stroke: stroke)
                if hovered != kind { hovered = kind }
            case .ended: hovered = nil
            }
        }
        .accessibilityHidden(true)
    }

    private func entry(_ kind: TokenKind, compact: Bool) -> some View {
        let count = totals.value(kind)
        return HStack(spacing: compact ? 3 : 5) {
            Swatch(color: kind.color, size: 6)
            Text(kind.label).font(.system(size: 11)).minimumScaleFactor(0.90)
                .frame(maxWidth: .infinity, alignment: .leading)
            RollingNumber(Fmt.tokens(count), value: Double(count))
                .font(.mono(compact ? 11 : 11.5, weight: .semibold)).minimumScaleFactor(0.76)
                .frame(width: compact ? 46 : 53, alignment: .trailing)
            RollingNumber(percent(kind), value: totals.share(kind))
                .font(.mono(10.5)).minimumScaleFactor(0.76).foregroundStyle(.secondary)
                .frame(width: compact ? 38 : 43, alignment: .trailing)
        }
        .lineLimit(1).monospacedDigit()
        .frame(height: 23)
        .background {
            if hovered == kind {
                RoundedRectangle(cornerRadius: 5).fill(kind.color.opacity(0.12)).padding(.horizontal, -4)
            }
        }
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hovered = kind }
            else if hovered == kind { hovered = nil }
        }
        .help(kind.note + " · " + Fmt.exact(count) + " Token")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.label)
        .accessibilityValue(Fmt.exact(count) + " Token，" + percent(kind))
    }
}
