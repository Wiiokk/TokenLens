import Foundation

/// The extra context is computed once with the scoped, chronological inputs.
/// It never participates in the rate, direction, calibration or ETA.
extension QuotaPaceComparison {
    private static let extraSlots = 36

    var slotDuration: TimeInterval { period / 6 }
    var previewBars: [Double?] {
        history + plotBars.enumerated().map { $0.offset < unobservedBins ? nil : $0.element }
    }

    /// Keep the same (start, end] convention as localSample. The first receipt
    /// is evidence of coverage, not a reason to invent an earlier idle period.
    func withReceipts(_ work: [CodexQuotaWork], since floor: Date, now: Date) -> Self {
        let end = observed.addingTimeInterval(-2 * period)
        let start = end.addingTimeInterval(-Double(Self.extraSlots) * slotDuration)
        guard end > floor else { return self }
        let upper = work.partitioningIndex { $0.date > end }
        let lower = work.partitioningIndex { $0.date >= floor }
        guard lower < upper else { return self }
        let left = work.partitioningIndex { $0.date > start }
        var sums = [Double](repeating: 0, count: Self.extraSlots)
        var first = sums.count
        if lower < left && work[lower..<left].last(where: { $0.isConfirmed(since: floor, at: now) }) != nil {
            first = 0
        }
        for i in max(left, lower)..<upper {
            if i.isMultiple(of: 256), Task.isCancelled { return self }
            let item = work[i]
            guard item.isConfirmed(since: floor, at: now) else { continue }
            let bin = Int(ceil(item.date.timeIntervalSince(start) / slotDuration)) - 1
            guard sums.indices.contains(bin) else { continue }
            sums[bin] += Double(item.tokens)
            first = min(first, bin)
        }
        var copy = self
        copy.history = sums[first...].map { $0 }
        return copy
    }

    /// Integrate only the overlaps actually covered by adjacent account reads.
    /// A missing interval stays blank. A top-up ends the series completely.
    func withReadings(_ points: [CodexQuotaForecast.Point], since floor: Date = .distantPast, short: Bool) -> Self {
        let end = observed.addingTimeInterval(-2 * period)
        let start = end.addingTimeInterval(-Double(Self.extraSlots) * slotDuration)
        let last = points.partitioningIndex { $0.date >= end }
        guard last > 0, last < points.count, points[last].date <= observed, end > floor else { return self }
        let maxGap = min(900, period / (short ? 2 : 4))
        var sums = [Double](repeating: 0, count: Self.extraSlots)
        var coverage = [Double](repeating: 0, count: Self.extraSlots)
        for i in stride(from: last, through: 1, by: -1) {
            if i.isMultiple(of: 256), Task.isCancelled { return self }
            let a = points[i - 1], b = points[i]
            let gap = b.date.timeIntervalSince(a.date)
            guard b.date > start, a.date >= floor, gap > 0, b.used >= a.used,
                  (0...100).contains(a.used), (0...100).contains(b.used) else { break }
            guard gap <= maxGap else { continue }
            let lo = max(0, a.date.timeIntervalSince(start))
            let hi = min(end.timeIntervalSince(start), b.date.timeIntervalSince(start))
            guard hi > lo else { continue }
            let from = Int(lo / slotDuration)
            let to = min(Self.extraSlots, Int(ceil(hi / slotDuration)))
            for bin in from..<to {
                let seconds = min(hi, Double(bin + 1) * slotDuration) - max(lo, Double(bin) * slotDuration)
                coverage[bin] += seconds
                sums[bin] += (b.used - a.used) * seconds / gap
            }
        }
        var copy = self
        let bins: [Double?] = sums.indices.map { coverage[$0] >= slotDuration - 0.000_001 ? sums[$0] : nil }
        copy.history = Array(bins.drop(while: { $0 == nil }))
        return copy
    }
}

extension QuotaPaceHorizons {
    /// A fixed dashboard setting or split 5h/weekly placement only changes
    /// the compact strip. Preserve the exact sample the user just clicked.
    func preview(showing selected: QuotaPaceComparison?, at now: Date) -> Self {
        var result = Self(short: short.flatMap { $0.current(at: now) ? $0 : nil },
                          long: long.flatMap { $0.current(at: now) ? $0 : nil })
        if let selected {
            if selected.period <= 150 { result.short = selected }
            else { result.long = selected }
        }
        return result
    }
}
