import Foundation

/// Empirical remaining percentage between measurements. Calibration pairs measured point changes
/// with local work in *preceding, disjoint* intervals. The forward estimate uses only later work.
struct CodexQuotaEstimate: Equatable, Sendable {
    let remaining: Double
    let anchor: Date
    let lastWork: Date
    let intervals: Int
    let requests: Int
    let validUntil: Date
    var validationIntervals = 0
    var validationError: Double? = nil
    var baselineError: Double? = nil

    var beatsBaseline: Bool {
        guard let validationError, let baselineError else { return true }
        return validationError < baselineError
    }
    var recentWeight = 0.0
    var workWeight = 1.0
    var weeklyCalibrationPoints = 0.0
    var learningChecks = 0
    var learningWeight = 0.0
    // No charge or validation state is carried across a reset. A prior can
    // price only confirmed work after the new balance was actually observed.
    var usesHistoricalRate = false

    var showsFractionalRemaining: Bool {
        beatsBaseline && (usesHistoricalRate || Self.supportsFractions(
            weeklyPoints: weeklyCalibrationPoints, validationIntervals: validationIntervals, workWeight: workWeight))
    }

    // The displayed precision and the smallest modelled change use the same evidence.
    // Failed holdouts can withdraw fractional estimates even after a productive start.
    private static func supportsFractions(weeklyPoints: Double, validationIntervals: Int, workWeight: Double) -> Bool {
        workWeight >= 0.6 && (weeklyPoints >= 1 || validationIntervals >= 3)
    }

    private struct Volume {
        var byModel: [String: Double] = [:]
        var total = 0.0
        var requests = 0
        var largest = 0.0
        var unknown = false
        var cached = 0.0, cacheCoverage = 0.0
        var output = 0.0, outputCoverage = 0.0
        var inconsistentBreakdown = false
        var provisionalUntil: Date?
        var latestConfirmation: Date?
        var firstRequest: Date?, lastRequest: Date?

        mutating func add(_ item: CodexQuotaWork) {
            guard item.tokens > 0, !item.model.isEmpty, item.model != "codex", item.model != "unknown" else {
                unknown = true
                return
            }
            if firstRequest == nil { firstRequest = item.date }
            lastRequest = item.date
            let amount = Double(item.tokens)
            if let known = item.confirmedAt { latestConfirmation = max(latestConfirmation ?? known, known) }
            if item.provisional {
                let expiration = item.date.addingTimeInterval(900)
                provisionalUntil = min(provisionalUntil ?? expiration, expiration)
            }
            if let n = item.cachedInput, (0...item.tokens).contains(n) {
                cached += Double(n)
                cacheCoverage += amount
            }
            if let n = item.output, (0...item.tokens).contains(n) {
                output += Double(n)
                outputCoverage += amount
            }
            if let cached = item.cachedInput, let output = item.output,
               Double(cached) + Double(output) > amount { inconsistentBreakdown = true }
            byModel[item.model, default: 0] += amount
            total += amount
            largest = max(largest, amount)
            requests += 1
        }

        var learningWork: WeeklyUsageLearner.Work? {
            guard !unknown, !inconsistentBreakdown, provisionalUntil == nil, total > 0,
                  cacheCoverage == total, outputCoverage == total, cached + output <= total else { return nil }
            return .init(tokens: total, fresh: total - cached - output, cached: cached,
                         output: output, requests: Double(requests))
        }

        // A calibration dominated by a different model should not price a new workload.
        func matches(_ other: Self) -> Bool {
            guard total > 0, other.total > 0, !unknown, !other.unknown,
                  byModel.keys.allSatisfy({ other.byModel[$0] != nil }) else { return false }
            let overlap = byModel.reduce(0.0) {
                $0 + min($1.value / total, (other.byModel[$1.key] ?? 0) / other.total)
            }
            func similarMix(_ lhs: Double, _ known: Double, _ rhs: Double, _ otherKnown: Double, tolerance: Double) -> Bool {
                if known == 0 && otherKnown == 0 { return true }
                return known >= 0.9 * total && otherKnown >= 0.9 * other.total
                    && abs(lhs / known - rhs / otherKnown) <= tolerance
            }
            return overlap >= 0.75
                && similarMix(cached, cacheCoverage, other.cached, other.cacheCoverage, tolerance: 0.15)
                && similarMix(output, outputCoverage, other.output, other.outputCoverage, tolerance: 0.08)
        }
    }

    private struct Calibration {
        let volume: Volume
        let points: Double
        let duration: TimeInterval
        let end: Date
        var rate: Double { points / volume.total }

