import Foundation

enum QuotaPaceWindow: String, Sendable {
    case automatic, short, long
}

/// Two adjacent periods, with an explicit unit. Only measured quota may drive
/// an exhaustion estimate. Receipts describe local activity between readings.
struct QuotaPaceComparison: Equatable, Sendable {
    enum Direction: Equatable, Sendable { case faster, steady, slower }
    enum Unit: Equatable, Sendable { case quota, tokens }

    let observed: Date
    let period: TimeInterval
    let bars: [Double]
    let direction: Direction?
    let recentRateIsReliable: Bool
    // Whole-point weekly quotas need a stable horizon for the ETA. The two
    // comparison totals themselves remain unsmoothed and can be audited.
    var smoothedRate: Double?

    var previous: Double { bars.prefix(bars.count / 2).reduce(0, +) }
    var recent: Double { bars.suffix(bars.count / 2).reduce(0, +) }

    /// Equal-length halves make the relative change in totals a change of rate.
    /// Never amplify a coarse quota step into an apparently precise percentage.
    var rateChangeLabel: String? {
        guard let direction, unobservedBins == 0 else { return nil }
        let a = previous, b = recent
        guard a > 0, b >= 0, a.isFinite, b.isFinite,
              unit == .tokens || a >= 2 * resolution else { return nil }
        let change = (b / a - 1) * 100
        guard change.isFinite, abs(change) < 999.5 else { return nil }
        switch direction {
        case .steady: guard abs(change) < 19.5 else { return nil }
        case .faster: guard change > 0 else { return nil }
        case .slower: guard change < 0 else { return nil }
        }
        let magnitude = Int(abs(change).rounded())
        if magnitude == 0 { return abs(change) < 1e-7 ? "0%" : "<1%" }
        return (change > 0 ? "+" : "−") + String(magnitude) + "%"
    }

    // Leave a little headroom for a single quantized step. An integer jumping
    // across a bin edge must not rescale every other bar in the chart.
    var resolution: Double = 1
    // Keep the measured grid for totals and reliability. A sparser but
    // covered series can still be drawn in twelve equal time slots.
    var interpolatedBars: [Double]?
    var plotBars: [Double] { interpolatedBars ?? bars }
    var chartMaximum: Double { max(2 * resolution, plotBars.max() ?? 0) }
    var unit: Unit = .quota
    var unobservedBins = 0
    var history: [Double?] = []

    /// A shared square-root scale keeps small bursts legible beside a peak.
    /// The detail view always uses the raw totals and a linear scale.
    func plotFraction(_ value: Double) -> Double {
        guard value > 0, chartMaximum > 0 else { return 0 }
        return sqrt(min(1, value / chartMaximum))
    }

    var validUntil: Date {
        observed.addingTimeInterval(unit == .tokens ? StatusDot.liveWindow : min(period, 900))
    }

    /// A fresh request doesn't make an old sequence of quota readings current.
    func current(at now: Date) -> Bool {
        observed <= now && now < validUntil
    }

    /// Once two minutes are covered the horizon stays fixed. During startup
    /// shorten both halves equally and never interpolate over a missing sample.
    static func shortTrend(_ points: [CodexQuotaForecast.Point]) -> Self? {
        guard points.count >= 5, let last = points.last else { return nil }
        for period: TimeInterval in [60, 30, 15] {
            let start = last.date.addingTimeInterval(-2 * period)
            let index = points.partitioningIndex { $0.date >= start }
            guard index < points.count else { break }
            let left = points[index].date > start ? index - 1 : index
            guard left >= 0 else { continue }
            if let result = sample(points[left...], start: start, period: period, short: true) {
                return result.withReadings(points, short: true)
            }
        }
        return nil
    }

    /// Work is already deduplicated, chronologically sorted and scoped by
    /// account and pool. Bin at response time, never at the later scan time.
    static func localTrend(_ work: [CodexQuotaWork], since: Date, now: Date) -> Self? {
        guard let last = work.last(where: { $0.isConfirmed(since: since, at: now) }),
              StatusDot.isLive(last.date, at: now) else { return nil }
        let first = work.partitioningIndex { $0.date >= since }
        let oldest = work[first...].first { $0.isConfirmed(since: since, at: now) }?.date ?? last.date
        let span = last.date.timeIntervalSince(oldest)
        let period: TimeInterval = span >= 120 ? 60 : span >= 60 ? 30 : 15
        return localSample(work, since: since, now: now, oldest: oldest, end: last.date, period: period)?
            .withReceipts(work, since: since, now: now)
    }

