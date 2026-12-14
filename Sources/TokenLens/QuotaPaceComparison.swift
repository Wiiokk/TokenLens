import Foundation

/// Two adjacent, equally long periods of *quota* use. Call only after separating
/// accounts, reset cycles and corrections. Never derive this from Token counts.
struct QuotaPaceComparison: Equatable, Sendable {
    enum Direction: Equatable, Sendable { case faster, steady, slower }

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

    // Leave a little headroom for a single quantized step. An integer jumping
    // across a bin edge must not rescale every other bar in the chart.
    var resolution: Double = 1
    var chartMaximum: Double { max(2 * resolution, bars.max() ?? 0) }

    /// A fresh request doesn't make an old sequence of quota readings current.
    func current(at now: Date) -> Bool {
        (0..<min(period, 900)).contains(now.timeIntervalSince(observed))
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
                return comparison
            }
        }
        return unrated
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

    private static func sample(_ points: ArraySlice<CodexQuotaForecast.Point>,
                               start: Date, period: TimeInterval) -> Self? {
        // Twelve subdivisions per half cover both 6- and 4-bar grids. Pick
        // the finer grid only when the entire series supports that cadence.
        let step = period / 12
        var dense = true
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
            guard gap > 0, gap <= min(900, period / 4), b.used >= a.used,
                  (0...100).contains(a.used), (0...100).contains(b.used) else { return nil }
            if gap > period / 6 { dense = false }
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
        let width = dense ? 2 : 3
        let bars = stride(from: 0, to: 24, by: width).map { max(0, levels[$0 + width] - levels[$0]) }
        return Self(observed: last.date, period: period, bars: bars, direction: comparable ? direction : nil,
                    recentRateIsReliable: comparable && recentChanges >= 2 && recent >= noise, resolution: resolution)
    }
}
