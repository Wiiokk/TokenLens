import AppKit
import SwiftUI

enum HUDNoticePhase {
    case parked, awaitingGlow, entering, visible, retreating
    var moving: Bool { self == .entering || self == .retreating }
}

/// The small gap is part of the non-interactive flight only. The visible
/// button uses exactly the same screen rect before and after landing.
enum HUDPillGeometry {
    static let height: CGFloat = 38
    // Include the independent close circle. Keep short names compact, but
    // leave room for ~18 CJK characters or a typical repository + branch.
    static let minimumWidth: CGFloat = 196
    static let maximumWidth: CGFloat = 420
    static let gap: CGFloat = 14
    static let closeDiameter: CGFloat = 30
    static let tail: CGFloat = closeDiameter + 7

    /// One reversible sequence. First the entire pill forms and lands.
    /// Only then may a smaller circle pull away from its right cap.
    struct Stages {
        let pill: CGFloat
        let split: CGFloat
        let glyph: CGFloat
        init(_ progress: CGFloat) {
            func ease(_ t: CGFloat) -> CGFloat {
                let s = min(1, max(0, t))
                return s * s * (3 - 2 * s)
            }
            pill = max(0, min(1, progress / 0.69))
            split = ease((progress - 0.715) / 0.285)
            glyph = ease((progress - 0.82) / 0.15)
        }
    }
    static let reserve: CGFloat = height + gap + 6
    // Launch on the source centreline. Correct for display edge clamping
    // and half-point rounding of the target frame, including side docks.
    static func lead(edge: HUDPosition, rail: CGRect, target: CGRect) -> CGFloat {
        edge.vertical ? rail.midY - target.midY : target.midX - rail.midX
    }

    static func frame(edge: HUDPosition, rail: CGRect, visible: CGRect, width: CGFloat, flying: Bool) -> CGRect {
        let space = max(1, edge.vertical ? visible.width - rail.width - gap - 12 : visible.width - 16)
        let w = min(width, space)
        let h = min(height, visible.height)
        var origin = CGPoint(x: (rail.midX - w / 2).rounded(), y: (rail.midY - h / 2).rounded())
        switch edge {
        case .top, .notch: origin.y = rail.minY - gap - h
        case .bottom: origin.y = rail.maxY + gap
        case .right: origin.x = rail.minX - gap - w
        case .left: origin.x = rail.maxX + gap
        }
        origin.x = max(visible.minX, min(origin.x, visible.maxX - w))
        origin.y = max(visible.minY, min(origin.y, visible.maxY - h))
        let target = CGRect(origin: origin, size: CGSize(width: w, height: h))
        guard flying else { return target }
        // AppKit has its origin at the bottom. Allow the bead to touch the
        // actual edge of the rail, even when the menu bar is auto-hidden.
        switch edge {
        case .top, .notch: return target.union(CGPoint(x: target.midX, y: rail.minY).rect)
        case .bottom: return target.union(CGPoint(x: target.midX, y: rail.maxY).rect)
        case .right: return target.union(CGPoint(x: rail.minX, y: target.midY).rect)
        case .left: return target.union(CGPoint(x: rail.maxX, y: target.midY).rect)
        }
    }

    /// Use one silhouette until the small control clears the pill. Two
    /// overlapping glass fills would briefly cover the trailing action.
    static func separatedOutline(body: CGRect, closeX: CGFloat, radius: CGFloat) -> Path {
        var result = Path(roundedRect: body, cornerRadius: min(body.width, body.height) / 2)
        guard closeX + radius > body.maxX else { return result }
        let bounds = CGRect(x: closeX - radius, y: body.midY - radius, width: radius * 2, height: radius * 2)
        if bounds.minX < body.maxX {
            return result.union(Path(ellipseIn: bounds))
        }
        result.addEllipse(in: bounds)
        return result
    }

    struct Pose {
        let source: CGPoint
        let bead: CGRect
        let body: CGRect
        let attachment: CGFloat
        let ink: CGFloat
        let alpha: CGFloat