        // One integer transition alone is weak evidence. Require confirmed work spread
        // through that interval, rather than attributing an external change to a brief burst.
        func supportsWeeklyStart(at date: Date?, since correction: Date?) -> Bool {
            guard let date, correction.map({ end.addingTimeInterval(-duration) >= $0 }) ?? true,
                  (0...21_600).contains(date.timeIntervalSince(end)), (1...2).contains(points),
                  (20...21_600).contains(duration), volume.requests >= 3,
                  let first = volume.firstRequest, let last = volume.lastRequest else { return false }
            let span = last.timeIntervalSince(first)
            if duration < 60 {
                // A compressed interval needs *more* independent evidence than
                // a normal one, including timely attribution and no dominant burst.
                return volume.requests >= 6 && volume.latestConfirmation != nil &&
                    span >= 0.70 * duration && volume.largest <= 0.35 * volume.total
            }
            return span >= duration * 0.5
        }
    }

    /// A partial opening step is useful for interpolation only. The first
    /// reading in a restored journal can precede the first response by hours.
    /// Require an independent observation of the same level near resumption.
    /// Never rewrite that interval for the learner or its holdouts.
    private static func openingStep(_ sample: Calibration, points: [CodexQuotaForecast.Point],
                                    boosted: Bool) -> Calibration? {
        let v = sample.volume
        let began = sample.end.addingTimeInterval(-sample.duration)
        let i = points.partitioningIndex { $0.date >= began.addingTimeInterval(-0.001) }
        guard i < points.count else { return nil }
        let start = points[i]
        guard sample.points == 1, start.used.rounded() == start.used,
              abs(start.date.timeIntervalSince(began)) < 0.001,
              let first = v.firstRequest, let last = v.lastRequest, v.latestConfirmation != nil,
              v.requests >= (boosted ? 2 : 6), v.largest <= (boosted ? 0.75 : 0.35) * v.total,
              sample.end.timeIntervalSince(last) <= 60 else { return nil }
        let index = points.partitioningIndex { $0.date >= first }
        guard index > 0 else { return nil }
        let flat = points[index - 1]
        let span = sample.end.timeIntervalSince(flat.date)
        guard flat.used == start.used, first.timeIntervalSince(flat.date) <= 90,
              span > 0, span <= 21_600,
              last.timeIntervalSince(first) >= (boosted ? 0.15 : 0.5) * span,
              boosted || span >= 20 else { return nil }
        return Calibration(volume: v, points: 1, duration: span, end: sample.end)
    }