    fileprivate static func localSample(_ work: [CodexQuotaWork], since: Date, now: Date,
                                        oldest: Date, end: Date, period: TimeInterval, adaptive: Bool = false) -> Self? {
        let start = end.addingTimeInterval(-2 * period)
        let step = period / 6
        let index = work.partitioningIndex { $0.date > start }
        let upper = work.partitioningIndex { $0.date > end }
        var totals = [Double](repeating: 0, count: 12)
        for i in index..<upper {
            if i.isMultiple(of: 256), Task.isCancelled { return nil }
            let item = work[i]
            guard item.isConfirmed(since: since, at: now) else { continue }
            let bin = Int(ceil(item.date.timeIntervalSince(start) / step)) - 1
            guard totals.indices.contains(bin) else { continue }
            totals[bin] += Double(item.tokens)
        }
        let prior = totals.prefix(6), recent = totals.suffix(6)
        var direction: Direction?
        let minimum = adaptive ? 3 : 2
        // An isolated burst on either side of a long silence is not a trend.
        let gap = adaptive && (0...9).contains { totals[$0...($0 + 2)].allSatisfy { $0 == 0 } }
        if end.timeIntervalSince(oldest) >= 2 * period, !gap,
           prior.count(where: { $0 > 0 }) >= minimum, recent.count(where: { $0 > 0 }) >= minimum {
            let a = prior.reduce(0, +), b = recent.reduce(0, +)
            let difference = b - a
            direction = abs(difference) < a * 0.20 ? .steady : difference > 0 ? .faster : .slower
        }
        let missing = max(0, Int(ceil(oldest.timeIntervalSince(start) / step)) - 1)
        return Self(observed: end, period: period, bars: totals, direction: direction,
                    recentRateIsReliable: false, unit: .tokens, unobservedBins: missing)
    }

    static func compare(_ points: [CodexQuotaForecast.Point], weekly: Bool = false) -> Self? {
        guard let result = trend(points, weekly: weekly), result.direction != nil else { return nil }
        return result
    }

    /// A measured series can be drawn before it is strong enough to compare.
    /// Prefer a reliable interval if one is available. An unrated series must
    /// never change the pace or the projected time of exhaustion.
    static func trend(_ points: [CodexQuotaForecast.Point], weekly: Bool = false) -> Self? {
        var unrated: Self?
        guard points.count >= 9, let last = points.last, last.used.isFinite else { return nil }
        // Do not jump between 5 and 15 minutes as a single weekly step enters
        // or exits the window. Other pools can have much finer measurements.
        for minutes in weekly ? [15] : [5, 15, 30, 60, 120] {
            let period = Double(minutes * 60)
            let start = last.date.addingTimeInterval(-2 * period)
            let first = points.partitioningIndex { $0.date >= start }
            guard first < points.count else { return nil }
            let left = points[first].date > start ? first - 1 : first
            guard left >= 0 else { break }
            guard points.count - left >= 9 else { continue }
            if var comparison = sample(points[left...], start: start, period: period) {
                guard comparison.direction != nil else {
                    if unrated == nil { unrated = comparison }
                    continue
                }
                if weekly {
                    comparison.smoothedRate = weeklyRate(points[left...], start: start, duration: 2 * period)
                }
                return comparison.withReadings(points, short: false)
            }
        }
        return unrated?.withReadings(points, short: false)
    }

    /// Integrate measured changes over the last 30 minutes, tapering the first
    /// and last minute. A single integer step enters and leaves gradually. The
    /// area under the weight is duration - ramp, so constant rates stay exact.
    private static func weeklyRate(_ points: ArraySlice<CodexQuotaForecast.Point>,
                                   start: Date, duration: Double) -> Double? {
        let ramp = 60.0
        func area(_ t: Double) -> Double {
            if t <= 0 { return 0 }
            if t < ramp { return t * t / (2 * ramp) }
            if t <= duration - ramp { return t - ramp / 2 }
            let tail = max(0, duration - t)
            return duration - ramp - tail * tail / (2 * ramp)
        }
        var total = 0.0
        for index in points.indices.dropFirst() {
            let a = points[index - 1], b = points[index]
            guard b.used > a.used else { continue }
            let weight = area(b.date.timeIntervalSince(start)) - area(a.date.timeIntervalSince(start))
            total += (b.used - a.used) * weight / b.date.timeIntervalSince(a.date)
        }
        return total > 0 ? total / (duration - ramp) : nil
    }

