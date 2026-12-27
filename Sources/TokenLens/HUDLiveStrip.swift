import SwiftUI

/// The one-second clock lives below the ledger boundary. It never wakes a
/// provider or reads a file. Pending Boost receipts are reconciled by ID.
struct HUDLiveStrip: View {
    let provider: HomeProvider
    let store: UsageStore
    let stats: HUDProviderStats?
    let loaded: Bool
    let compact: Bool
    let hideNames: Bool
    let motion: Bool
    var asOf: Date = .now
    var showsProgress = true
    var conserving = false
    var cadence = 1

    private var boost: BoostMonitor { store.boost }
    private var boosting: Bool { boost.enabled && (store.scope == .all || store.scope == provider.scope) }
    private var run: BoostCounter.Readout { boost.providerReadouts[provider] ?? .init() }
    private var tint: Color { boosting ? BoostStyle.tint : Palette.accent }
    private var last: HUDProviderStats.Latest? {
        if boosting, let item = run.latest, item.date >= (stats?.latest?.date ?? .distantPast) {
            return .init(date: item.date, model: item.model, tokens: item.tokens)
        }
        return stats?.latest
    }
    var body: some View {
        let last = last
        let boosted = boosting
        let slow = conserving || boost.conserving
        let accent = tint
        let corner = RoundedRectangle(cornerRadius: 19, style: .continuous)
        let pulse = stats?.pulse ?? Pulse()
        let day = Calendar.current.startOfDay(for: asOf)
        var tape = stats?.minute ?? HUDMinute()
        let projection = boosted ? tape.merge(boost.outstanding, for: provider, at: .now, since: day) : 0
        let reading = showsProgress && store.readMonitor.isShowingProgress
        let animate = motion && !slow && !reading
        return TimelineView(.periodic(from: .init(timeIntervalSince1970: 0), by: slow ? 5 : Double(max(1, cadence)))) { tick in
            // A receipt can arrive between ticks. A scheduled date before it
            // would incorrectly switch the LIVE label to IDLE for one frame.
            let now = max(tick.date, Date.now)
            let frame = tape.frame(at: now)
            let live = StatusDot.isLive(last?.date, at: now)
            let sameDay = Calendar.current.isDate(now, inSameDayAs: day)
            let sample = loaded && sameDay ? HUDTokenPickup.Sample(
                provider: provider, day: day, second: frame.second, confirmed: stats?.today.total ?? 0,
                pending: projection, tape: tape, boosting: boosted
            ) : nil
            VStack(spacing: compact ? 5 : 8) {
                GeometryReader { geo in
                    let width = geo.size.width
                    let gap = min(18, max(8, width * 0.032))
                    HStack(spacing: gap) {
                        pace(pulse, live: live)
                            .frame(width: min(154, width * 0.275), alignment: .leading)
                        if reading {
                            HUDReadProgressCard(store: store, hideNames: hideNames, compact: true)
                        } else {
                            HUDMinuteLine(frame: frame, tint: accent, ready: loaded || frame.requests > 0,
                                          animate: animate)
                            HUDPickupTotal(sample: sample, last: last, tint: accent, compact: compact,
                                           animate: animate)
                                .frame(width: min(206, width * 0.32))
                        }
                    }
                    .frame(width: width, height: geo.size.height)
                }.frame(height: compact ? 65 : 74)
                if !compact {
                    Divider().opacity(0.58)
                    HStack(spacing: 6) {
                        if let last {
                            Text(Pricing.displayName(last.model)).fontWeight(.medium).truncationMode(.middle)
                            Text(LiveStrip.ago(now.timeIntervalSince(last.date), precise: !slow))
                                .foregroundStyle(.secondary).layoutPriority(1)
                        } else {
                            Text(loaded ? tr("等待新请求") : tr("正在读取")).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if boosted, let started = boost.started {
                            if let project = boost.project {
                                Text(hideNames ? tr("项目") : project).foregroundStyle(.secondary)
                                    .truncationMode(.middle)
                            }
                            Image(systemName: "stopwatch").foregroundStyle(.secondary)
                            Text(Self.elapsed(since: started, now: now))
                                .help(tr("本次新增") + " · " + Fmt.exact(run.requests) + tr(" 次请求"))
                                .layoutPriority(1)
                        } else {
                            Text(live ? "LIVE" : "IDLE").fontWeight(.semibold).foregroundStyle(live ? accent : .secondary)
                        }
                        Divider().padding(.horizontal, 3)
                        Text(now, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                            .foregroundStyle(.secondary).layoutPriority(1)
                    }.frame(height: 15).font(.mono(10.5))
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: compact ? 86 : 128)
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.76)
        .background {
            corner.fill(.primary.opacity(0.025))
                .overlay(corner.fill(LinearGradient(colors: [accent.opacity(0.13), accent.opacity(0.025), .clear],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing)))
                .overlay(corner.strokeBorder(accent.opacity(0.16), lineWidth: 0.75))
        }
        .environment(\.motionDisabled, !animate)
    }

    private func pace(_ pulse: Pulse, live: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 6) {
            HStack(spacing: 4) {
                Circle().fill(live ? tint : Color.secondary.opacity(0.5)).frame(width: 6, height: 6)
                    .padding(3).background(tint.opacity(live ? 0.15 : 0), in: Circle())
                Text(tr("速率 · 15 分钟均值")).foregroundStyle(.secondary)
            }.font(.system(size: 11, weight: .medium)).frame(height: 15)
            HStack(alignment: .center, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(loaded ? Fmt.tokens(pulse.ratePerMinute) : "—")
                        .font(.system(size: compact ? 19 : 21, weight: .semibold, design: .rounded))
                        .minimumScaleFactor(0.65)
                    Text("/min").font(.mono(11, weight: .medium)).foregroundStyle(.secondary)
                }
                if loaded {
                    RateDirectionMark(sample: .init(direction: pulse.rateDirection, rate: pulse.ratePerMinute))
                }
            }.frame(height: compact ? 25 : 29)
            HStack(spacing: 4) {
                if boosting {
                    Image(systemName: "bolt.fill").foregroundStyle(tint)
                    Text("Boost").foregroundStyle(tint)
                    Text("+" + Fmt.tokens(run.tokens)).fontWeight(.semibold)
                } else {
                    Text(tr("近 1 小时")).foregroundStyle(.secondary)
                    Text(loaded ? Fmt.exact(pulse.requestsLastHour) + tr(" 次请求") : "—")
                }
            }.font(.mono(10.5)).frame(height: 15)
        }
    }

    static func elapsed(since: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(since)))
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}

