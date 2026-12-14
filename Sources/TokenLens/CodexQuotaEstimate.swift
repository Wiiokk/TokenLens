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

    private struct Volume {
        var byModel: [String: Double] = [:]
        var total = 0.0
        var requests = 0
        var unknown = false
        var cached = 0.0, cacheCoverage = 0.0
        var output = 0.0, outputCoverage = 0.0
        var provisionalUntil: Date?

        mutating func add(_ item: CodexQuotaWork) {
            guard item.tokens > 0, !item.model.isEmpty, item.model != "codex", item.model != "unknown" else {
                unknown = true
                return
            }
            let amount = Double(item.tokens)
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
            byModel[item.model, default: 0] += amount
            total += amount
            requests += 1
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
        var rate: Double { points / volume.total }
    }

    static func fit(points: [CodexQuotaForecast.Point], work: [CodexQuotaWork],
                    reset: Date, now: Date) -> Self? {
        guard points.count >= 3, let first = points.first, let latest = points.last, latest.used < 100,
              latest.date <= now, now < reset, now.timeIntervalSince(latest.date) <= 7_200, !work.isEmpty else { return nil }
        var hist: [Calibration] = []
        var start: CodexQuotaForecast.Point? = first
        var highWater = first.used
        var previous = first
        var volume = Volume()
        var cursor = work.partitioningIndex { $0.date > first.date }
        var anchor = first
        // Upstream supplies date-ordered, ID-deduplicated work for the verified root/account/pool.
        for (index, point) in points.dropFirst().enumerated() {
            if index.isMultiple(of: 256), Task.isCancelled { return nil }
            while cursor < work.count, work[cursor].date <= point.date {
                volume.add(work[cursor])
                cursor += 1
            }
            if point.used != previous.used || point.direct || point.used.rounded() != point.used { anchor = point }
            if point.used < previous.used {
                // Never turn an interleaved older reading, refund, or the rebound to the
                // earlier high into a calibration interval. A direct read establishes a new baseline.
                start = nil
                volume = Volume()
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
            let change = point.used - baseline.used
            guard change >= 1 else { continue }
            if !volume.unknown, volume.provisionalUntil == nil, volume.requests >= 2, change <= 10 {
                hist.append(Calibration(volume: volume, points: change))
            }
            start = point
            volume = Volume()
        }
        guard hist.count >= 2 else { return nil }

        var pending = Volume(), beforeLatest = Volume()
        var lastWork = anchor.date
        let from = work.partitioningIndex { $0.date > anchor.date }
        for (index, item) in work[from...].enumerated() {
            guard item.date <= now else { break }
            if index.isMultiple(of: 256), Task.isCancelled { return nil }
            pending.add(item)
            if item.date <= latest.date { beforeLatest.add(item) }
            lastWork = item.date
        }
        guard !pending.unknown, pending.requests > 0 else { return nil }
        let matches = hist.reversed().lazy.filter { pending.matches($0.volume) }.prefix(12).sorted { $0.rate < $1.rate }
        guard matches.count >= 2, let low = matches.first, let high = matches.last else { return nil }
        let median = matches[matches.count / 2].rate
        let usable = matches.filter { $0.rate >= median / 1.8 && $0.rate <= median * 1.8 }
        guard usable.count >= 2, usable.count * 2 > matches.count,
              matches.count > 2 || high.rate <= low.rate * 1.8 else { return nil }
        let rate = usable.reduce(0) { $0 + $1.points } / usable.reduce(0) { $0 + $1.volume.total }
        // Repeated, whole-number log readings do not resolve fractional use. Keep any estimate
        // through the last such reading within half a point; this is our guard, not a billing rule.
        // A direct account read, a changed value, or a fractional reading reanchors immediately.
        let confirmedBand = min(0.49, beforeLatest.total * rate)
        let after = (pending.total - beforeLatest.total) * rate
        guard after <= min(5, 2 * (usable.map(\.points).max() ?? 0)) else { return nil }
        let spent = confirmedBand + after
        guard spent >= 0.05 else { return nil }
        let validUntil = min(reset, latest.date.addingTimeInterval(7_200), pending.provisionalUntil ?? .distantFuture)
        guard now < validUntil else { return nil }
        return Self(remaining: max(0, 100 - latest.used - spent), anchor: anchor.date, lastWork: lastWork,
                    intervals: usable.count, requests: pending.requests, validUntil: validUntil)
    }
}