    fileprivate static func sample(_ points: ArraySlice<CodexQuotaForecast.Point>,
                                   start: Date, period: TimeInterval, short: Bool = false) -> Self? {
        // Twelve subdivisions per half cover both 6- and 4-bar grids. Pick
        // the finer grid only when the entire series supports that cadence.
        let step = period / 12
        var width = 2
        var boundary = 0
        var levels: [Double] = []
        levels.reserveCapacity(25)
        var changes = 0, recentChanges = 0
        var resolution = 1.0
        let middle = start.addingTimeInterval(period)
        // Interpolate only inside well-covered bins. Synchronised callbacks must
        // not get more weight than a quieter interval of the same length.
        for i in points.indices.dropFirst() {
            if i.isMultiple(of: 256), Task.isCancelled { return nil }
            let a = points[i - 1], b = points[i]
            let gap = b.date.timeIntervalSince(a.date)
            guard gap > 0, gap <= min(900, period / (short ? 2 : 4)), b.used >= a.used,
                  (0...100).contains(a.used), (0...100).contains(b.used) else { return nil }
            if gap > period / 4 { width = 6 }
            else if gap > period / 6 { width = max(width, 3) }
            while resolution > 0.01 && (abs((a.used / resolution).rounded() * resolution - a.used) > 1e-7 ||
                                         abs((b.used / resolution).rounded() * resolution - b.used) > 1e-7) {
                resolution /= 10
            }
            if b.used > a.used + 1e-7 {
                changes += 1
                if a.date >= middle { recentChanges += 1 }
            }
            while boundary <= 24 {
                let edge = start.addingTimeInterval(Double(boundary) * step)
                guard edge <= b.date else { break }
                levels.append(a.used + (b.used - a.used) * edge.timeIntervalSince(a.date) / gap)
                boundary += 1
            }
        }
        guard levels.count == 25, changes > 0, let last = points.last else { return nil }
        let prior = levels[12] - levels[0], recent = levels[24] - levels[12]
        // A single rounded step crossing the midpoint shifts both halves.
        let noise = 2 * resolution
        let comparable = changes >= 2 && prior + recent >= 2 * noise - 1e-7
        let difference = recent - prior
        let significant = abs(difference) > noise + 1e-7 && abs(difference) + 1e-7 >= prior * 0.20
        let direction: Direction = significant ? (difference > 0 ? .faster : .slower) : .steady
        let bars = stride(from: 0, to: 24, by: width).map { max(0, levels[$0 + width] - levels[$0]) }
        // Split only the validated totals. Extra callbacks within the same
        // bucket must not move any pixels. Each visual slot spans two steps.
        let plot: [Double]? = width == 2 ? nil : (0..<12).map { i in
            let first = bars[(2 * i) / width]
            let second = bars[(2 * i + 1) / width]
            return (first + second) / Double(width)
        }
        return Self(observed: last.date, period: period, bars: bars, direction: comparable ? direction : nil,
                    recentRateIsReliable: comparable && recentChanges >= 2 && recent >= noise, resolution: resolution,
                    interpolatedBars: plot)
    }
}

/// Display-only comparisons. Selection depends on coverage and precision,
/// never on the sign or size of the difference between the two halves.
struct QuotaPaceHorizons: Equatable, Sendable {
    var short: QuotaPaceComparison?
    var long: QuotaPaceComparison?

    /// Use timestamps alone. Target one interval per bar for the short view
    /// and five for the long view. Separate medians let a sustained change in
    /// cadence affect the short view first. A burst at one timestamp counts once.
    private static func spans<S: Sequence>(newestFirst dates: S, coverage: TimeInterval)
        -> (short: [TimeInterval], long: [TimeInterval]) where S.Element == Date {
        var gaps: [TimeInterval] = []
        var newer: Date?
        for date in dates {
            if let newer, date < newer { gaps.append(newer.timeIntervalSince(date)) }
            if gaps.count == 60 { break }
            newer = date
        }

        func candidates(_ count: Int, range: ClosedRange<TimeInterval>, step: TimeInterval) -> [TimeInterval] {
            let limit = min(range.upperBound, (coverage / step).rounded(.down) * step)
            guard limit >= range.lowerBound, !gaps.isEmpty else { return [] }
            let sorted = gaps.prefix(count).sorted()
            let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
            let target = min(limit, max(range.lowerBound, (median * Double(count) / step).rounded() * step))
            // If precision is insufficient, widen first. A recent gap can
            // still leave a shorter uninterrupted run. Bound the retry cost.
            var spans: [TimeInterval] = []
            for seconds in [target, target * 1.5, limit, target / 2, range.lowerBound] {
                let span = (seconds / step).rounded() * step
                if span <= limit, range.contains(span), !spans.contains(span) { spans.append(span) }
            }
            return spans
        }
        // A partial 30-second preview remains available to Boost at startup.
        return (candidates(12, range: 60...300, step: 30) + [30],
                candidates(60, range: 600...3600, step: 60))
    }