/// The flight animates a display copy. On impact, swap the two preformatted
/// values exactly once. No synthetic intermediate counts or per-frame sums.
private struct HUDPickupTotal: View {
    let sample: HUDTokenPickup.Sample?
    let last: HUDProviderStats.Latest?
    let tint: Color
    let compact: Bool
    let animate: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewState private var pickup = HUDTokenPickup()
    @ViewState private var pending: HUDTokenPickup.Sample?
    @ViewState private var deadline: ContinuousClock.Instant?
    @ViewState private var lastLaunch: ContinuousClock.Instant?

    var body: some View {
        let active = animate && !reduced
        let total = sample == nil ? nil : (pickup.current?.total ?? sample?.total)
        let gain = active && total != nil ? pickup.gain : 0
        let current = total.map(Fmt.exact) ?? "—"
        let previous = gain > 0 ? Fmt.exact((total ?? 0) - gain) : current
        let addition = gain > 0 ? "+" + Fmt.exact(gain) : ""
        let caption = last.map { tr("最近请求") + "  +" + Fmt.tokens($0.tokens) } ?? tr("等待新请求")
        let pitch: CGFloat = compact ? 22 : 26
        return VStack(alignment: .trailing, spacing: compact ? 3 : 6) {
            Text(tr("今日 Token"))
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).frame(height: 15)
            KeyframeAnimator(initialValue: CGFloat(1), trigger: pickup.sequence) { phase in
                let p = gain == 0 ? 1 : phase
                let travel = min(1, max(0, (p - 0.19) / 0.31))
                let impact = min(1, max(0, (p - 0.5) / 0.5))
                let rebound = sin(impact * .pi * 2.45) * pow(1 - impact, 2)
                VStack(alignment: .trailing, spacing: compact ? 3 : 6) {
                    Text(verbatim: p < 0.50 ? previous : current)
                        .font(.system(size: compact ? 19 : 22, weight: .semibold, design: .rounded))
                        .minimumScaleFactor(0.57)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .frame(height: compact ? 25 : 29)
                        .contentTransition(.identity)
                        .scaleEffect(x: 1 + 0.052 * rebound, y: 1 + 0.13 * rebound, anchor: .trailing)
                        .offset(y: -1.65 * rebound)
                        .overlay(alignment: .trailing) {
                            if impact > 0, impact < 1 {
                                HUDPickupSparks(phase: impact, tint: tint).allowsHitTesting(false)
                            }
                        }
                    Text(verbatim: caption)
                        .font(.mono(10.5)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .frame(height: 15)
                        .opacity(min(1, max(0, (p - 0.67) * 3.6)))
                        .overlay(alignment: .trailing) {
                            if p < 0.54 {
                                Text(verbatim: addition)
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(tint)
                                    .scaleEffect(1.02 - 0.42 * pow(travel, 3), anchor: .trailing)
                                    .offset(x: -6 - 7 * sin(travel * .pi),
                                            y: 3 * max(0, 1 - p * 8) - pow(travel, 2) * pitch)
                                    .opacity(min(1, p * 10) * min(1, (0.54 - p) * 13))
                            }
                        }
                }
            } keyframes: { _ in
                KeyframeTrack(\CGFloat.self) {
                    MoveKeyframe(CGFloat.zero)
                    LinearKeyframe(CGFloat(1), duration: 0.80)
                }
            }
        }
        .onChange(of: sample?.key, initial: true) { enqueue(sample, animated: active) }
        .onChange(of: active) { enqueue(sample, animated: false) }
        .task(id: deadline) {
            guard let deadline else { return }
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard !Task.isCancelled, self.deadline == deadline, let pending else { return }
            let previous = pickup.sequence
            pickup.update(pending, animated: active)
            if pickup.sequence != previous { lastLaunch = .now }
            self.pending = nil
            self.deadline = nil
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("今日 Token"))
        .accessibilityValue(current + " · " + caption)
        .help(tr("今日 Token") + " · " + current + "\n" + (last.map { tr("最近请求") + "  +" + Fmt.exact($0.tokens) } ?? caption))
    }