        init(progress: CGFloat, edge: HUDPosition, canvas: CGSize, width: CGFloat, lead: CGFloat,
             magnetic: Bool = true) {
            let t = min(1, max(0, progress))
            func smooth(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
                let s = min(1, max(0, (t - a) / (b - a)))
                return s * s * (3 - 2 * s)
            }
            // A single compact oval opens outwards from the edge. Its far
            // side moves first. It is already widening before the near side
            // releases. The geometry and material remain identical on return.
            let start = smooth(0, 0.28)
            let bloom = smooth(0.125, 0.874)
            let travel = smooth(0, 0.61)
            let lift = 1.9 * sin(.pi * smooth(0.23, 0.75))
            let w = (15 + 16 * start) * (1 - bloom) + width * bloom
            let h = min(canvas.height, 6 + (height - 6) * smooth(0, 0.60) + (edge.vertical ? 0 : lift))
            let x = canvas.width / 2, y = canvas.height / 2
            // Carry the glass towards the wider reading surface. The top
            // point stays attached a little longer than the moving centre.
            let sweep = edge.vertical || !magnetic ? 0 : min(12, width * 0.049) * sin(.pi * smooth(0.04, 0.68))
            let drift = -lead * (1 - travel) - sweep
            let center: CGPoint
            if edge.vertical {
                let fromLeft = edge == .left
                let d = max(0, canvas.width - width) * travel + w / 2
                source = CGPoint(x: fromLeft ? 0 : canvas.width, y: y - lead)
                center = CGPoint(x: fromLeft ? d : canvas.width - d, y: y + drift)
            } else {
                let top = edge != .bottom
                let gap = max(0, min((canvas.height - height) * travel, canvas.height - h))
                let d = gap + h / 2
                source = CGPoint(x: x - lead, y: top ? 0 : canvas.height)
                center = CGPoint(x: x + drift, y: top ? d : canvas.height - d)
            }
            bead = CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
            let tail = min(HUDPillGeometry.tail, width * 0.25) * bloom
            let shift = edge == .right ? tail * (1 - smooth(0.56, 0.936)) : 0
            body = CGRect(x: bead.minX + shift, y: bead.minY, width: max(1, w - tail), height: h)
            attachment = magnetic ? 1 - smooth(0.304, 0.559) : 0
            ink = smooth(0.667, 0.925)
            alpha = smooth(0, 0.191)
        }

    }
}

private extension CGPoint {
    var rect: CGRect { CGRect(origin: self, size: .zero) }
}

extension HUDNotice {
    var tint: Color {
        switch kind {
        case .completion: .blue
        case .waiting: .orange
        case .issue: .red
        case .lowQuota: .orange
        }
    }
    func shortTitle(hideNames: Bool) -> String {
        if kind != .lowQuota && hideNames { return provider.label }
        return project.isEmpty ? provider.label : project
    }

    /// Avoid laying out a multi-kilobyte path on every animation frame.
    /// Swift's Character slicing keeps composed accents and emoji together.
    func compactTitle(hideNames: Bool) -> String {
        let name = shortTitle(hideNames: hideNames)
        let bounded = name.prefix(81).count > 80 ? String(name.prefix(39)) + "…" + name.suffix(40) : name
        return bounded.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @MainActor func pillWidth(hideNames: Bool) -> CGFloat {
        let title = compactTitle(hideNames: hideNames)
        let status = (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)])
        let name = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)])
        // Measure once at layout, using the same fonts and actual privacy-
        // filtered title that will land in the pill. Reserve the close circle
        // and optional jump action from the start so neither shifts the text.
        let room = HUDPillGeometry.tail + 85 + (destination?.codexURL != nil ? 26 : 0)
        let fit = ceil((room + status.width + name.width) / 2) * 2
        return min(HUDPillGeometry.maximumWidth, max(HUDPillGeometry.minimumWidth, fit))
    }
}

