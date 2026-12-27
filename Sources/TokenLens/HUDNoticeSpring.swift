import SwiftUI

/// A finite impulse made from two spring steps. Both steps start at zero
/// velocity. Their difference comes back to rest without a position jump.
/// The camera's lower edge stays straight at all times.
struct HUDNoticeSpring: Equatable {
    static let entryDuration: Double = 0.715
    static let exitDuration: Double = 0.81
    let ticket: UInt
    let returning: Bool
    var duration: TimeInterval { returning ? Self.exitDuration : Self.entryDuration }
    private static let spring = Spring(duration: 0.34, bounce: 0.24)

    // Absorb the bead before the last few frames, leaving time for the
    // receiver to settle. The close control is always the first to fold.
    static func stages(_ progress: CGFloat, returning: Bool) -> HUDPillGeometry.Stages {
        guard returning else { return .init(progress) }
        // Keep the release visible as the returning glass reaches its source.
        let t = min(1, max(0, (progress - 0.255) / 0.745))
        return .init(t < 0.69 ? t - 0.028 * sin(.pi * t / 0.69) : t)
    }

    func response(_ phase: CGFloat) -> CGFloat {
        guard phase > 0, phase < 1 else { return 0 }
        let seconds = phase * duration - (returning ? 0.375 : 0)
        func step(_ time: Double) -> Double {
            guard time > 0 else { return 0 }
            return Self.spring.value(fromValue: 0.0, toValue: 1.0, initialVelocity: 0.0, time: time)
        }
        let delta = step(seconds) - step(seconds - (returning ? 0.143 : 0.108))
        return max(0, delta) * (returning ? 1 : 0.84)
    }

    /// A physical cutout can only grow outward. The halo follows this same
    /// transform, so no detached patch, seam or restart of the spectrum.
    func cameraScale(_ phase: CGFloat, size: CGSize) -> CGSize {
        let amount = response(phase)
        return CGSize(width: 1 + 10 * amount / max(1, size.width),
                      height: 1 + 2.5 * amount / max(1, size.height))
    }
}

/// The glass responds beneath the content. Even at peak deflection, the
/// cursor, labels, session buttons and chart keep their original coordinates.
struct HUDSourceMaterial: View {
    let controller: EdgeHUDController
    let outline: HUDOutline
    let style: HUDChrome.Surface

    var body: some View {
        let receives = outline.pill ? controller.hover == nil : controller.hover != nil
        let active = controller.noticePhase.moving && receives
        let spring = controller.noticeSpring
        let anchor: UnitPoint = outline.pill ? .center : controller.edge == .bottom ? .bottom : .top
        HUDMaterial(outline: outline, style: style)
            .keyframeAnimator(initialValue: 0.0, trigger: spring.ticket) { background, phase in
                let value = active ? spring.response(phase) : 0
                background.scaleEffect(x: 1 - (outline.pill ? 0.024 : 0.009) * value,
                                       y: 1 - (outline.pill ? 0.064 : 0.006) * value,
                                       anchor: anchor)
            } keyframes: { _ in
                KeyframeTrack(\Double.self) {
                    MoveKeyframe(0.0)
                    LinearKeyframe(1.0, duration: spring.duration)
                }
            }
    }
}
