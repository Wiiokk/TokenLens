import Foundation

/// A local scenario in percentage points, calibrated from observations of one quota cycle.
/// It describes recent account consumption. A token count alone cannot identify its quota cost.
struct CodexQuotaForecast: Equatable, Sendable {
    struct Point: Equatable, Sendable {
        let date: Date
        let used: Double
        var direct = false
        var roundingAllowance: Double { used.rounded() == used ? 0.5 : 0.05 }

        static let briefDip: TimeInterval = 6

        // The weekly integer can remain unchanged between bursts of requests. The age
        // of the last usable measurement and the time allowed for corroboration differ.
        static let weeklyDipLookback: TimeInterval = 7_200
        static let weeklyDipGrace: TimeInterval = 90

        /// Concurrent weekly writers can be two steps apart for a single
        /// callback. Direct reads and observations after a gap are authoritative.
        func isRapidWeeklyDip(after earlier: Self) -> Bool {
            let gap = date.timeIntervalSince(earlier.date)
            return !direct && used.rounded() == used && earlier.used - used == 2 &&
                gap > 0 && gap <= Self.briefDip
        }

        func isIntegerLogDip(after earlier: Self, weekly: Bool = false) -> Bool {
            let gap = date.timeIntervalSince(earlier.date)
            return !direct && used.rounded() == used && earlier.used - used == 1 && gap > 0
                && gap <= (weekly ? Self.weeklyDipLookback : 90)
        }
    }

    let sampleCount: Int
    let duration: TimeInterval
    let pointsPerSecond: Double?
    let trace: [Point]
    var comparison: QuotaPaceComparison?
    var shortComparison: QuotaPaceComparison?
    var horizons = QuotaPaceHorizons()
    var estimate: CodexQuotaEstimate?
    var weeklyPace: WeeklyDepletionPace?
    var atMeasurement = false
    var waitingReason: CodexQuotaEstimate.WaitingReason?
    var lastActivity: Date?
    /// Percentage points not explained by local work since the last clean measurement.
    var unattributedUsage: Double?

    static let empty = Self(sampleCount: 0, duration: 0, pointsPerSecond: nil, trace: [])

