import Foundation

/// A budget reference on the *remaining* scale. This never changes a measurement,
/// a fractional estimate, or the exhaustion forecast.
struct QuotaPaceBenchmark: Sendable {
    let remaining: Double
    let days: Int

    static func target(for reading: QuotaReading, now: Date, schedule: Schedule? = nil) -> Self? {
        guard let end = reading.reset, let minutes = reading.minutes, (1...44_640).contains(minutes),
              (0...100).contains(reading.used), (0..<3600).contains(now.timeIntervalSince(reading.date)),
              end > now, end.timeIntervalSince(reading.date) <= Double(minutes) * 60 + 2 else { return nil }
        let linear = min(1, end.timeIntervalSince(now) / (Double(minutes) * 60))
        guard let schedule, schedule.end == end, schedule.series == Series(reading),
              let learned = schedule.remaining(at: now) else { return Self(remaining: linear, days: 0) }
        // A quiet or unobserved hour is not proof that the user never works then.
        let confidence = min(0.75, Double(schedule.days) / 20)
        return Self(remaining: linear + confidence * (learned - linear), days: schedule.days)
    }

    struct Series: Hashable, Sendable {
        let source: String
        let account: String
        let pool: String?
        let window: String
        let minutes: Int

        init?(_ row: QuotaReading) {
            guard let account = row.account, !account.isEmpty, let minutes = row.minutes,
                  (1...44_640).contains(minutes) else { return nil }
            self.account = account
            self.minutes = minutes
            source = row.source
            pool = row.poolID
            window = row.window
        }
    }

    struct Profile: Sendable {
        let series: Series
        let days: Int
        let weekday: [Double]
        let weekend: [Double]

        /// Learn only from completed local days. Repeated polling contributes no
        /// mass, and a single intense day cannot outweigh weeks of normal use.
        static func fit(_ history: [QuotaReading], before today: Date, calendar: Calendar) -> [Series: Self] {
            guard let start = calendar.date(byAdding: .day, value: -28, to: today) else { return [:] }
            let groups = Dictionary(grouping: history.lazy.filter { $0.date >= start && $0.date < today },
                                    by: Series.init)
            var output: [Series: Self] = [:]
            for (key, rows) in groups {
                guard let key, rows.count >= 8 else { continue }
                var prior: QuotaReading?
                var peak = 0.0
                var newestDeadline: Date?
                var conflict: Date?
                var daily: [Date: [Double]] = [:]
                let samples = rows.sorted { $0.date < $1.date }
                for i in samples.indices {
                    let row = samples[i]
                    guard let reset = row.reset, reset > row.date, (0...100).contains(row.used),
                          reset.timeIntervalSince(row.date) <= Double(key.minutes) * 60 + 2 else {
                        prior = nil
                        continue
                    }
                    if i + 1 < samples.count, samples[i + 1].date == row.date {
                        let next = samples[i + 1]
                        if next.used != row.used || next.reset != reset { conflict = row.date }
                        continue
                    }
                    guard conflict != row.date else { prior = nil; continue }
                    // A delayed snapshot from before a card reset must never
                    // restart the retired window or credit its subsequent echoes.
                    if let newestDeadline, reset < newestDeadline.addingTimeInterval(-2) { continue }
                    newestDeadline = max(newestDeadline ?? reset, reset)
                    defer { prior = row }
                    guard let previous = prior, let oldReset = previous.reset,
                          abs(oldReset.timeIntervalSince(reset)) <= 2 else {
                        // A reset or new card starts a fresh series, never a debit.
                        peak = row.used
                        continue
                    }
                    // Ignore a same-window refill and any stale rebound to the old
                    // reading. Count only new highs until the reset deadline changes.
                    let delta = row.used - peak
                    peak = max(peak, row.used)
                    let gap = row.date.timeIntervalSince(previous.date)
                    guard gap > 0, gap <= 1800, delta > 0, delta <= 10 else { continue }
                    let midpoint = previous.date.addingTimeInterval(gap / 2)
                    let day = calendar.startOfDay(for: midpoint)
                    daily[day, default: Array(repeating: 0, count: 24)][calendar.component(.hour, from: midpoint)] += delta
                }
                guard daily.count >= 4, daily.values.reduce(0, { $0 + $1.reduce(0, +) }) >= 6 else { continue }
                var work = [Double](repeating: 0, count: 24), rest = work
                var workDays = 0, restDays = 0
                for (day, bins) in daily {
                    let total = bins.reduce(0, +)
                    let weekend = calendar.isDateInWeekend(day)
                    if weekend { restDays += 1 } else { workDays += 1 }
                    for hour in 0..<24 {
                        // Smooth the boundary between two adjacent hours.
                        let weight = (bins[(hour + 23) % 24] + 2 * bins[hour] + bins[(hour + 1) % 24]) * 6 / total
                        if weekend { rest[hour] += weight } else { work[hour] += weight }
                    }
                }
                // Use a common prior until the specific day type has enough evidence.
                let common = zip(work, rest).map { ($0 + $1) / Double(daily.count) }
                func weights(_ values: [Double], _ count: Int) -> [Double] {
                    let local = count >= 3 ? values.map { $0 / Double(count) } : common
                    return local.map { min(4, max(0.2, $0)) }
                }
                output[key] = Self(series: key, days: daily.count, weekday: weights(work, workDays),
                                   weekend: weights(rest, restDays))
            }
            return output
        }
    }

    /// Pre-integrate real hour boundaries, including partial hours and DST.
    /// A live render then only needs one binary search and an interpolation.
    struct Schedule: Sendable {
        let series: Series
        let end: Date
        let days: Int
        private let boundaries: [Date]
        private let cumulative: [Double]

        init(profile: Profile, end: Date, calendar: Calendar) {
            series = profile.series
            self.end = end
            days = profile.days
            var cursor = end.addingTimeInterval(-Double(series.minutes) * 60)
            var dates = [cursor], values = [0.0], sum = 0.0
            while cursor < end {
                let next = min(end, calendar.dateInterval(of: .hour, for: cursor)?.end ?? end)
                guard next > cursor else { break }
                let rates = calendar.isDateInWeekend(cursor) ? profile.weekend : profile.weekday
                sum += next.timeIntervalSince(cursor) * rates[calendar.component(.hour, from: cursor)]
                dates.append(next)
                values.append(sum)
                cursor = next
            }
            boundaries = dates
            cumulative = values
        }

        fileprivate func remaining(at now: Date) -> Double? {
            guard let total = cumulative.last, total > 0, boundaries.last == end,
                  now >= boundaries[0], now < end else { return nil }
            let i = boundaries.partitioningIndex { $0 > now }
            let elapsed = now.timeIntervalSince(boundaries[i - 1]) / boundaries[i].timeIntervalSince(boundaries[i - 1])
            return 1 - (cumulative[i - 1] + elapsed * (cumulative[i] - cumulative[i - 1])) / total
        }
    }
}