    /// Boost only, before the new weekly counter advances. Estimate a scale
    /// from completed 1-point intervals in the immediately preceding cycle.
    /// The caller supplies the unmodified journal, including other scopes.
    /// Only the *rate* survives, never a balance, debit, or wall-clock pace.
    static func boostStart(readings: [QuotaReading], root: String, account: String, pool: String,
                           window: String, reset: Date, points: [CodexQuotaForecast.Point],
                           work: [CodexQuotaWork], now: Date) -> Self? {
        guard let opening = points.first, let latest = points.last,
              (0..<100).contains(latest.used), latest.used.rounded() == latest.used,
              latest.date <= now, now < reset, now.timeIntervalSince(latest.date) <= 7200 else { return nil }
        let from = work.partitioningIndex { $0.date > opening.date }
        guard from < work.count else { return nil }
        var start = opening
        if opening.used != latest.used {
            // External usage before this machine started recording may have
            // already advanced the meter. Require a settled plateau *before*
            // the first local request. Any further change retires the prior.
            // Keep the external charge flagged and the ETA suspended.
            let firstWork = work[from].date
            let index = points.partitioningIndex { $0.date >= firstWork }
            guard index >= 2, firstWork.timeIntervalSince(points[index - 1].date) <= 90,
                  let change = points.lastIndex(where: { $0.used != latest.used }),
                  change + 1 < index - 1,
                  points[index - 1].date.timeIntervalSince(points[change + 1].date) >= 300 else { return nil }
            start = points[index - 1]
        }
        guard points.allSatisfy({ $0.used <= latest.used }),
              !zip(points, points.dropFirst()).contains(where: { $0.used > $1.used }) else { return nil }
        var pending = Volume()
        for row in work[from...] where row.isConfirmed(since: start.date, at: now) {
            pending.add(row)
        }
        guard let last = pending.lastRequest, !pending.unknown, !pending.inconsistentBreakdown else { return nil }
        let upper = readings.partitioningIndex { $0.date >= opening.date }
        let lower = now.addingTimeInterval(-48 * 3600)
        var previousReset: Date?, newer: QuotaReading?, boundary: QuotaReading?
        var samples = [Calibration]()
        for (offset, row) in readings[..<upper].reversed().enumerated() {
            if row.date < lower || samples.count >= 6 { break }
            if offset.isMultiple(of: 256), Task.isCancelled { return nil }
            guard row.source == root, row.account == account, row.poolID == pool,
                  row.window == window, row.minutes == 10_080 else { continue }
            guard let deadline = row.reset, deadline > row.date, row.used.rounded() == row.used,
                  (0...100).contains(row.used) else { break }
            if previousReset == nil {
                // Accept natural expiry or a measured refill with a new,
                // later reset. A one-second countdown echo is not a refill.
                guard !CodexQuota.Window.sameReset(deadline, reset), deadline < reset,
                      deadline <= opening.date || (row.used - opening.used >= 2 && reset.timeIntervalSince(deadline) >= 60)
                      else { return nil }
                previousReset = deadline
            }
            guard CodexQuota.Window.sameReset(deadline, previousReset) else { break }
            defer { newer = row }
            guard let next = newer, next.used != row.used else { continue }
            guard next.date > row.date, next.used - row.used == 1 else { break }
            defer { boundary = next }
            guard let end = boundary else { continue }
            // Each transition runs from the FIRST observation at one level
            // to the first at the next. Exclude both partial edge intervals.
            let a = work.partitioningIndex { $0.date > next.date }
            let b = work.partitioningIndex { $0.date > end.date }
            var v = Volume()
            for item in work[a..<b] { v.add(item) }
            guard v.provisionalUntil == nil, !v.inconsistentBreakdown,
                  let confirmation = v.latestConfirmation, confirmation <= end.date,
                  pending.matches(v), v.largest <= 0.50 * v.total else { continue }
            let sample = Calibration(volume: v, points: 1, duration: end.date.timeIntervalSince(next.date), end: end.date)
            if sample.supportsWeeklyStart(at: end.date, since: nil) { samples.append(sample) }
        }
        guard samples.count >= 2 else { return nil }
        let sorted = samples.map(\.rate).sorted()
        let median = sorted[sorted.count / 2]
        let reliable = samples.filter { Rates.comparable($0.rate, to: median) }
        guard reliable.count >= 2, reliable.count * 2 > samples.count else { return nil }
        let expected = pending.total * Double(reliable.count) / reliable.reduce(0.0) { $0 + $1.volume.total }
        // Keep a weak prior inside the current integer band. More confirmed
        // work with the same reported level is evidence for a lower unit cost.
        let spent = -expm1(-expected)
        guard let oldest = reliable.last else { return nil }
        let expiry = min(reset, latest.date.addingTimeInterval(7200),
                         oldest.end.addingTimeInterval(48 * 3600))
        guard expiry > now else { return nil }
        return Self(remaining: max(0, 100 - latest.used - min(0.99, spent)), anchor: start.date,
                    lastWork: last, intervals: reliable.count, requests: pending.requests,
                    validUntil: expiry, usesHistoricalRate: true)
    }

    /// Detect a sustained change before the long-window median can reject
    /// every observation at the new rate. Require consecutive, comparable
    /// single-point steps, then score two predictions made from earlier steps.
    private static func changedRegime(_ history: [Calibration], since correction: Date?) -> Bool {
        guard history.count >= 6, let last = history.last else { return false }
        let tail = history.suffix(3)
        guard tail.allSatisfy({ sample in
            sample.points == 1 && sample.supportsWeeklyStart(at: last.end, since: correction)
                && sample.volume.matches(last.volume) && last.volume.matches(sample.volume)
        }) else { return false }
        for (a, b) in zip(tail, tail.dropFirst()) {
            guard abs(b.end.timeIntervalSince(a.end) - b.duration) < 0.001 else { return false }
        }
        let earlier = history.dropLast(3).suffix(9).filter {
            $0.points == 1 && last.volume.matches($0.volume) && $0.supportsWeeklyStart(at: last.end, since: correction)
        }
        guard earlier.count >= 3 else { return false }
        let old = earlier.map(\.rate).sorted()[earlier.count / 2]
        guard let first = tail.first, abs(first.rate / old - 1) >= 0.30 else { return false }
        var mass = first.volume.total, count = 1.0
        for step in tail.dropFirst() {
            let recentError = abs(step.volume.total * count / mass - 1)
            let oldError = abs(step.volume.total * old - 1)
            guard recentError <= 0.20, recentError + 0.15 < oldError,
                  (step.rate - old) * (first.rate - old) > 0 else { return false }
            mass += step.volume.total
            count += 1
        }
        return true
    }

    /// Fit two rates to the same comparable, robust intervals. Their relative weight is
    /// learned only from later observations. Bounded history keeps replay cost linear.
    private struct Rates {
        let long: Double, recent: Double, conservative: Double
        let intervals: Int, largestChange: Double, weeklyPoints: Double, weeklyGain: Double

        static func comparable(_ rate: Double, to reference: Double) -> Bool {
            rate >= reference / 1.8 && rate <= reference * 1.8
        }