    static func build(report: ReportedQuota, window: CodexQuota.Window, root: String,
                      readings: [QuotaReading], work: [CodexQuotaWork] = [], at now: Date = .now,
                      accountSnapshot: CodexQuota? = nil, boosted: Bool = false) -> Self {
        let snapshot = report.snapshot
        guard let account = snapshot.accountKey, let reset = window.resetsAt,
              let minutes = window.minutes, minutes > 0,
              reset > snapshot.observedAt else { return .empty }
        let period = Double(minutes) * 60
        let lookback = min(86_400, max(3_600, period / 5))
        let start = max(reset.addingTimeInterval(-period), snapshot.observedAt.addingTimeInterval(-48 * 3_600))
        guard start <= snapshot.observedAt else { return .empty }

        // History is chronological. Only visit recent observations, even on years of local history.
        let first = readings.partitioningIndex { $0.date >= start }
        var points: [Point] = []
        var receiptStart = start
        var lastWasDirect = false
        var ambiguous = false
        let official = report.direct ? snapshot : accountSnapshot
        let weekly = report.supportsCodexWork && minutes == 10_080
        let weeklyAnchor = weekly && official?.accountKey == account
            && official.map { $0.observedAt <= snapshot.observedAt } == true
            && official?.poolID == report.id && official?.windows.contains(where: {
                $0.id == window.id && $0.minutes == minutes && CodexQuota.Window.sameReset($0.resetsAt, reset)
            }) == true
        for (i, row) in readings[first...].enumerated() {
            if i.isMultiple(of: 256), Task.isCancelled { return .empty }
            if row.date >= snapshot.observedAt { break }
            guard row.source == root, row.account == account, row.poolID == report.id,
                  row.window == window.id, row.minutes == minutes else { continue }
            // Concurrent Codex writers can report the same cycle boundary one second apart.
            // Compare each value to the active reset, never chain adjacent tolerances.
            // Discard a countdown writer's jittered timestamps while preserving the
            // surrounding calibration. Direct corrections and unverified cycles still reset it.
            let matchesReset = CodexQuota.Window.sameReset(row.reset, reset)
            if !matchesReset, row.direct != true, weekly {
                if weeklyAnchor && CodexQuota.Window.matchesWeeklyAccountReset(row.reset, reset, at: row.date) { continue }
                // Only a still-valid retired window is an identifiable echo.
                // An already expired date breaks the calibration sequence.
                if !points.isEmpty, let old = row.reset, old > row.date,
                   CodexQuota.Window.isOlderWeek(old, than: reset, at: row.date) { continue }
            }
            guard matchesReset, row.used.isFinite, (0...100).contains(row.used) else {
                points.removeAll(keepingCapacity: true)
                receiptStart = row.date
                ambiguous = false
                continue
            }
            if let last = points.last, last.date == row.date {
                if row.direct == true && !lastWasDirect {
                    points.removeLast()
                    ambiguous = false
                } else {
                    if (row.direct == true) == lastWasDirect && row.used != last.used { ambiguous = true }
                    continue
                }
            } else if ambiguous {
                points.removeAll(keepingCapacity: true)
                receiptStart = row.date
                ambiguous = false
            }
            points.append(Point(date: row.date, used: row.used, direct: row.direct == true))
            lastWasDirect = row.direct == true
        }
        if ambiguous {
            points.removeAll(keepingCapacity: true)
            receiptStart = snapshot.observedAt
        }
        points.append(Point(date: snapshot.observedAt, used: window.usedPercent, direct: report.direct))
        // Reconcile before training and fitting the pace. At this point the
        // rows already share an account, window, and reset. Discard only an
        // isolated log if the very next observation returns to the same level.
        if weekly, points.count >= 3 {
            var write = 1
            for i in 1..<(points.count - 1) {
                if points[i].isRapidWeeklyDip(after: points[write - 1]),
                   points[i + 1].used == points[write - 1].used,
                   points[i + 1].date.timeIntervalSince(points[i].date) <= Point.briefDip { continue }
                if write != i { points[write] = points[i] }
                write += 1
            }
            points.removeSubrange(write..<(points.count - 1))
        }
        // After a confirmed allowance restoration, usage from before the change still
        // belongs to history, but its slope and training intervals no longer describe this balance.
        var activityStart = start
        let isShared = report.isShared
        if report.supportsCodexWork, zip(points, points.dropFirst()).contains(where: {
            $0.used - $1.used > 1 || (isShared && $1.direct && $1.used < $0.used)
        }) {
            let history = points.map {
                QuotaReading(source: root, account: account, window: window.id, minutes: minutes,
                             date: $0.date, used: $0.used, reset: reset, poolID: report.id, direct: $0.direct)
            }
            let interval = DateInterval(start: start, end: snapshot.observedAt.addingTimeInterval(0.001))
            if let restoration = QuotaReplenishment(history: history, interval: interval).events.last {
                activityStart = restoration.observedAt
                points.removeAll { $0.date < restoration.date }
            }
        }
        var shared: CodexQuotaEstimate.SharedUsage? = isShared ? .init() : nil
        var fit: CodexQuotaEstimate.Fit = report.supportsCodexWork
            ? CodexQuotaEstimate.evaluate(points: points, work: work, reset: reset, now: now, weekly: weekly,
                                          boosted: boosted, shared: &shared)
            : .unavailable
        if weekly, boosted, fit == .waiting(.insufficientSteps) || (fit == .atMeasurement && shared?.unexplained != nil),
           let early = CodexQuotaEstimate.boostStart(readings: readings, root: root, account: account,
               pool: report.id, window: window.id, reset: reset, points: points, work: work, now: now) {
            fit = .estimated(early)
        }
        // Start the pace at the new measured balance, even once estimates resume.
        // A one-time unexplained debit must not become the projected burn rate.
        var cutoff = snapshot.observedAt.addingTimeInterval(-lookback)
        if let boundary = shared?.paceStart {
            activityStart = max(activityStart, boundary)
            cutoff = max(cutoff, boundary)
        }
        let index = points.partitioningIndex { $0.date >= cutoff }
        guard index < points.count else { return .empty }
        let initial = points[index].date
        points = paceObservations(points[index...], weekly: weekly)
        guard let firstPoint = points.first else { return .empty }
        // Never carry the preceding burst through a correction or a refill.
        // A response may legitimately precede the first quota callback.
        if firstPoint.date > initial { receiptStart = max(receiptStart, firstPoint.date) }
        receiptStart = max(receiptStart, activityStart)
        let span = snapshot.observedAt.timeIntervalSince(firstPoint.date)
        let change = window.usedPercent - firstPoint.used
        // Waiting for two percentage points avoids extrapolating a rounded 0→1 step across a week.
        let enough = points.count >= 3 && span >= min(1_800, max(300, period / 60))
        let rate = enough && (change == 0 || change >= 2) ? change / span : nil
        let step = max(1, (points.count - 1 + 14) / 15)
        var trace = stride(from: 0, to: points.count - 1, by: step).map { points[$0] }
        trace.append(points[points.count - 1])
        // A poll can refresh a reading even when nobody is using the account. For
        // Codex, only attributed responses count. Other pools have no local receipts:
        // a measured increase is bounded by the *earlier* of its two observations.
        let activity: Date?
        if report.supportsCodexWork {
            activity = work.last { $0.isConfirmed(since: receiptStart, at: now) }?.date
        } else {
            activity = points.indices.dropFirst().reversed().first {
                points[$0].used > points[$0 - 1].used
            }.map { points[$0 - 1].date }
        }
        // The compact trace is decimated by observation count. Compare the
        // original measurements by elapsed time before discarding them.
        let comparison = (rate ?? 0) > 0 ? QuotaPaceComparison.trend(points, weekly: weekly) : nil
        // Integer account readings often stay flat for an entire short task.
        // Keep the local histogram explicitly in tokens, separate from the ETA.
        let measured = QuotaPaceComparison.shortTrend(points)
        let short: QuotaPaceComparison?
        if report.supportsCodexWork, weekly || comparison == nil,
           measured?.direction == nil || measured?.current(at: now) != true {
            short = QuotaPaceComparison.localTrend(work, since: receiptStart, now: now) ?? measured
        } else {
            short = measured
        }
        // Compute both display horizons on the same background pass. Neither
        // affects the calibrated estimate, the weighted rate or the ETA.
        let horizons = QuotaPaceHorizons.adaptive(points, work: report.supportsCodexWork ? work : [],
                                                   since: receiptStart, now: now)
        let weeklyPace = weekly && shared?.unexplained == nil ? WeeklyDepletionPace.fit(points) : nil
        return Self(sampleCount: points.count, duration: span, pointsPerSecond: rate, trace: trace, comparison: comparison,
                    shortComparison: short, horizons: horizons,
                    estimate: fit.estimate, weeklyPace: weeklyPace, atMeasurement: fit == .atMeasurement, waitingReason: fit.waitingReason,
                    lastActivity: activity, unattributedUsage: shared?.unexplained)
    }