    /// Inputs are chronological, deduplicated and scoped by the provider to one
    /// account, pool and reset cycle. An extra correction cuts both histories.
    static func adaptive(_ points: [CodexQuotaForecast.Point], work: [CodexQuotaWork] = [],
                         since: Date = .distantPast, now: Date) -> Self {
        guard since <= now, !Task.isCancelled else { return Self() }
        // Check corrections over the entire four-window preview, but only let
        // the last hour (plus its bracket) select the comparison cadence.
        var historyFloor = max(since, now.addingTimeInterval(-(4 * 3600 + StatusDot.liveWindow)))
        var floor = max(since, now.addingTimeInterval(-(3600 + 450 + StatusDot.liveWindow)))
        let upper = points.partitioningIndex { $0.date > now }
        var lower = points.partitioningIndex { $0.date >= floor }
        let historyLower = points.partitioningIndex { $0.date >= historyFloor }
        var lastRise: Date?
        for i in (historyLower..<upper).reversed() {
            if i.isMultiple(of: 256), Task.isCancelled { return Self() }
            let point = points[i]
            if !(0...100).contains(point.used) {
                historyFloor = point.date
                floor = max(floor, historyFloor)
                lower = max(lower, i + 1)
                break
            }
            guard i > historyLower else { break }
            let prior = points[i - 1]
            if prior.date >= point.date || prior.used > point.used {
                historyFloor = point.date
                floor = max(floor, historyFloor)
                lower = max(lower, i)
                break
            }
            if i > lower && lastRise == nil && point.used > prior.used + 1e-7 { lastRise = point.date }
        }

        func measured(_ spans: [TimeInterval], short: Bool) -> QuotaPaceComparison? {
            let end = points[upper - 1].date
            var fallback: QuotaPaceComparison?
            for span in spans {
                let start = end.addingTimeInterval(-span)
                guard start >= points[lower].date else { continue }
                let right = points.partitioningIndex { $0.date >= start }
                let left = points[right].date == start ? right : right - 1
                guard let sample = QuotaPaceComparison.sample(points[left..<upper], start: start, period: span / 2,
                                                              short: short),
                      sample.current(at: now) else { continue }
                if sample.recentRateIsReliable {
                    if sample.bars.count >= 8 {
                        return sample.withReadings(points, since: historyFloor, short: short)
                    }
                    if fallback?.direction == nil { fallback = sample }
                } else if short && sample.direction == nil && fallback == nil {
                    fallback = sample
                }
            }
            return fallback?.withReadings(points, since: historyFloor, short: short)
        }

        var account = Self()
        if upper - lower >= 5, StatusDot.isLive(lastRise, at: now) {
            let times = points[lower..<upper].reversed().lazy.map(\.date)
            let ranges = spans(newestFirst: times, coverage: points[upper - 1].date.timeIntervalSince(points[lower].date))
            account = Self(short: measured(ranges.short, short: true), long: measured(ranges.long, short: false))
        }
        if account.short?.direction != nil && account.long != nil { return account }
        let first = work.partitioningIndex { $0.date >= floor }
        let limit = work.partitioningIndex { $0.date > now }
        let tail = work[first..<limit]
        guard let end = tail.last(where: { $0.isConfirmed(since: floor, at: now) })?.date,
              StatusDot.isLive(end, at: now),
              let oldest = tail.first(where: { $0.isConfirmed(since: floor, at: now) })?.date else { return account }
        func local(_ spans: [TimeInterval]) -> QuotaPaceComparison? {
            for span in spans where span == 30 || end.timeIntervalSince(oldest) >= span {
                guard let sample = QuotaPaceComparison.localSample(work, since: floor, now: now, oldest: oldest,
                                                                  end: end, period: span / 2, adaptive: true) else { continue }
                if sample.direction != nil || span == 30 {
                    return sample.withReceipts(work, since: historyFloor, now: now)
                }
            }
            return nil
        }

        // Prefer a matched pair when the account readings are too coarse.
        let times = tail.reversed().lazy.filter { $0.isConfirmed(since: floor, at: now) }.map(\.date)
        let ranges = spans(newestFirst: times, coverage: end.timeIntervalSince(oldest))
        let localShort = local(ranges.short), localLong = local(ranges.long)
        if localShort?.direction != nil && localLong != nil { return Self(short: localShort, long: localLong) }
        let fast = account.short?.direction != nil ? account.short : localShort ?? account.short
        return Self(short: fast, long: account.long ?? localLong)
    }
}