        init(opening: Calibration) {
            long = opening.rate
            conservative = long
            recent = long
            intervals = 1
            largestChange = opening.points
            weeklyPoints = opening.points
            // The first interval may have started between integer boundaries.
            weeklyGain = opening.points / (opening.points + 1)
        }

        init?(history: [Calibration], matching work: Volume, weekly: Bool = false, since correction: Date? = nil) {
            var matches = Array(history.reversed().lazy.filter { work.matches($0.volume) }.prefix(12))
            // At restart a first incomplete block can span an overnight gap.
            // Its missing work is not a counterexample to a well-covered step.
            // Keep conflicting *complete* steps so they can still veto a fit.
            if weekly, matches.count > 1, let newest = matches.first,
               newest.points == 1, newest.supportsWeeklyStart(at: work.firstRequest, since: correction),
               newest.volume.requests >= 6, newest.volume.largest <= 0.35 * newest.volume.total,
               let first = newest.volume.firstRequest, let last = newest.volume.lastRequest,
               last.timeIntervalSince(first) >= 0.7 * newest.duration,
               matches.dropFirst().allSatisfy({ sample in
                   guard let a = sample.volume.firstRequest, let b = sample.volume.lastRequest else { return false }
                   return sample.duration > 21_600 || b.timeIntervalSince(a) < 0.5 * sample.duration
               }) {
                matches = [newest]
            }
            if matches.count == 1, weekly, let sample = matches.first, sample.supportsWeeklyStart(at: work.firstRequest, since: correction) {
                self = Rates(opening: sample)
                return
            }
            guard matches.count >= 2 else { return nil }
            let sorted = matches.map(\.rate).sorted()
            let median = sorted[sorted.count / 2]
            let usable = matches.filter { Self.comparable($0.rate, to: median) }
            guard usable.count >= 2, usable.count * 2 > matches.count,
                  matches.count > 2 || sorted[1] <= sorted[0] * 1.8 else { return nil }
            func rate(_ samples: ArraySlice<Calibration>) -> Double {
                samples.reduce(0) { $0 + $1.points } / samples.reduce(0) { $0 + $1.volume.total }
            }
            long = rate(usable[...])
            conservative = min(long, usable.map(\.rate).sorted()[(usable.count - 1) / 4])
            recent = max(long / 1.5, min(long * 1.5, rate(usable.prefix(3))))
            intervals = usable.count
            largestChange = usable.map(\.points).max() ?? 0
            let steps = weekly ? usable.filter { $0.supportsWeeklyStart(at: work.firstRequest, since: correction) } : []
            weeklyPoints = steps.reduce(0) { $0 + $1.points }
            // Check what the preceding steps would have predicted for the newest, completed step.
            // A repeatable token-to-quota rate can earn full weight before the longer holdouts mature.
            if let newest = steps.first, steps.count >= 2 {
                let expected = newest.volume.total * rate(steps.dropFirst())
                weeklyGain = max(0.5, 1 - min(1, abs(expected - newest.points) / newest.points))
            } else {
                weeklyGain = weeklyPoints > 0 ? weeklyPoints / (weeklyPoints + 1) : 1
            }
        }
    }

    /// Only learn from well-covered, single-point steps in the current regime.
    /// The reference for each step is fitted to its prefix, never to the full batch.
    private static func weeklyModel(_ history: [Calibration], pending: Volume, since correction: Date?,
                                    mature: Bool) -> WeeklyUsageLearner {
        var learner = WeeklyUsageLearner()
        var prior = [Calibration]()
        let samples = history.reversed().lazy.filter {
            $0.points == 1 && $0.supportsWeeklyStart(at: pending.firstRequest, since: correction)
                && pending.matches($0.volume) && $0.volume.learningWork != nil
        }.prefix(12)
        for step in samples.reversed() {
            guard let work = step.volume.learningWork else { continue }
            let rates = Rates(history: prior, matching: step.volume, weekly: true, since: correction)
            let reference = rates.flatMap { rates -> Double? in
                guard rates.intervals >= 2 else { return nil }
                let rate = mature ? rates.long : rates.conservative * rates.weeklyGain
                return work.tokens * rate
            }
            learner.observe(work, baseline: reference)
            prior.append(step)
        }
        return learner
    }

    private struct Check {
        // Save the frozen model that actually made the prediction. A later fit may
        // charge the same workload at a substantially different observed rate.
        let trainedRate: Double
        let work: Volume
        let longError: Double, recentError: Double, frozenError: Double
    }

    /// Hold out disjoint time spans (including observed plateaus). Freeze the training
    /// history at the start and score the prediction before training on the endpoint.
    private struct Validation {
        var start: CodexQuotaForecast.Point
        var training: [Calibration] = []
        var cursor: Int
        var accumulated = Volume()
        var inspectedAt: Date
        var checks: [Check] = []