    /// Parallel conversations sometimes briefly alternate between adjacent integer readings.
    /// Only bridge a dip once its previous level has actually returned. The pace uses the
    /// two observed endpoints, so the recovery adds no extra consumption.
    private static func paceObservations(_ points: ArraySlice<Point>, weekly: Bool) -> [Point] {
        var accepted: [Point] = []
        var dipStart: Int?
        let grace = Point.weeklyDipGrace
        for i in points.indices {
            let point = points[i]
            if let start = dipStart, let high = accepted.last {
                let recent = point.date.timeIntervalSince(points[start].date) <= grace
                if recent && point.used >= high.used {
                    dipStart = nil
                    accepted.append(point)
                    continue
                }
                if point.direct && point.used < high.used {
                    accepted.removeAll(keepingCapacity: true)
                    accepted.append(point)
                    dipStart = nil
                    continue
                }
                if recent && !point.direct && point.used == points[start].used { continue }
                // A direct correction or a sustained lower level begins independent evidence.
                // Preserve the confirmed lower plateau; a further drop is handled below.
                accepted = Array(points[start..<i])
                dipStart = nil
            }
            if let high = accepted.last, point.used < high.used {
                if point.isIntegerLogDip(after: high, weekly: weekly) {
                    dipStart = i
                    continue
                }
                accepted.removeAll(keepingCapacity: true)
            }
            accepted.append(point)
        }
        // With no recovery yet, show the actual lower observation and withhold the old pace.
        return dipStart.map { Array(points[$0...]) } ?? accepted
    }