/// Animate one contour throughout. In particular the logo, text and click
/// targets don't scale from a tiny raster or get laid out at bead width.
private struct HUDPillFlight: ViewModifier, Animatable {
    var progress: CGFloat
    let edge: HUDPosition
    let width: CGFloat
    let lead: CGFloat
    let magnetic: Bool
    @Environment(\.colorScheme) private var scheme
    // Color belongs to the event's status dot, never to the glass itself.
    private var ringColor: Color { scheme == .light ? Color(white: 0.13) : Color(white: 0.98) }
    let surface: HUDChrome.Surface
    let clock: HUDNoticeCountdown
    let returning: Bool
    let dismiss: () -> Void

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            let stage = HUDNoticeSpring.stages(progress, returning: returning)
            let pose = HUDPillGeometry.Pose(progress: stage.pill, edge: edge, canvas: proxy.size, width: width,
                                           lead: lead, magnetic: magnetic)
            let link = magnetic ? HUDLiquidContact(pose, edge: edge) : nil
            let reserved = min(HUDPillGeometry.tail, width * 0.25)
            let bodyWidth = max(1, width - reserved)
            let diameter = HUDPillGeometry.closeDiameter
            // Hold the main capsule still after it lands. The split changes
            // neither the text width nor the position of the main action.
            let spot = pose.body
            let separation = stage.split
            let closeX = spot.maxX - diameter / 2 + reserved * separation
            let closeScale = 0.58 + 0.42 * separation + 0.06 * sin(.pi * separation)
            let shape = link?.path ?? HUDPillGeometry.separatedOutline(
                body: spot, closeX: closeX, radius: 0.5 * diameter * closeScale)
            ZStack(alignment: .topLeading) {
                HUDMaterial(outline: shape, style: surface)
                    .overlay(shape.stroke(.primary.opacity(0.073 * pose.ink), lineWidth: 0.8))
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .allowsHitTesting(false)
                if separation > 0 {
                    Button(action: dismiss) {
                        ZStack {
                            if clock.seconds > 0 {
                                Circle().strokeBorder(scheme == .light ? .white.opacity(0.85) : .black.opacity(0.52), lineWidth: 3.3)
                                Circle().inset(by: 0.34).strokeBorder(ringColor.opacity(0.17), lineWidth: 2.65)
                                HUDNoticeRing(countdown: clock, tint: ringColor)
                                    .frame(width: diameter, height: diameter)
                                    .opacity(stage.glyph).allowsHitTesting(false)
                            } else {
                                Circle().strokeBorder(.primary.opacity(0.18), lineWidth: 1)
                            }
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.primary)
                                .opacity(stage.glyph)
                        }
                        .frame(width: diameter, height: diameter)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("关闭")).help(tr("关闭"))
                    .scaleEffect(closeScale)
                    .opacity(min(1, max(0, (separation - 0.36) / 0.59)))
                    .position(x: closeX, y: spot.midY)
                }
                // The content never lays out in a tiny frame. It follows the
                // growing lens only in the last part of the presentation.
                content
                    .frame(width: bodyWidth, height: HUDPillGeometry.height)
                    .scaleEffect(min(spot.width / bodyWidth, 0.935 + 0.065 * pose.ink))
                    .offset(y: (edge == .bottom ? 1 : -1) * 3 * (1 - pose.ink))
                    .opacity(pose.ink)
                    .frame(width: spot.width, height: spot.height)
                    .clipShape(Capsule())
                    .position(x: spot.midX, y: spot.midY)
            }
            .opacity(pose.alpha)
        }
    }
}

struct HUDNotification: View {
    let controller: EdgeHUDController
    let store: UsageStore
    @ViewState private var progress: CGFloat = 0
    var body: some View {
        if let notice = controller.notice {
            let title = notice.shortTitle(hideNames: controller.options.hideNames)
            let name = notice.compactTitle(hideNames: controller.options.hideNames)
            let settled = controller.noticePhase == .visible
            HStack(spacing: 4) {
                Button {
                    if notice.destination == nil { controller.dismissNotice(notice.id) }
                    controller.activate(notice.provider, destination: notice.destination)
                } label: {
                    HStack(spacing: 8) {
                        HUDMark(provider: notice.provider, size: 23)
                        HStack(spacing: 4) {
                            Circle().fill(notice.tint).frame(width: 5, height: 5)
                            Text(notice.label).font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.primary).layoutPriority(1)
                        Text(verbatim: name).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary).truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel([notice.provider.label, notice.label, title].joined(separator: " · "))
                .help([notice.destination == nil ? tr("控制台") : tr("会话详情"),
                       title, notice.date.formatted(date: .omitted, time: .shortened)].joined(separator: " · "))
                if let destination = notice.destination {
                    CodexThreadButton(destination: destination, compact: true, pill: true)
                }
            }
            .lineLimit(1).buttonStyle(.plain)
            .padding(.horizontal, 8)
            .contentShape(Capsule())
            .modifier(HUDPillFlight(progress: settled ? 1 : progress, edge: controller.noticeEdge,
                                    width: controller.noticeWidth, lead: controller.noticeLead,
                                    magnetic: controller.options.interaction.attachDrop, surface: controller.options.chrome.surface,
                                    clock: controller.noticeCountdown,
                                    returning: controller.noticePhase == .retreating,
                                    dismiss: { controller.dismissNotice(notice.id) }))
            // One hit region includes the gap to the independent close button.
            .contentShape(Rectangle())
            .onHover { if settled { controller.holdNotice($0) } }
            .allowsHitTesting(settled)
            .accessibilityHidden(!settled)
            .preferredColorScheme(store.settings.theme.scheme)
            .task(id: controller.noticeTicket) {
                let ticket = controller.noticeTicket
                let phase = controller.noticePhase
                if phase == .visible { progress = 1 }
                guard phase.moving else { return }
                let opening = phase == .entering
                if opening {
                    // Commit a completely transparent first frame before
                    // changing the animatable value in a new NSHostingView.
                    do { try await Task.sleep(for: .milliseconds(17)) } catch { return }
                }
                guard !Task.isCancelled, ticket == controller.noticeTicket else { return }
                controller.respondToNotice(ticket)
                let duration = opening ? HUDNoticeSpring.entryDuration : HUDNoticeSpring.exitDuration
                withAnimation(.linear(duration: duration), completionCriteria: .removed) {
                    progress = opening ? 1 : 0
                } completion: {
                    Task { @MainActor in controller.completeNoticeTransition(ticket) }
                }
            }
        }
    }
}