        // A weekly pool can stay at one integer for hours. Keep one frozen prediction
        // across small changes. Frequent log writers must not shorten its holdout span.
        static let horizon: TimeInterval = 6 * 3_600

        mutating func ready(at end: CodexQuotaForecast.Point) -> Bool {
            if training.count < 2 { return true }
            let age = end.date.timeIntervalSince(start.date)
            let change = end.used - start.used
            if age >= Self.horizon { return true }
            guard age >= 120 else { return false }
            if change >= 2 { return true }
            guard end.date.timeIntervalSince(inspectedAt) >= 120 else { return false }
            inspectedAt = end.date
            guard let rates = Rates(history: training, matching: accumulated) else { return false }
            return accumulated.total * max(rates.long, rates.recent) >= change + 2
        }

        mutating func finish(at end: CodexQuotaForecast.Point, rows: ArraySlice<CodexQuotaWork>) {
            let change = end.used - start.used
            guard (0...10).contains(change), end.date.timeIntervalSince(start.date) <= Self.horizon else { return }
            // Credits and old index entries can be reconciled later. Score only work
            // visible before this endpoint. Skip spans with materially incomplete coverage.
            var work = Volume()
            var late = 0.0
            for row in rows {
                guard !row.provisional, row.tokens > 0, !row.model.isEmpty,
                      row.model != "codex", row.model != "unknown" else { return }
                if max(row.date, row.confirmedAt ?? row.date) < end.date {
                    work.add(row)
                } else {
                    late += Double(row.tokens)
                }
            }
            guard work.requests >= 2, late <= 0.1 * (late + work.total),
                  let rates = Rates(history: training, matching: work) else { return }
            // Subtract an uncertainty band from each error. Two quantized endpoints can
            // differ by up to a full point from the underlying change. An exact repeat
            // inside this band supplies no information on which predictor is better.
            let uncertainty = start.roundingAllowance + end.roundingAllowance
            func error(_ rate: Double) -> Double { max(0, abs(rate * work.total - change) - uncertainty) }
            let check = Check(trainedRate: rates.long, work: work, longError: error(rates.long), recentError: error(rates.recent),
                              frozenError: max(0, change - uncertainty))
            guard max(check.longError, check.recentError, check.frozenError) > 0 else { return }
            if checks.count == 24 { checks.removeFirst() }
            checks.append(check)
        }

        func weights(for pending: Volume, weeklyRate: Double?) -> (count: Int, recent: Double, work: Double, error: Double?, baseline: Double?) {
            var long = 0.0, recent = 0.0, frozen = 0.0, mass = 0.0, count = 0
            for check in checks where pending.matches(check.work) {
                // For weekly interpolation, judge forecasts made by the current rate
                // regime, using the same outlier band as training. Retrospectively
                // scoring today's rate against the old endpoints would leak the answer.
                if let weeklyRate, !Rates.comparable(check.trainedRate, to: weeklyRate) { continue }
                long = long * 0.75 + check.longError
                recent = recent * 0.75 + check.recentError
                frozen = frozen * 0.75 + check.frozenError
                mass = mass * 0.75 + 1
                count += 1
            }
            guard count >= 3 else { return (count, 0, 1, nil, nil) }
            // Prefer the long fit unless its shorter peer has actually beaten it.
            let weight = min(0.85, max(0, (long - recent) / max(0.10 * mass, long)))
            let error = long * (1 - weight) + recent * weight
            // Shrink toward the measured anchor when leaving it unchanged did better.
            let trust = min(1, (frozen + 0.10 * mass) / (error + 0.10 * mass))
            return (count, weight, trust, error / mass, frozen / mass)
        }
    }

    enum WaitingReason: Equatable, Sendable {
        case insufficientSteps, awaitingConfirmedWork, smallChange, unmatchedWork
        case unstableCalibration, unreliableValidation, staleMeasurement
    }

    enum Fit: Equatable, Sendable {
        case unavailable, atMeasurement
        case waiting(WaitingReason)
        case estimated(CodexQuotaEstimate)

        var waitingReason: WaitingReason? {
            if case let .waiting(reason) = self { return reason }
            return nil
        }

        var estimate: CodexQuotaEstimate? {
            if case let .estimated(value) = self { return value }
            return nil
        }
    }

    static func fit(points: [CodexQuotaForecast.Point], work: [CodexQuotaWork],
                    reset: Date, now: Date, weekly: Bool = false, boosted: Bool = false) -> Self? {
        evaluate(points: points, work: work, reset: reset, now: now, weekly: weekly, boosted: boosted).estimate
    }