    // Group near-simultaneous requests. Further writes update the pending
    // sample without moving its deadline, so a busy feed cannot starve it.
    private func enqueue(_ value: HUDTokenPickup.Sample?, animated: Bool) {
        guard animated, let old = pickup.current, let value, old.sameCounter(as: value),
              value.total > old.total else {
            pending = nil
            deadline = nil
            pickup.update(value, animated: animated)
            return
        }
        pending = value
        guard deadline == nil else { return }
        let gather = ContinuousClock.now.advanced(by: .milliseconds(85))
        deadline = max(gather, lastLaunch?.advanced(by: .milliseconds(845)) ?? gather)
    }
}

private struct HUDPickupSparks: View {
    let phase: CGFloat
    let tint: Color

    var body: some View {
        Canvas { context, size in
            let f = 1 - pow(1 - phase, 3)
            let origin = CGPoint(x: size.width - 17, y: size.height * 0.64)
            let glow = CGRect(x: origin.x - 33, y: origin.y - 18, width: 53, height: 34)
            context.fill(Path(ellipseIn: glow),
                         with: .radialGradient(.init(colors: [tint.opacity(0.24 * (1 - phase)), tint.opacity(0)]),
                                               center: origin, startRadius: 0, endRadius: 16))
            for (dx, dy) in [(15.0, -14.0), (-14.0, -18.0), (-30.0, 12.0), (9.0, 15.0)] {
                var ray = Path()
                let a = 0.45 + f * 0.6
                let b = a + 0.32 * (1 - f)
                ray.move(to: CGPoint(x: origin.x + a * dx, y: origin.y + a * dy))
                ray.addLine(to: CGPoint(x: origin.x + b * dx, y: origin.y + b * dy))
                context.stroke(ray, with: .color(tint.opacity(1 - phase)),
                               style: .init(lineWidth: 1.8 * (1 - phase), lineCap: .round))
            }
        }
        .frame(width: 64, height: 46)
    }
}

/// One point per second. Flat spans are real silence, not interpolated usage.
/// A moving window can roll off a large receipt, so transition both the
/// horizontal position and the scale of the remaining receipts together.
private struct HUDMinuteLine: View {
    let frame: HUDMinute.Frame
    let tint: Color
    let ready: Bool
    let animate: Bool
    @ViewState private var cursor: Int?
    @ViewState private var before: [Int] = []
    @ViewState private var transition: UInt = 0
    @ViewState private var slides = false

    private var selected: Int? {
        guard let cursor, (0..<60).contains(frame.second - cursor) else { return nil }
        return cursor + 59 - frame.second
    }

