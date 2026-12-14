import SwiftUI

struct LiveStatusLabel: View {
    let active: Bool
    var boosted = false

    var body: some View {
        Text(active ? "LIVE" : "IDLE")
            .font(.mono(9, weight: .bold))
            .foregroundStyle(boosted ? BoostStyle.tint.opacity(active ? 1 : 0.8)
                                     : (active ? StatusDot.labelColor : Color.secondary))
    }
}

/// A fixed-size status light. Activity and Boost select the color without a running animation.
struct StatusDot: View {
    let active: Bool
    var boosted = false
    static let liveWindow: TimeInterval = 120
    static let labelColor = Color(light: 0x087547, dark: 0x51D999)

    static func isLive(_ last: Date?, at date: Date) -> Bool {
        guard let last else { return false }
        return (0..<liveWindow).contains(date.timeIntervalSince(last))
    }

    static func refreshDates(last: Date?, presentedAt: Date) -> [Date] {
        guard let last else { return [presentedAt] }
        return [presentedAt] + [last, last.addingTimeInterval(liveWindow)].filter { $0 > presentedAt }
    }

    var body: some View {
        let tint = boosted ? BoostStyle.amber.opacity(active ? 1 : 0.7)
                           : (active ? Color(hex: 0x0CA30C) : Palette.other)
        Canvas { context, size in
            // Both circles share one center even on a 1× display with a seven-point core.
            let ring = CGRect(x: (size.width - 10) / 2, y: (size.height - 10) / 2, width: 10, height: 10)
            context.fill(Path(ellipseIn: ring), with: .color(tint.opacity(0.3)))
            context.fill(Path(ellipseIn: ring.insetBy(dx: 1.5, dy: 1.5)), with: .color(tint))
        }
        .frame(width: 16, height: 16)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