    /// An isolated log from another conversation can repeat its old integer. Once the
    /// preceding level returns, omit that excursion from both training and pending work
    /// attribution. A direct lower reading, a sustained reversal or a changed cycle
    /// still has its normal effect. The caller has already isolated the account and cycle.
    private static func reconciledWeeklyPoints(_ points: [CodexQuotaForecast.Point]) -> [CodexQuotaForecast.Point] {
        var result: [CodexQuotaForecast.Point] = []
        var keptFrom = 0
        var dipStart: Int?
        for i in points.indices.dropFirst() {
            let point = points[i]
            if let start = dipStart {
                if point.date.timeIntervalSince(points[start].date) <= CodexQuotaForecast.Point.weeklyDipGrace {
                    if point.used == points[start - 1].used {
                        result.append(contentsOf: points[keptFrom..<start])
                        keptFrom = i
                    } else if !point.direct && point.used == points[start].used {
                        continue
                    }
                }
                dipStart = nil
            }
            if point.isIntegerLogDip(after: points[i - 1], weekly: true) { dipStart = i }
        }
        guard keptFrom > 0 else { return points }
        result.append(contentsOf: points[keptFrom...])
        return result
    }

    static func evaluate(points rawPoints: [CodexQuotaForecast.Point], work: [CodexQuotaWork],
                    reset: Date, now: Date, weekly: Bool = false, boosted: Bool = false) -> Fit {
        var shared: SharedUsage?
        return evaluate(points: rawPoints, work: work, reset: reset, now: now, weekly: weekly, boosted: boosted,
                        shared: &shared)
    }

    /// Per-replay only. Never carry an attribution decision across accounts or reset cycles.
    struct SharedUsage {
        var unexplained: Double?
        var paceStart: Date?
    }

    /// Compare against *preceding* compatible steps. Whole-point endpoints alone can
    /// contribute one point of rounding error. We cannot infer which client spent the excess.
    private static func excess(from start: CodexQuotaForecast.Point, to end: CodexQuotaForecast.Point,
                               volume: Volume, history: [Calibration], weekly: Bool, since correction: Date?) -> Double? {
        let change = end.used - start.used
        guard change > 0, !volume.unknown, volume.provisionalUntil == nil else { return nil }
        if volume.requests == 0 { return change }
        guard let rates = Rates(history: history, matching: volume, weekly: weekly, since: correction) else { return nil }
        let expected = max(rates.long, rates.recent) * volume.total
        let uncertainty = start.roundingAllowance + end.roundingAllowance
        guard change > expected + uncertainty, !Rates.comparable(change, to: expected) else { return nil }
        return change - expected
    }

