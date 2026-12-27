import SwiftUI

/// The presentation is one sheet of glass. Its far edge rounds into a capsule
/// while part of the near edge still shares the originating rail's tangent.
/// Winding in the rail's local space also works on bottom and side displays.
struct HUDLiquidContact {
    let path: Path
    let distance: CGFloat
    let halfAttachment: CGFloat

    init?(_ pose: HUDPillGeometry.Pose, edge: HUDPosition) {
        guard pose.attachment > 0, pose.alpha > 0 else { return nil }
        let body = pose.body
        let s = pose.source
        let gap: CGFloat
        switch edge {
        case .top, .notch: gap = body.minY - s.y
        case .bottom: gap = s.y - body.maxY
        case .left: gap = body.minX - s.x
        case .right: gap = s.x - body.maxX
        }
        distance = gap
        let grip = pose.attachment
        let half = (edge.vertical ? body.height : body.width) / 2
        let length = edge.vertical ? body.width : body.height
        let r = min(half, length / 2)
        // A freed lens is a capsule. At the attachment it is closer to an
        // ellipse, avoiding a flat bottom and two stiff triangular shoulders.
        let roundness = sin(.pi * 0.5 * grip)
        let rx = r + (half - r) * roundness
        let ry = r + (length / 2 - r) * roundness
        let flat = half - rx
        let shift = edge.vertical ? s.y - body.midY : s.x - body.midX
        let angle = 0.92 * grip
        let shoulder = flat + rx * sin(angle)
        let depth = gap + ry * (1 - cos(angle))
        let root = min(15.5, flat + rx * (edge.vertical ? 0.64 : 0.47)) * grip
        halfAttachment = root
        let lean = min(shoulder - root, max(root - shoulder, shift * grip))
        let tip = gap * (1 - grip)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            switch edge {
            case .top, .notch: return CGPoint(x: body.midX + x, y: s.y + y)
            case .bottom: return CGPoint(x: body.midX + x, y: s.y - y)
            case .left: return CGPoint(x: s.x + y, y: body.midY + x)
            case .right: return CGPoint(x: s.x - y, y: body.midY + x)
            }
        }
        // Ease both tangents into the oval. A subtle inward pull is limited
        // to the last few points of the stem, never a separate outline.
        let arc = 4 / 3 * tan((.pi / 2 - angle) / 4)
        let far = gap + length
        let kx = rx * 0.5522847498307936, ky = ry * 0.5522847498307936
        func tangent(_ side: CGFloat) -> (CGPoint, CGPoint) {
            let start = lean + side * root
            let run = max(0, shoulder - side * start)
            let depthRatio = max(0, depth - tip) / max(0.001, ry * sin(angle))
            let a = min(run * 0.69 / max(0.001, rx), depthRatio * 0.62)
            let pull = min(2.0, root * 0.16, gap * 0.32) * grip
            return (point(start - side * pull, tip + (depth - tip) * 0.36 * grip),
                    point(side * (shoulder - a * rx * cos(angle)), depth - a * ry * sin(angle)))
        }

        var p = Path()
        let right = tangent(1), left = tangent(-1)
        p.move(to: point(lean + root, tip))
        p.addCurve(to: point(shoulder, depth), control1: right.0, control2: right.1)
        p.addCurve(to: point(half, gap + ry),
                   control1: point(shoulder + arc * rx * cos(angle), depth + arc * ry * sin(angle)),
                   control2: point(half, gap + ry - arc * ry))
        p.addLine(to: point(half, far - ry))
        p.addCurve(to: point(flat, far), control1: point(half, far - ry + ky), control2: point(flat + kx, far))
        p.addLine(to: point(-flat, far))
        p.addCurve(to: point(-half, far - ry), control1: point(-flat - kx, far), control2: point(-half, far - ry + ky))
        p.addLine(to: point(-half, gap + ry))
        p.addCurve(to: point(-shoulder, depth),
                   control1: point(-half, gap + ry - arc * ry),
                   control2: point(-shoulder - arc * rx * cos(angle), depth + arc * ry * sin(angle)))
        p.addCurve(to: point(lean - root, tip), control1: left.1, control2: left.0)
        p.closeSubpath()
        path = p
    }
}
