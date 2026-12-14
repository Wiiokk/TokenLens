import Foundation

/// A session's requests are already time-ordered by ExecutionSnapshot. Keep them
/// all for selection and totals, independently of the bounded drawing samples.
struct ExecutionHealthSeries: Sendable {
    struct Sample: Identifiable, Sendable {
        let id: Int
        let date: Date
        let value: Double
        let segment: Int
    }

    struct Plot: Sendable {
        let samples: [Sample]
        let count: Int
        let peak: Double
        let ceiling: Double

        init(_ points: [ExecutionHealthPoint], occupancy: Bool) {
            var values: [Sample] = []
            var segment = 0
            for (index, point) in points.enumerated() {
                if occupancy, index > 0, point.contextLimit != points[index - 1].contextLimit {
                    segment += 1
                }
                let raw = occupancy ? point.occupancy : Double(point.promptTokens)
                guard let raw else { continue }
                values.append(Sample(id: index, date: point.date, value: raw, segment: segment))
            }
            count = values.count
            let peak = values.lazy.map(\.value).max() ?? 0
            self.peak = peak
            if occupancy {
                // Zoom low-occupancy sessions without clipping events above 100%.
                ceiling = [0.05, 0.1, 0.25, 0.5, 0.75, 1].first { $0 >= peak } ?? (peak * 4).rounded(.up) / 4
            } else {
                let step = pow(10.0, floor(log10(max(1, peak)))) / 2
                ceiling = max(2, (peak / step).rounded(.up) * step)
            }

            guard values.count > 240 else { samples = values; return }
            // Preserve the envelope in the displayed unit. A Token peak is not
            // necessarily an occupancy peak when the context limit changes.
            var reduced: [Sample] = []
            let size = (values.count + 59) / 60
            for start in stride(from: 0, to: values.count, by: size) {
                let bucket = values[start..<min(start + size, values.count)]
                guard let first = bucket.first, let last = bucket.last,
                      let low = bucket.min(by: { $0.value < $1.value }),
                      let high = bucket.max(by: { $0.value < $1.value }) else { continue }
                for sample in [first, low, high, last].sorted(by: { $0.id < $1.id }) where reduced.last?.id != sample.id {
                    reduced.append(sample)
                }
            }
            samples = reduced
        }
    }

    let threadID: String?
    let points: [ExecutionHealthPoint]
    let occupancy: Plot
    let tokens: Plot
    let marks: [ExecutionCompaction]
    let tickMarks: [ExecutionCompaction]
    let domain: ClosedRange<Date>

    init(snapshot: ExecutionSnapshot, sessionID: String?) {
        let thread = sessionID ?? snapshot.health.last?.threadID
        // Reuse the ledger buffer when the range contains just one conversation.
        let points = snapshot.health.allSatisfy { $0.threadID == thread }
            ? snapshot.health : snapshot.health.filter { $0.threadID == thread }
        let marks = snapshot.compactions.filter { $0.threadID == thread }
        self.threadID = thread
        self.points = points
        self.marks = marks
        occupancy = Plot(points, occupancy: true)
        tokens = Plot(points, occupancy: false)
        let first = min(points.first?.date ?? .distantFuture, marks.first?.date ?? .distantFuture)
        let last = max(points.last?.date ?? .distantPast, marks.last?.date ?? .distantPast)
        if first > last {
            domain = snapshot.interval.start...snapshot.interval.end
        } else if first == last {
            domain = first.addingTimeInterval(-30)...last.addingTimeInterval(30)
        } else {
            domain = first...last
        }
        // Coalesce dense ticks to one existing event per time bucket. No
        // inferred event or bucket midpoint is ever added to the chart.
        if marks.count > 120 {
            let width = max(last.timeIntervalSince(first) / 120, 0.001)
            var previous = -1
            tickMarks = marks.filter { mark in
                let index = min(119, Int(mark.date.timeIntervalSince(first) / width))
                defer { previous = index }
                return previous != index
            }
        } else {
            tickMarks = marks
        }
    }

    func nearest(to date: Date) -> ExecutionHealthPoint? {
        var lo = 0, hi = points.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if points[mid].date < date { lo = mid + 1 } else { hi = mid }
        }
        if lo == 0 { return points.first }
        if lo == points.count { return points.last }
        let before = points[lo - 1], after = points[lo]
        return date.timeIntervalSince(before.date) <= after.date.timeIntervalSince(date) ? before : after
    }
}
