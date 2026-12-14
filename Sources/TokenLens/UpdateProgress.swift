import Foundation

/// Progress is the size of the ZIP on disk, excluding the companion signature.
struct UpdateProgress: Equatable, Sendable {
    let received: Int64
    let total: Int64
    let bytesPerSecond: Double?
    let remainingSeconds: Int?

    init(received: Int64, total: Int64, bytesPerSecond: Double?, remainingSeconds: Int? = nil) {
        self.received = received
        self.total = total
        self.bytesPerSecond = bytesPerSecond
        self.remainingSeconds = remainingSeconds
    }

    var percent: Int {
        guard total > 0 else { return 0 }
        let scaled = min(total, max(0, received)).multipliedFullWidth(by: 100)
        return Int(total.dividingFullWidth(scaled).quotient)
    }

    var fraction: Double { total > 0 ? min(1, max(0, Double(received) / Double(total))) : 0 }

    struct Meter {
        typealias Instant = ContinuousClock.Instant
        private let total: Int64
        private typealias Reading = (time: Instant, bytes: Int64)
        private var samples: [Reading]

        init(total: Int64, at start: Instant) {
            self.total = max(0, total)
            samples = [(start, 0)]
        }

        /// Keep a short moving average to smooth bursty writes. A missing or
        /// stale file-size reading must not rewind the progress bar.
        mutating func sample(bytes: Int64, at now: Instant) -> UpdateProgress {
            let last = samples[samples.count - 1]
            let received = min(total, max(last.bytes, bytes))
            // Don't charge connection setup to the first block of the transfer.
            if last.bytes == 0 {
                // A file already present at the first reading is a baseline.
                if now - last.time < .milliseconds(500), received > 0 {
                    samples = [(now, received)]
                    return UpdateProgress(received: received, total: total, bytesPerSecond: nil)
                }
                samples = [last]
            }
            if now > last.time {
                samples.append((now, received))
            } else {
                samples[samples.count - 1].bytes = received
            }
            // Show changes in speed quickly, but avoid revising the ETA by
            // whole minutes on every short burst of writes.
            let cutoff = now.advanced(by: .seconds(-12))
            while samples.count > 1 && samples[1].time <= cutoff { samples.removeFirst() }
            let recent = samples.last { now - $0.time >= .seconds(3) } ?? samples[0]
            func average(from start: Reading, minimum: Duration) -> Double? {
                let elapsed = now - start.time
                guard received > 0, elapsed >= minimum else { return nil }
                return Double(received - start.bytes) / (elapsed / .seconds(1))
            }
            let speed = average(from: recent, minimum: .milliseconds(500))
            var remaining: Int?
            if received < total, let speed, speed > 0,
               let rate = average(from: samples[0], minimum: .seconds(2)), rate > 0 {
                remaining = Int(exactly: (Double(total - received) / rate).rounded(.up))
            }
            return UpdateProgress(received: received, total: total, bytesPerSecond: speed, remainingSeconds: remaining)
        }
    }
}
