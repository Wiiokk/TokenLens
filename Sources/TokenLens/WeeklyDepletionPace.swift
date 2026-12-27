import Foundation

/// Time per measured percentage point in one uninterrupted quota cycle.
/// An unchanged integer is a censored observation, not a zero-cost request.
/// Estimate crossings halfway between their two bounding observations.
struct WeeklyDepletionPace: Equatable, Sendable {
    let rate: Double
    let duration: TimeInterval
    let validUntil: Date

    static func fit(_ points: [CodexQuotaForecast.Point]) -> Self? {
        guard points.count >= 5, let last = points.last else { return nil }
        var edges: [(date: Date, uncertainty: Double)] = []
        // Work backwards for a bounded fit. No polling-frequency weights and
        // no extrapolation across a restoration, a sparse jump or a long idle.
        for i in points.indices.dropFirst().reversed() {
            let a = points[i - 1], b = points[i]
            let gap = b.date.timeIntervalSince(a.date)
            guard gap > 0, gap <= 900, b.used >= a.used, b.used.rounded() == b.used,
                  a.used.rounded() == a.used, last.date.timeIntervalSince(a.date) <= 7_200 else { break }
            if b.used == a.used { continue }
            guard b.used - a.used == 1 else { break }
            edges.append((a.date.addingTimeInterval(gap / 2), gap / 2))
            if edges.count == 13 { break }
        }
        guard edges.count >= 2 else { return nil }
        var intervals: [Double] = []
        for (recent, earlier) in zip(edges, edges.dropFirst()) {
            let seconds = recent.date.timeIntervalSince(earlier.date)
            guard seconds > 0, seconds <= 3600,
                  recent.uncertainty + earlier.uncertainty <= seconds * 0.35 else { break }
            intervals.append(seconds)
        }
        guard let newest = intervals.first else { return nil }
        if intervals.count == 1 {
            // One complete interval can launch only when an independent
            // preceding stretch agrees. Never price the first partial step.
            guard edges.count == 2, let first = points.first,
                  let second = edges.last, first.used == last.used - 2,
                  (0.7...1.3).contains(second.date.timeIntervalSince(first.date) / newest)
            else { return nil }
        }
        // A short and a slow model compete on one-step-ahead errors. Loss
        // is charged before either update, so a burst cannot validate itself.
        var fast = intervals.last!, slow = fast
        var fastLoss = 0.0, slowLoss = 0.0
        for actual in intervals.reversed().dropFirst() {
            fastLoss = fastLoss * 0.70 + min(1, abs(fast / actual - 1))
            slowLoss = slowLoss * 0.70 + min(1, abs(slow / actual - 1))
            let bounded = min(slow * 3, max(slow / 3, actual))
            fast += 0.68 * (bounded - fast)
            slow += 0.22 * (bounded - slow)
        }
        let recent = intervals.prefix(3).sorted()
        guard let low = recent.first, let high = recent.last,
              high <= low * 2 || intervals.count >= 4 else { return nil }
        let advantage = max(0, (slowLoss - fastLoss) / max(0.1, slowLoss))
        let weight = min(0.9, 0.25 + advantage)
        let seconds = slow + weight * (fast - slow)
        let elapsed = last.date.timeIntervalSince(edges[0].date)
        let duration = last.date.timeIntervalSince(edges[intervals.count].date)
        guard duration >= 60, seconds > 0, elapsed < 2 * seconds else { return nil }
        // A still-flat meter supplies a lower bound for the unfinished step.
        let period = max(seconds, elapsed)
        return Self(rate: 1 / period, duration: duration,
                    validUntil: min(last.date.addingTimeInterval(900), edges[0].date.addingTimeInterval(2 * seconds)))
    }
}
