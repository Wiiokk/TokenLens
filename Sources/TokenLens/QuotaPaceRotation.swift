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
                QuotaPaceCadence.eligible(value, now: now, boosted: boosted)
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

    private var short = QuotaPaceCadence()
    private var long = QuotaPaceCadence()
    private var phaseStart: Instant?
    private var motion = false
    private(set) var scanAt: Instant?
    private(set) var scanNumber = 0
    private(set) var scanAfterFlip = false
    private(set) var scanOrigin: QuotaPaceComparison?
    private(set) var placement: QuotaPacePlacement = .rotating
    private(set) var switchAt: Instant?
    private(set) var showingLong = false
    var started: Bool { short.started || long.started }
    var boosted: Bool { short.boosted }
    var deadline: Instant? { [scanAt, switchAt, short.deadline, long.deadline].compactMap { $0 }.min() }
    var active: QuotaPaceCadence { showingLong ? long : short }
    var displayed: QuotaPaceHorizons { .init(short: short.displayed, long: long.displayed) }

    mutating func receive(_ input: Input, now: Date, at tick: Instant) {
        let previous = displayed
        motion = input.motion
        placement = input.placement
        let pair = input.eligible(at: now)
        short.receive(pair.short, now: now, at: tick, boosted: input.boosted)
        long.receive(pair.long, now: now, at: tick, boosted: input.boosted)
        reconcile(at: tick, previous: previous)
    }

    mutating func flush(now: Date, at tick: Instant) {
        let previous = displayed
        short.flush(now: now, at: tick)
        long.flush(now: now, at: tick)
        reconcile(at: tick, previous: previous)
    }

    // One clock for refresh, expiry, light and horizon. A Boost reading may
    // change the heights every five seconds but cannot restart the light.
    private mutating func reconcile(at tick: Instant, previous: QuotaPaceHorizons) {
        let wasLong = showingLong
        selectHorizon(at: tick)
        guard motion, let sample = active.displayed, sample.direction != nil else {
            scanAt = nil
            scanOrigin = nil
            return
        }
        guard let due = scanAt else {
            scanAt = tick.advanced(by: Self.scanInterval)
            return
        }
        guard tick >= due else { return }
        scanNumber += 1
        scanAfterFlip = wasLong != showingLong
        // Never replay an older height change when a scan has no new data.
        let prior = showingLong ? previous.long : previous.short
        scanOrigin = prior == sample ? nil : prior
        // Absorb timer tolerance without scheduling a catch-up burst after sleep.
        let anchor = tick - due < .seconds(1) ? due : tick
        scanAt = anchor.advanced(by: Self.scanInterval)
    }

    private mutating func selectHorizon(at tick: Instant) {
        // Retain time already spent on the surviving scale if the other
        // briefly expires. An absent scale must not schedule a wake-up.
        if active.displayed == nil {
            showingLong = long.displayed != nil
            phaseStart = nil
        }
        if phaseStart == nil, active.displayed != nil { phaseStart = tick }
        guard let near = short.displayed, let far = long.displayed,
              near.direction != nil, far.direction != nil,
              near.unit == far.unit, near.period < far.period, let start = phaseStart else {
            switchAt = nil
            return
        }
        let next = start.advanced(by: Self.dwell)
        guard tick >= next else { switchAt = next; return }
        // Never replay missed flips after sleep.
        showingLong.toggle()
        let anchor = tick - next < .seconds(1) ? next : tick
        phaseStart = anchor
        switchAt = anchor.advanced(by: Self.dwell)
    }
}
