import Foundation

/// Split the two time scales only within a single, usable pair of quotas.
/// Rotation remains available to accounts that only expose one window.
enum QuotaPacePlacement: Equatable, Sendable {
    case rotating, shortOnly, longOnly

    static func codex(_ window: CodexQuota.Window, among windows: [CodexQuota.Window], at now: Date) -> Self {
        guard let minutes = window.minutes, minutes == 300 || minutes == 10_080 else { return .rotating }
        func active(_ candidate: CodexQuota.Window) -> Bool {
            candidate.remainingPercent > 0 && (candidate.resetsAt ?? .distantPast) > now
        }
        let other = minutes == 300 ? 10_080 : 300
        guard active(window), windows.contains(where: { $0.minutes == other && active($0) }) else { return .rotating }
        return minutes == 300 ? .shortOnly : .longOnly
    }
}

/// Activation and expiration use the observation clock. Only the time spent
/// presenting a comparison uses the monotonic clock, independent of refreshes.
struct QuotaPaceRotation {
    typealias Instant = ContinuousClock.Instant
    static let dwell: Duration = .seconds(60)
    static let scanInterval: Duration = .seconds(30)

    struct Input: Equatable {
        let fallback: QuotaPaceComparison?
        let horizons: QuotaPaceHorizons?
        let boosted: Bool
        var placement: QuotaPacePlacement = .rotating
        var motion = true

        func eligible(at now: Date) -> QuotaPaceHorizons {
            func ready(_ value: QuotaPaceComparison?) -> QuotaPaceComparison? {
                QuotaPaceRotation.eligible(value, now: now, boosted: boosted)
            }
            guard let horizons else { return .init(short: ready(fallback)) }
            var short = ready(horizons.short)
            var long = ready(horizons.long)
            if short == nil, long == nil, let sample = ready(fallback) {
                if sample.period <= 150 { short = sample } else { long = sample }
            }
            // A missing long history must never be replaced by a second short graph.
            if placement == .shortOnly { return .init(short: short) }
            if placement == .longOnly { return .init(long: long) }
            // Don't alternate units, duplicate a scale or let a partial Boost
            // preview displace an established trend.
            if short?.direction == nil, long?.direction != nil { short = nil }
            if let short, let other = long, other.direction == nil || short.unit != other.unit || short.period >= other.period {
                long = nil
            }
            return .init(short: short, long: long)
        }
    }

    /// A partial Boost preview is useful, but its bars do not imply a reliable trend.
    static func eligible(_ sample: QuotaPaceComparison?, now: Date, boosted: Bool) -> QuotaPaceComparison? {
        guard let sample, sample.current(at: now) else { return nil }
        guard boosted || (sample.direction != nil && sample.period >= 30 && sample.unobservedBins == 0) else { return nil }
        return sample
    }

    private var latest = QuotaPaceHorizons()
    private var phaseStart: Instant?
    private var frameAt: Instant?
    private var expiry: Instant?
    private var motion = false
    private(set) var scanNumber = 0
    private(set) var scanOrigin: QuotaPaceComparison?
    private(set) var placement: QuotaPacePlacement = .rotating
    private(set) var switchAt: Instant?
    private(set) var showingLong = false
    private(set) var started = false
    private(set) var boosted = false
    private(set) var displayed = QuotaPaceHorizons()
    var active: QuotaPaceComparison? { showingLong ? displayed.long : displayed.short }

    /// A supported frame may live up to its replacement slot. Fresh matching
    /// observations extend the display only, never the forecast or its timestamp.
    private func supportedUntil(_ current: QuotaPaceComparison?, by incoming: QuotaPaceComparison?) -> Date? {
        guard let current else { return nil }
        guard let incoming, incoming.unit == current.unit, incoming.period == current.period,
              incoming.observed > current.observed, incoming.direction != nil else { return current.validUntil }
        return incoming.validUntil
    }

    func snapshot(at now: Date) -> QuotaPaceComparison? {
        let waiting = showingLong ? latest.long : latest.short
        guard let active, active.observed <= now,
              let end = supportedUntil(active, by: waiting), end > now else { return nil }
        return active
    }

    // With no pending change there is no wakeup just to replay a highlight.
    var deadline: Instant? {
        [latest == displayed ? nil : frameAt, switchAt, expiry].compactMap { $0 }.min()
    }

    mutating func receive(_ input: Input, now: Date, at tick: Instant) {
        if input.boosted != boosted || placement != input.placement {
            self = Self()
        }
        started = true
        motion = input.motion
        boosted = input.boosted
        placement = input.placement
        latest = input.eligible(at: now)
        reconcile(now: now, at: tick)
    }

    mutating func flush(now: Date, at tick: Instant) {
        if latest.short?.current(at: now) != true { latest.short = nil }
        if latest.long?.current(at: now) != true { latest.long = nil }
        reconcile(now: now, at: tick)
    }

    // One publication commits both horizons, the active badge and the sweep.
    // Neither a late timer nor a second receipt at the boundary starts a replay.
    private mutating func reconcile(now: Date, at tick: Instant) {
        let old = active
        let wasLong = showingLong
        // No timer is armed for an empty slot. If the first fresh sample
        // arrives just before a flip, merge it into that flip instead of
        // starting a sweep that cannot finish.
        if let boundary = frameAt, let flip = switchAt, tick >= boundary,
           tick < flip, flip - tick < .seconds(2) { frameAt = flip }
        let due = frameAt.map { tick >= $0 } ?? true
        let flipDue = switchAt.map { tick >= $0 } ?? false
        func frame(_ current: QuotaPaceComparison?, _ incoming: QuotaPaceComparison?) -> QuotaPaceComparison? {
            guard !due, !flipDue, incoming != nil, let end = supportedUntil(current, by: incoming),
                  end > now else { return incoming }
            return current
        }
        displayed = .init(short: frame(displayed.short, latest.short), long: frame(displayed.long, latest.long))
        selectHorizon(at: tick)
        let changedHorizon = wasLong != showingLong
        if changedHorizon {
            // A disappearing scale or a flip must use the newest visible reading.
            displayed = latest
            selectHorizon(at: tick)
        }

        guard let current = active else {
            frameAt = nil
            expiry = nil
            scanOrigin = nil
            return
        }
        if due || changedHorizon {
            let anchor = frameAt.flatMap { tick >= $0 && tick - $0 < .seconds(1) ? $0 : nil } ?? tick
            frameAt = anchor.advanced(by: Self.scanInterval)
        }
        let expires = [supportedUntil(displayed.short, by: latest.short),
                       supportedUntil(displayed.long, by: latest.long)].compactMap { $0 }.min()
        expiry = expires.map { tick.advanced(by: .seconds(max(0, $0.timeIntervalSince(now)))) }

        guard motion else { scanOrigin = nil; return }
        guard let old, old != current || changedHorizon else { return }
        scanOrigin = old
        scanNumber += 1
    }

    private mutating func selectHorizon(at tick: Instant) {
        if active == nil {
            showingLong = displayed.long != nil
            phaseStart = nil
        }
        if phaseStart == nil, active != nil { phaseStart = tick }
        guard let near = displayed.short, let far = displayed.long,
              near.direction != nil, far.direction != nil,
              near.unit == far.unit, near.period < far.period, let start = phaseStart else {
            switchAt = nil
            return
        }
        let next = start.advanced(by: Self.dwell)
        guard tick >= next else { switchAt = next; return }
        showingLong.toggle()
        let anchor = tick - next < .seconds(1) ? next : tick
        phaseStart = anchor
        switchAt = anchor.advanced(by: Self.dwell)
    }
}
