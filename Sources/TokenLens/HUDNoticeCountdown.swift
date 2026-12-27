import AppKit
import SwiftUI

/// One monotonic deadline for the ring and the dismissal. Docking, hovering
/// or pausing the display must never give the same alert a new full interval.
struct HUDNoticeCountdown: Equatable {
    typealias Instant = ContinuousClock.Instant
    let seconds: Int
    private(set) var deadline: Instant?
    private var rest: Duration

    init(seconds: Int) {
        self.seconds = max(0, seconds)
        rest = .seconds(self.seconds)
    }

    func remaining(at now: Instant) -> Duration {
        max(.zero, deadline.map { now.duration(to: $0) } ?? rest)
    }

    func fraction(at now: Instant) -> Double {
        guard seconds > 0 else { return 0 }
        return min(1, remaining(at: now) / Duration.seconds(seconds))
    }

    mutating func pause(at now: Instant) {
        rest = remaining(at: now)
        deadline = nil
    }

    mutating func resume(at now: Instant) {
        if deadline == nil && seconds > 0 { deadline = now.advanced(by: rest) }
    }
}

/// Core Animation renders the arc without invalidating a SwiftUI tree each
/// frame. The diameter is constant even while its parent separates or returns.
struct HUDNoticeRing: NSViewRepresentable {
    let countdown: HUDNoticeCountdown
    let tint: Color

    final class RingView: NSView {
        private let progress = CAShapeLayer()
        private var timer: HUDNoticeCountdown?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override init(frame: CGRect) {
            super.init(frame: frame)
            wantsLayer = true
            progress.fillColor = nil
            progress.lineCap = .round
            progress.lineWidth = 2.65
            layer?.addSublayer(progress)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            progress.frame = bounds
            progress.contentsScale = window?.backingScaleFactor ?? 2
            let path = CGMutablePath()
            let center = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
            path.addArc(center: center, radius: max(0, min(center.x, center.y) - 1.65),
                        startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false)
            progress.path = path
            CATransaction.commit()
        }

        func update(_ clock: HUDNoticeCountdown, tint: NSColor) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            progress.strokeColor = tint.cgColor
            guard clock != timer else { return }
            timer = clock
            progress.removeAnimation(forKey: "remaining")
            let left = clock.fraction(at: .now)
            if clock.deadline != nil, left > 0 {
                let arc = CABasicAnimation(keyPath: "strokeEnd")
                arc.fromValue = left
                arc.toValue = 0
                arc.duration = left * Double(clock.seconds)
                arc.preferredFrameRateRange = .init(minimum: 5, maximum: 15, preferred: 10)
                arc.timingFunction = CAMediaTimingFunction(name: .linear)
                progress.strokeEnd = 0
                progress.add(arc, forKey: "remaining")
            } else {
                progress.strokeEnd = left
            }
        }
    }

    func makeNSView(context: Context) -> RingView { RingView(frame: .zero) }
    func updateNSView(_ view: RingView, context: Context) {
        view.update(countdown, tint: NSColor(tint))
    }
}