    static func evaluate(points rawPoints: [CodexQuotaForecast.Point], work: [CodexQuotaWork],
                         reset: Date, now: Date, weekly: Bool, boosted: Bool, shared: inout SharedUsage?) -> Fit {
        let points = weekly ? reconciledWeeklyPoints(rawPoints) : rawPoints
        guard points.count >= (weekly || shared != nil ? 2 : 3), let first = points.first, let latest = points.last else { return .waiting(.insufficientSteps) }
        guard latest.used < 100 || shared != nil else { return .unavailable }
        guard latest.date <= now, now < reset, now.timeIntervalSince(latest.date) <= 7_200 else { return .waiting(.staleMeasurement) }
        guard !work.isEmpty || shared != nil else { return .waiting(.awaitingConfirmedWork) }
        var hist: [Calibration] = []
        var start: CodexQuotaForecast.Point? = first
        var highWater = first.used
        var lastCorrection: Date?
        var previous = first
        var volume = Volume()
        var cursor = work.partitioningIndex { $0.date > first.date }
        var validation = Validation(start: first, cursor: cursor, inspectedAt: first.date)
        var anchor = first
        var dip: (high: Double, began: Date, priorAnchor: CodexQuotaForecast.Point)?
        // Upstream supplies date-ordered, ID-deduplicated work for the verified root/account/pool.
        for (index, point) in points.dropFirst().enumerated() {
            if index.isMultiple(of: 256), Task.isCancelled { return .unavailable }
            while cursor < work.count, work[cursor].date <= point.date {
                volume.add(work[cursor])
                validation.accumulated.add(work[cursor])
                cursor += 1
            }
            // Neither fit nor score a local predictor on spending we cannot account for.
            // Keep the good training prefix, then wait for a clean measured step to resume.
            let extra: Double?
            if shared != nil, let start, point.used > previous.used {
                extra = excess(from: start, to: point, volume: volume, history: hist, weekly: weekly, since: lastCorrection)
            } else {
                extra = nil
            }
            // A reversal or its recovery makes this entire validation span ambiguous.
            let confirmedDip = weekly && point.direct && start == nil && point.used < highWater
            let interrupted = point.used < previous.used || start == nil
            let closeCheck = interrupted || extra != nil || validation.ready(at: point)
            if closeCheck && !interrupted && extra == nil { validation.finish(at: point, rows: work[validation.cursor..<cursor]) }
            defer {
                if closeCheck {
                    validation.start = point
                    validation.training = hist
                    validation.cursor = cursor
                    validation.inspectedAt = point.date
                    validation.accumulated = Volume()
                }
            }
            // A brief dip and return to the same integer do not make a new calibration.
            // Still exclude that interval from training, and always accept a direct read.
            if let saved = dip, point.direct || point.date.timeIntervalSince(saved.began) > CodexQuotaForecast.Point.briefDip {
                dip = nil
            }
            if let saved = dip, point.used == saved.high {
                anchor = saved.priorAnchor
                dip = nil
            } else if confirmedDip || point.used != previous.used || (!weekly && point.direct) || point.used.rounded() != point.used {
                dip = point.isIntegerLogDip(after: previous) ? (previous.used, point.date, anchor) : nil
                anchor = point
            }
            if point.used < previous.used || confirmedDip {
                // Never turn an interleaved older reading, refund, or the rebound to the
                // earlier high into a calibration interval. A direct read establishes a new baseline.
                start = nil
                volume = Volume()
                if weekly && !point.isIntegerLogDip(after: previous) {
                    lastCorrection = point.date
                    if point.direct {
                        hist.removeAll(keepingCapacity: true)
                        validation.checks.removeAll(keepingCapacity: true)
                    }
                }
                if point.direct { highWater = point.used }
            }
            previous = point
            if start == nil {
                if point.used >= highWater {
                    start = point
                    volume = Volume()
                }
                highWater = max(highWater, point.used)
                continue
            }
            highWater = max(highWater, point.used)
            guard let baseline = start else { continue }
            if let extra {
                let total = (shared?.unexplained ?? 0) + extra
                shared = SharedUsage(unexplained: total, paceStart: point.date)
                start = point
                volume = Volume()
                continue
            }
            let change = point.used - baseline.used
            guard change >= 1 else { continue }
            // Concurrent streams can acknowledge a boundary request a moment after
            // the integer changes. Rebuild the exact prefix visible at that instant.
            // Never train on late receipts or drop the whole step for one small tail.
            if weekly, change == 1, !volume.unknown, volume.provisionalUntil == nil,
               let last = volume.latestConfirmation, last > point.date,
               last.timeIntervalSince(point.date) <= 5 {
                var timely = Volume()
                let from = work.partitioningIndex { $0.date > baseline.date }
                for row in work[from..<cursor] where (row.confirmedAt ?? row.date) <= point.date {
                    timely.add(row)
                }
                if timely.requests >= 3, timely.requests + 1 == volume.requests,
                   timely.total >= 0.97 * volume.total { volume = timely }
            }
            if !volume.unknown, volume.provisionalUntil == nil, volume.requests >= 2, change <= 10,
               volume.latestConfirmation.map({ $0 <= point.date }) ?? true {
                shared?.unexplained = nil
                if hist.count == 64 { hist.removeFirst() }
                hist.append(Calibration(volume: volume, points: change, duration: point.date.timeIntervalSince(baseline.date), end: point.date))
                if weekly && changedRegime(hist, since: lastCorrection) {
                    // The raw history is untouched. Rebase this replay's rate
                    // and validation together, including any open holdout.
                    hist = Array(hist.suffix(3))
                    validation = Validation(start: point, training: hist, cursor: cursor, inspectedAt: point.date)
                }
            }
            start = point
            volume = Volume()
        }
        guard latest.used < 100 else { return .unavailable }
        if shared?.unexplained != nil { return .atMeasurement }
        // An unresolved lower reading has not established a new charging
        // interval. Never deduct old-cycle work from the increased balance.
        if weekly && start == nil { return .waiting(.insufficientSteps) }
        guard !work.isEmpty else { return .waiting(.awaitingConfirmedWork) }
        guard hist.count >= (weekly ? 1 : 2) else { return .waiting(.insufficientSteps) }

        var pending = Volume(), beforeLatest = Volume()
        var lastWork = anchor.date
        let from = work.partitioningIndex { $0.date > anchor.date }
        for (index, item) in work[from...].enumerated() {
            guard item.date <= now else { break }
            if index.isMultiple(of: 256), Task.isCancelled { return .unavailable }
            guard item.confirmedAt.map({ $0 <= now }) ?? true else { continue }
            // A weekly fit advances on attributable work. An unassigned new response should
            // neither spend quota nor temporarily remove the estimate for confirmed responses.
            if weekly && item.provisional { continue }
            pending.add(item)
            if item.date <= latest.date { beforeLatest.add(item) }
            lastWork = item.date
        }
        guard !pending.unknown else { return .waiting(.unmatchedWork) }
        if pending.requests == 0 {
            // A new official step can arrive before there is any work to extrapolate.
            // Keep that distinct from insufficient or contradictory calibration data.
            if weekly, let sample = hist.last, sample.end == anchor.date,
               sample.supportsWeeklyStart(at: latest.date, since: lastCorrection) {
                return .atMeasurement
            }
            return .waiting(.awaitingConfirmedWork)
        }
        var candidate = Rates(history: hist, matching: pending, weekly: weekly, since: lastCorrection)
        if candidate == nil, weekly, lastCorrection == nil, hist.count == 1,
           let sample = hist.first, sample.end == anchor.date, pending.matches(sample.volume),
           lastWork.timeIntervalSince(sample.end) <= 21_600,
           let opening = openingStep(sample, points: points, boosted: boosted) {
            candidate = Rates(opening: opening)
        }
        guard let rates = candidate else {
            return .waiting(hist.contains { pending.matches($0.volume) } ? .unstableCalibration : .unmatchedWork)
        }
        let weights = validation.weights(for: pending, weeklyRate: weekly ? rates.long : nil)
        guard weights.work >= 0.2 else { return .waiting(.unreliableValidation) }
        let rate = weights.count < 3 ? rates.conservative
            : (rates.long + weights.recent * (rates.recent - rates.long)) * weights.work
        let weeklyPoints = pending.provisionalUntil == nil ? rates.weeklyPoints : 0
        if rates.intervals == 1 && weeklyPoints == 0 { return .waiting(.insufficientSteps) }
        let gain = weights.count < 3 && weeklyPoints > 0 ? rates.weeklyGain : 1
        let modelled = beforeLatest.total * rate
        let extrapolated = (pending.total - beforeLatest.total) * rate
        guard extrapolated <= min(5, 2 * rates.largestChange) else { return .waiting(.staleMeasurement) }
        // Resolution only controls what can round to a visible step. Confidence,
        // fitted rates and attribution depend entirely on the work and measurements.
        let hundredths = weekly && boosted && supportsFractions(weeklyPoints: weeklyPoints, validationIntervals: weights.count,
                                                                 workWeight: weights.work)
        let increment = hundredths ? 0.01 : 0.1
        let spent: Double
        var learner = WeeklyUsageLearner()
        if weekly {
            // An unchanged integer is consistent with progress toward the next observed
            // step. Interpolate in work units; keep the confirmed part inside that step.
            // Only work after the observation can carry the estimate past the next integer.
            if weights.count < 3 && modelled > 2 { return .waiting(.unreliableValidation) }
            let after = weights.count < 3 ? min(2, extrapolated) : extrapolated
            var confirmedCost = modelled * gain
            var newCost = after * gain
            if weeklyPoints >= 4, weights.work == 1, let inputs = pending.learningWork {
                learner = weeklyModel(hist, pending: pending, since: lastCorrection, mature: weights.count >= 3)
                if learner.weight > 0 {
                    // Use one bounded linear fit for both sides of the latest observation.
                    // Refreshing the same integer must not reprice already counted work.
                    let prediction = learner.predict(inputs)
                    let through = beforeLatest.learningWork.map(learner.predict) ?? 0
                    let scale = min(1, 1.8 * rates.long * pending.total / max(prediction, 1e-12))
                    confirmedCost += learner.weight * (scale * through - confirmedCost)
                    newCost += learner.weight * (scale * max(0, prediction - through) - newCost)
                }
            }
            if weeklyPoints > 0 && weights.count < 3 {
                // Do not cross an unobserved boundary on early evidence. An identical read
                // must not make the estimate rebound when it confirms the same batch of work.
                spent = min(1 - increment, confirmedCost + newCost)
            } else {
                spent = min((1 - increment) * weights.work, confirmedCost) + newCost
            }
        } else {
            let confirmed = min(0.49, modelled)
            let after = weights.count < 3 ? min(2, extrapolated) : extrapolated
            spent = confirmed + after
        }
        guard spent >= increment / 2 || (weekly && weeklyPoints >= 1) else { return .waiting(.smallChange) }
        let validUntil = min(reset, latest.date.addingTimeInterval(7_200), pending.provisionalUntil ?? .distantFuture)
        guard now < validUntil else { return .waiting(.staleMeasurement) }
        return .estimated(Self(remaining: max(0, 100 - latest.used - spent), anchor: anchor.date, lastWork: lastWork,
                    intervals: rates.intervals, requests: pending.requests, validUntil: validUntil,
                    validationIntervals: weights.count, validationError: weights.error, baselineError: weights.baseline,
                    recentWeight: weights.recent, workWeight: weights.work,
                    weeklyCalibrationPoints: weeklyPoints,
                    learningChecks: learner.checks, learningWeight: learner.weight))
    }
}