    struct Projection: Equatable {
        var budget: Double?
        var budgetUnit: TimeInterval = 3_600
        var outcome: Outcome?
        var comparison: QuotaPaceComparison?
        var horizons: QuotaPaceHorizons?
        var detailHorizons = QuotaPaceHorizons()
        var rate: Double?
        var rateDuration: TimeInterval?
        var weightedRate = false
        var hasContent: Bool { outcome != nil || comparison != nil }
        enum Outcome: Equatable { case beforeReset(Date), atReset(Double), steady, exhausted }
    }

    func projection(window: CodexQuota.Window, observed: Date, now: Date, remainingEstimate: Double? = nil,
                    paceWindow: QuotaPaceWindow = .short) -> Projection {
        var projection = Projection()
        guard let reset = window.resetsAt, now >= observed, reset > now else { return projection }
        let remaining = remainingEstimate ?? window.remainingPercent
        if window.remainingPercent == 0 {
            projection.outcome = .exhausted
            return projection
        }
        guard unattributedUsage == nil, StatusDot.isLive(lastActivity, at: now) else { return projection }
        if remaining == 0 {
            projection.outcome = .beforeReset(now)
            return projection
        }

        // This allowance is arithmetic on the last reading, even if there is only one observation.
        let untilReset = reset.timeIntervalSince(now)
        projection.budgetUnit = untilReset >= 86_400 ? 86_400 : 3_600
        projection.budget = remaining * min(1, projection.budgetUnit / untilReset)
        let maxAge = min(12 * 3_600, max(1_800, Double(window.minutes ?? 0) * 60 / 8))
        guard now.timeIntervalSince(observed) <= maxAge else { return projection }
        let measured = comparison.flatMap { $0.current(at: now) ? $0 : nil }
        let short = shortComparison.flatMap { $0.current(at: now) ? $0 : nil }
        projection.detailHorizons = QuotaPaceHorizons(short: horizons.short ?? short, long: horizons.long ?? measured)
        if paceWindow == .automatic {
            projection.horizons = horizons
            projection.comparison = [horizons.short, horizons.long, short, measured]
                .compactMap { $0 }.first { $0.current(at: now) }
        } else {
            projection.comparison = paceWindow == .long ? measured : short ?? measured
        }
        // Only a resolved short quota series can supply an early ETA. Never
        // multiply a local token rate by the remaining account percentage.
        let earlyRate = short.flatMap { value -> Double? in
            guard value.unit == .quota, value.period >= 30, value.recentRateIsReliable else { return nil }
            return (value.previous + value.recent) / (2 * value.period)
        }
        // A local response cannot reactivate a stale account burn rate.
        if window.minutes == 10_080, now.timeIntervalSince(observed) >= 900 { return projection }
        let pace = weeklyPace.flatMap { now < $0.validUntil ? $0 : nil }
        if weeklyPace != nil && pace == nil { return projection }
        guard var rate = pointsPerSecond ?? pace?.rate ?? earlyRate else { return projection }
        guard rate > 0 else {
            projection.outcome = .steady
            return projection
        }
        projection.rateDuration = pointsPerSecond != nil ? duration : short.map { 2 * $0.period }
        if let comparison = measured {
            if let smoothed = comparison.smoothedRate {
                rate = smoothed
                projection.weightedRate = true
                projection.rateDuration = 2 * comparison.period
            } else if comparison.recentRateIsReliable {
                rate = comparison.recent / comparison.period
                projection.rateDuration = comparison.period
            }
        }
        // Retain the stable measured rate for ordinary rounding jitter. Prefer
        // the step model at startup and when confirmed changes depart from it.
        if let pace, pointsPerSecond == nil || abs(pace.rate - rate) > 0.15 * rate {
            rate = pace.rate
            projection.weightedRate = true
            projection.rateDuration = pace.duration
        }
        projection.rate = rate
        let end = now.addingTimeInterval(remaining / rate)
        projection.outcome = end < reset ? .beforeReset(end) : .atReset(max(0, remaining - untilReset * rate))
        return projection
    }
}
