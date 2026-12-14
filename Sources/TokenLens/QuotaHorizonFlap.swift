import SwiftUI

/// Only the horizon changes the trigger. New receipts and countdown ticks
/// leave the two leaves at rest.
struct QuotaHorizonFlap: View {
    let long: Bool
    let animated: Bool
    static let duration = 1.10

    var body: some View {
        Group {
            if animated {
                KeyframeAnimator(initialValue: CGFloat(1), trigger: long) { progress in
                    QuotaFlapFace(long: long, progress: progress)
                } keyframes: { _ in
                    KeyframeTrack(\CGFloat.self) {
                        MoveKeyframe(CGFloat.zero)
                        LinearKeyframe(1, duration: Self.duration)
                    }
                }
            } else {
                QuotaFlapFace(long: long, progress: 1)
            }
        }
        .fixedSize()
        .accessibilityHidden(true)
    }
}

struct QuotaFlapFace: View {
    let long: Bool
    let progress: CGFloat
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme

    // The second leaf releases a fraction later. Both land on the same
    // baseline, with a small, damped rebound inside the tile.
    static func phase(_ progress: CGFloat, trailing: Bool) -> CGFloat {
        min(1, max(0, (progress - (trailing ? 0.12 : 0)) / 0.88))
    }

    var body: some View {
        let dark = scheme == .dark
        let pixel = 1 / scale
        Canvas { context, size in
            let half = size.height / 2
            let width = (size.width - 1) / 2
            let tile = CGRect(x: 0, y: 0, width: width, height: size.height)
            let plate = Path(roundedRect: tile, cornerRadius: 3)
            let ink = Color.primary.opacity(dark ? 0.90 : 0.78)
            let paper = dark ? Color(white: 0.30) : Color(white: 0.87)
            for index in 0...1 {
                let t = Self.phase(progress, trailing: index == 1)
                let before = index == 1 ? tr("期") : long ? tr("短") : tr("长")
                let after = index == 1 ? tr("期") : long ? tr("长") : tr("短")
                var cell = context
                cell.translateBy(x: CGFloat(index) * (width + 1), y: 0)
                cell.clip(to: plate)
                cell.fill(plate, with: .color(.primary.opacity(dark ? 0.12 : 0.075)))
                let hinge = Path(CGRect(x: 0, y: half, width: width, height: pixel))
                cell.fill(hinge, with: .color(.black.opacity(dark ? 0.22 : 0.075)))

                func glyph(_ label: String) -> GraphicsContext.ResolvedText {
                    cell.resolve(Text(label).font(.system(size: 10.5, weight: .semibold)).foregroundColor(ink))
                }
                let center = CGPoint(x: width / 2, y: half)
                guard t > 0 && t < 1 else {
                    cell.draw(glyph(t == 0 ? before : after), at: center)
                    continue
                }
                let old = glyph(before), new = glyph(after)
                // Project each half about the common hinge. Only paint the
                // exposed part of the backing glyph to avoid doubled strokes.
                let rising = t < 0.4
                let angle = rising ? pow(t / 0.4, 1.6) : pow(max(0, (0.8 - t) / 0.4), 1.5)
                let rebound = t > 0.8 ? 0.045 * sin(.pi * (t - 0.8) / 0.2) : 0
                let height = max(0, cos(angle * .pi / 2) - rebound)
                let leaf = CGRect(x: 0, y: rising ? half * (1 - height) : half,
                                  width: width, height: half * height)
                var backing = cell
                backing.clip(to: Path(leaf), options: .inverse)
                for upper in [true, false] {
                    var panel = backing
                    panel.clip(to: Path(CGRect(x: 0, y: upper ? 0 : half, width: width, height: half)))
                    panel.draw(upper ? new : old, at: center)
                }
                guard leaf.height > pixel / 2 else { continue }
                var flap = cell
                flap.clip(to: Path(leaf))
                flap.fill(Path(leaf), with: .color(paper.opacity(1 - height)))
                flap.translateBy(x: 0, y: half)
                flap.scaleBy(x: 1, y: height)
                flap.draw(rising ? old : new, at: CGPoint(x: center.x, y: 0))
                let shade = (rising ? Color.black : .white).opacity(0.26 * (1 - height))
                cell.fill(Path(leaf), with: .linearGradient(Gradient(colors: [shade, .clear]),
                    startPoint: CGPoint(x: 0, y: rising ? leaf.minY : leaf.maxY), endPoint: center))
            }
        }
        .frame(width: 29, height: 16)
    }
}