    var body: some View {
        let values = frame.cumulative
        let selected = selected
        let amount = ready ? "+" + Fmt.tokens(frame.tokens) : "—"
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                if let selected {
                    let stamp = Date(timeIntervalSince1970: Double(frame.second - 59 + selected))
                    Text(stamp, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                    Spacer(minLength: 0)
                    Text("+" + Fmt.exact(frame.samples[selected].tokens)).foregroundStyle(tint)
                } else {
                    Text(tr("近 60 秒累计")).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(amount).foregroundStyle(tint).fontWeight(.semibold)
                }
            }.font(.mono(10.5)).frame(height: 15)
            GeometryReader { geo in
                KeyframeAnimator(initialValue: CGFloat(1), trigger: transition) { t in
                    HUDMinuteTrace(values: values, before: before, slides: slides, phase: selected != nil || !animate ? 1 : t,
                                   selected: selected, tint: tint)
                } keyframes: { _ in
                    KeyframeTrack(\CGFloat.self) {
                        MoveKeyframe(CGFloat.zero)
                        CubicKeyframe(CGFloat(1), duration: 0.27, startVelocity: 4.7, endVelocity: 0)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase {
                        let step = max(1, geo.size.width - 8) / 60
                        let stamp = frame.second - 59 + min(59, max(0, Int((point.x - 4) / step)))
                        if cursor != stamp { cursor = stamp }
                    } else { cursor = nil }
                }
                .onChange(of: frame) { old, next in
                    guard animate, (0...1).contains(next.second - old.second), selected == nil,
                          old.tokens > 0 || next.tokens > 0 else { return }
                    slides = old.second != next.second
                    before = old.cumulative
                    transition &+= 1
                }
            }
            HStack(spacing: 3) {
                Text("−60s")
                Spacer(minLength: 0)
                Text(ready ? Fmt.exact(selected.map { frame.samples[$0].requests } ?? frame.requests) + tr(" 次请求")
                           : tr("正在读取"))
                Spacer(minLength: 0)
                Text(tr("现在"))
            }.font(.mono(9.5)).foregroundStyle(.secondary).frame(height: 15)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("近 60 秒累计"))
        .accessibilityValue(ready ? Fmt.exact(frame.tokens) + " Token · " + Fmt.exact(frame.requests) + tr(" 次请求") : tr("正在读取"))
        .help(tr("折线从 60 秒前开始累加，水平段表示没有新增。悬停可查看该秒实际记录的用量。"))
    }
}

private struct HUDMinuteTrace: View {
    let values: [Int]
    let before: [Int]
    let slides: Bool
    let phase: CGFloat
    let selected: Int?
    let tint: Color

    var body: some View {
        Canvas { context, size in
            let bottom = size.height - 4
            let right = size.width - 4
            let step = (right - 4) / 60
            let t = before.count == values.count ? phase : 1
            let empty = values.last == 0 && (t == 1 || before.last == 0)
            let oldSum = CGFloat(max(1, before.last ?? 1))
            let sum = CGFloat(max(1, values.last ?? 1))
            func height(_ index: Int) -> CGFloat {
                let f = CGFloat(values[index]) / sum
                guard t < 1 else { return f }
                return f * t + CGFloat(before[slides ? min(60, index + 1) : index]) / oldSum * (1 - t)
            }
            func point(_ i: Int) -> CGPoint {
                CGPoint(x: min(right, 4 + (CGFloat(i) + (slides ? 1 - t : 0)) * step),
                        y: bottom - height(i) * (bottom - 4))
            }
            var baseline = Path()
            baseline.move(to: CGPoint(x: 4, y: bottom))
            baseline.addLine(to: CGPoint(x: right, y: bottom))
            context.stroke(baseline, with: .color(.secondary.opacity(empty ? 0.48 : 0.22)),
                           style: .init(lineWidth: 1, dash: [2, 3]))
            var path = Path()
            path.move(to: CGPoint(x: 4, y: bottom))
            if !empty {
                for i in values.indices { path.addLine(to: point(i)) }
                var fill = path
                fill.addLine(to: CGPoint(x: right, y: bottom))
                fill.closeSubpath()
                context.fill(fill, with: .linearGradient(.init(colors: [tint.opacity(0.25), tint.opacity(0.025)]),
                                                         startPoint: .zero, endPoint: CGPoint(x: 0, y: bottom)))
                context.stroke(path, with: .color(tint), style: .init(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
            }
            let p = point(selected.map { $0 + 1 } ?? 60)
            if selected != nil {
                context.fill(Path(CGRect(x: p.x - 0.5, y: 0, width: 1, height: size.height)), with: .color(tint.opacity(0.46)))
            }
            if !empty || selected != nil {
                context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(tint.opacity(0.21)))
                context.fill(Path(ellipseIn: CGRect(x: p.x - 2.4, y: p.y - 2.4, width: 4.8, height: 4.8)), with: .color(tint))
            }
        }
    }
}
